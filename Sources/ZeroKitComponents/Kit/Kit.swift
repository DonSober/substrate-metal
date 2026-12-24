import CoreGraphics
import Foundation
import simd
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

/// One thing in a layout: its size, and how it draws itself when placed.
public struct Piece {
  public var size: CGSize
  var draw: @MainActor (CGRect, RenderLayer) -> Void

  public init(size: CGSize, draw: @escaping @MainActor (CGRect, RenderLayer) -> Void) {
    self.size = size
    self.draw = draw
  }
}

public typealias KitBox = Box<Piece>

extension Control {
  /// A control reading and writing a model's property.
  @MainActor public init<Model: AnyObject>(_ model: Model, _ path: ReferenceWritableKeyPath<Model, Value>,
                                           onCommit: (@MainActor (Value, ChangeDetails) -> Void)? = nil) {
    self.init(get: { model[keyPath: path] }, set: { newValue, _ in model[keyPath: path] = newValue }, onCommit: onCommit)
  }
}

@MainActor final class SlotBox<T> {
  var value: T
  var lastSeen = -1
  var keepsState = false
  let destroy: (T) -> Void

  init(_ value: T, destroy: @escaping (T) -> Void) {
    self.value = value
    self.destroy = destroy
  }
}

/// What a popup is drawn after the page, in order.
struct PopupDraw {
  var id: String
  var order: Int
  var draw: @MainActor (RenderContext, CGSize) -> Void
}

/// One kit per window. It keeps one primitive per id, always uses the newest closure, lets go of
/// controls no longer drawn, and draws popups last.
@MainActor public final class Kit {
  public let ui: ZeroKitRenderer
  public var theme: Theme
  public let toaster: Toaster
  /// The finish trays and pills are drawn with.
  public var finish: Finish = .flat
  public var keepsState = false

  private(set) var frameIndex = 0
  private var popups: [String: PopupDraw] = [:]
  var toastRegion: SlotBox<ToastRegionSlot>?
  private var widthCache: [String: CGFloat] = [:]
  var activeDialogs: [String: DialogSlot] = [:]

  var buttons: [String: SlotBox<ButtonSlot>] = [:]
  var asyncButtons: [String: SlotBox<AsyncButtonSlot>] = [:]
  var checkboxes: [String: SlotBox<CheckboxSlot>] = [:]
  var switches: [String: SlotBox<SwitchSlot>] = [:]
  var segments: [String: SlotBox<SegmentedSlot>] = [:]
  var sliders: [String: SlotBox<SliderSlot>] = [:]
  var inputs: [String: SlotBox<InputSlot>] = [:]
  var scrolls: [String: SlotBox<ScrollSlot>] = [:]
  var menus: [String: SlotBox<MenuSlot>] = [:]
  var selects: [String: SlotBox<SelectSlot>] = [:]
  var popovers: [String: SlotBox<PopoverSlot>] = [:]
  var tooltips: [String: SlotBox<TooltipSlot>] = [:]
  var dialogs: [String: SlotBox<DialogSlot>] = [:]
  var tabs: [String: SlotBox<TabsSlot>] = [:]
  var radios: [String: SlotBox<RadioSlot>] = [:]
  var toggles: [String: SlotBox<ToggleSlot>] = [:]
  var badges: [String: SlotBox<BadgeSlot>] = [:]

  public init(ui: ZeroKitRenderer = ZeroKitRenderer(), theme: Theme = Theme(), toaster: Toaster = Toaster()) {
    self.ui = ui
    self.theme = theme
    self.toaster = toaster
  }

  // MARK: Frames

  /// Renders a whole frame: begins it, runs `body`, draws queued popups above the page, and ends it.
  public func frame(_ ctx: RenderContext, viewport: CGSize, pointer: CGPoint? = nil, _ body: () -> Void) {
    ui.begin(ctx, pointer: pointer)
    render(ctx, viewport: viewport, body)
    ui.end()
  }

  /// Renders inside a frame the page already began.
  public func render(_ ctx: RenderContext, viewport: CGSize, _ body: () -> Void) {
    frameIndex += 1
    popups.removeAll(keepingCapacity: true)
    body()
    drawPopups(ctx, viewport: viewport)
    evict()
  }

  private func evict() {
    func sweep<T>(_ map: inout [String: SlotBox<T>]) {
      for (id, slot) in map where slot.lastSeen != frameIndex && !slot.keepsState {
        slot.destroy(slot.value)
        map[id] = nil
      }
    }
    sweep(&buttons)
    sweep(&asyncButtons)
    sweep(&checkboxes)
    sweep(&switches)
    sweep(&segments)
    sweep(&sliders)
    sweep(&inputs)
    sweep(&scrolls)
    sweep(&menus)
    sweep(&selects)
    sweep(&popovers)
    sweep(&tooltips)
    sweep(&dialogs)
    sweep(&tabs)
    sweep(&radios)
    sweep(&toggles)
    sweep(&badges)
    if let toastRegion, toastRegion.lastSeen != frameIndex, !toastRegion.keepsState { toastRegion.destroy(toastRegion.value); self.toastRegion = nil }
  }

  func touch<T>(_ map: inout [String: SlotBox<T>], _ id: String, keep: Bool, _ make: () -> SlotBox<T>) -> SlotBox<T> {
    let slot = map[id] ?? make()
    slot.lastSeen = frameIndex
    slot.keepsState = keep
    map[id] = slot
    return slot
  }

  func queue(_ popup: PopupDraw) {
    popups[popup.id] = popup
  }

  private func drawPopups(_ ctx: RenderContext, viewport: CGSize) {
    for slot in activeDialogs.values {
      drawDialog(slot, ctx: ctx, viewport: viewport)
    }
    for popup in popups.values.sorted(by: { ($0.order, $0.id) < ($1.order, $1.id) }) {
      popup.draw(ctx, viewport)
    }
    if let toastRegion {
      drawToasts(toastRegion.value, ctx, viewport)
    }
  }

  /// Places and draws a box of pieces.
  public func draw(_ box: KitBox, in frame: CGRect, layer: RenderLayer = .baseChrome) {
    box.place(in: frame) { piece, rect in piece.draw(rect, layer) }
  }

  // MARK: Layout helpers

  /// A box around one piece.
  func box(_ size: CGSize, _ draw: @escaping @MainActor (CGRect, RenderLayer) -> Void) -> KitBox {
    Box(Piece(size: size, draw: draw), size: size)
  }

  /// A label as a piece, in the theme's text style.
  public func label(_ text: String, _ style: TextStyle? = nil, ink: Ink = .primary, width: CGFloat? = nil, height: CGFloat = 18,
             align: Box<Piece>.Align = .start) -> KitBox {
    let style = style ?? theme.text
    let measured = width ?? (ui.context.map { ceil(style.width(text, $0.atlas)) } ?? 0)
    let ink = ink
    return box(CGSize(width: measured, height: height)) { [ui, theme] frame, layer in
      guard let ctx = ui.context else { return }
      let color = theme.color(ink, ctx.palette)
      if align == .center {
        Surface.centredLabel(ctx, text, style, in: frame, color: color, layer: layer)
      } else {
        Surface.label(ctx, text, style, x: frame.minX, in: frame, color: color, layer: layer)
      }
    }
  }

  public func labelWidth(_ text: String, _ style: TextStyle? = nil) -> CGFloat {
    let style = style ?? theme.text
    let key = "\(style.role)|\(style.size)|\(style.features.trackingPt)|\(text)"
    if let found = widthCache[key] { return found }
    guard let ctx = ui.context else { return 0 }
    let width = ceil(style.width(text, ctx.atlas))
    widthCache[key] = width
    return width
  }

  // MARK: Shared drawing

  /// A control's face: raised pill, solid, or none, with its hover and press wash.
  func drawFace(_ ctx: RenderContext, _ frame: CGRect, style: ButtonStyle, state: PartState, isOn: Bool = false,
                opacity: Float = 1, layer: RenderLayer) {
    let colors = ctx.palette
    let radius = style.radius ?? frame.height / 2
    switch style.face {
    case .none:
      break
    case .raised:
      let fill = isOn ? colors.accentSoft : colors.surfaceElevated
      Surface.pill(ctx, frame, fill: fill, hairline: .init(isOn ? colors.accent : colors.border),
                   shadows: [.init(SIMD4(0, 0, 0, 0.06), y: 1, sigma: 1)], opacity: opacity, layer: layer)
    case .solid:
      let fill = style.ink == .danger ? colors.danger : colors.accent
      ctx.addRect(frame, radiusPt: Float(radius), fill: fill, opacity: opacity, layer: layer)
    }
    if style.face != .none {
      if state.hover > 0, style.hoverWash > 0 {
        ctx.addRect(frame, radiusPt: Float(radius), fill: SIMD4(1, 1, 1, style.hoverWash * state.hover), opacity: opacity, layer: layer)
      }
      if state.press > 0, style.pressWash > 0 {
        ctx.addRect(frame, radiusPt: Float(radius), fill: SIMD4(0, 0, 0, style.pressWash * state.press), opacity: opacity,
                    layer: layer)
      }
    }
  }

  func drawRing(_ ctx: RenderContext, _ frame: CGRect, amount: Float, radius: CGFloat, layer: RenderLayer) {
    guard amount > 0 else { return }
    var color = ctx.palette.accent
    color.w *= amount
    ctx.addRect(frame.insetBy(dx: -ui.tokens.ringOutset, dy: -ui.tokens.ringOutset), radiusPt: Float(radius + ui.tokens.ringOutset),
                fill: .zero, border: color, borderWidthPt: ui.tokens.ringWidth, layer: layer)
  }

  func drawPanel(_ ctx: RenderContext, _ frame: CGRect, radius: CGFloat? = nil, layer: RenderLayer) {
    let colors = ctx.palette
    let radius = radius ?? theme.panel.radius
    ctx.addRect(frame, radiusPt: Float(radius), fill: colors.surfaceElevated, border: colors.borderStrong,
                borderWidthPt: 1, layer: layer)
  }

  func drawFieldBackground(_ ctx: RenderContext, _ frame: CGRect, state: PartState, radius: CGFloat, layer: RenderLayer) {
    let colors = ctx.palette
    let edge = state.isInvalid ? colors.danger : state.focus > 0.5 ? colors.borderStrong : colors.border
    ctx.addRect(frame, radiusPt: Float(radius), fill: colors.surface,
                border: edge, borderWidthPt: state.focus > 0.5 || state.isInvalid ? 1.5 : 1, layer: layer)
  }

  func color(_ ink: Ink, _ ctx: RenderContext) -> SIMD4<Float> { theme.color(ink, ctx.palette) }
}
