import CoreGraphics
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// A view's toggles above its canvas: a ZeroKitUI toggle group, each with a popover for its settings.
@MainActor
final class ToggleStrip {
  static let height: CGFloat = 30
  private static let cardWidth: CGFloat = 292
  private typealias Popover = PrimitiveInstance<PopupOptions, PopupState, PopoverApi, PopoverSlots>

  let toggles: [CanvasToggle]
  var state: ToggleState
  let ui: ZeroKitRenderer
  private let prefix: String
  private lazy var group = ToggleGroup.primitive.make(
    id: "\(prefix).toggles", host: ui.runtime,
    options: ToggleGroup.Options(
      items: toggles.map { NavigationItem($0.id, label: "\($0.name): \($0.help)") },
      value: Control(get: { [unowned self] in toggles.map(\.id).filter(state.isOn) },
                     set: { [unowned self] on, _ in state.set(Set(on)) }),
      allowsMultiple: true))
  /// The view's setups; its id is this strip's prefix.
  private(set) lazy var setups = SetupMenu(strip: self, view: prefix)
  private var popovers: [String: Popover] = [:]
  /// Each chip as last drawn, for Option-click.
  private var chips: [String: CGRect] = [:]
  /// Where the chips end, from the last draw.
  private(set) var end: CGFloat = 0
  /// Where the open card is, if one is.
  private var card: CGRect?
  /// The chips and the open card's rows, for the panel's help mode.
  var controls: [DialControl] { chipControls + cardControls }
  private var chipControls: [DialControl] = []
  private var cardControls: [DialControl] = []
  /// Each card's rows' height, from the last frame it was drawn.
  private var heights: [String: CGFloat] = [:]

  init(ui: ZeroKitRenderer, prefix: String, toggles: [CanvasToggle]) {
    self.ui = ui
    self.prefix = prefix
    self.toggles = toggles
    state = ToggleState(toggles)
  }

  private func popover(_ id: String) -> Popover {
    if let made = popovers[id] { return made }
    let made = ZeroKitUI.popover.make(id: "\(prefix).settings.\(id)", host: ui.runtime,
                                      options: .init(placement: PopupPlacement(side: .bottom, align: .start, sideOffset: 8)))
    popovers[id] = made
    return made
  }

  static func helpID(_ toggle: String) -> String { "cv.toggle.\(toggle)" }

  /// Whether an open card is over `point`, so the canvas under it doesn't hear of it.
  func covers(_ point: CGPoint) -> Bool { (card?.contains(point) ?? false) || setups.covers(point) }

  func toggle(at point: CGPoint) -> String? { chips.first { $0.value.contains(point) }?.key }

  func closeSettings() {
    setups.close()
    for popover in popovers.values where popover.api.popup.isOpen { popover.api.popup.close() }
  }

  /// The chips, from `origin`, numbered as their keys are.
  func draw(_ ctx: RenderContext, at origin: CGPoint) {
    let scale = CGFloat(ctx.scale)
    var x = origin.x
    var frames: [(CanvasToggle, chip: CGRect, settings: CGRect?)] = []
    chips = [:]
    for toggle in toggles {
      let width = (ctx.atlas.measureWidth(text: toggle.name, role: .systemMedium, sizePt: 13) + 38).rounded(.up)
      let chip = CGRect(x: x, y: origin.y, width: width, height: Self.height)
      x = chip.maxX
      var settings: CGRect?
      if toggle.hasSettings {
        settings = CGRect(x: x + 2, y: origin.y, width: 24, height: Self.height)
        x += 26
      }
      x += 6
      chips[toggle.id] = chip
      frames.append((toggle, chip, settings))
    }
    end = x
    chipControls = frames.map { DialControl(id: Self.helpID($0.0.id), rect: $0.chip, help: $0.0.help) }
    let row = CGRect(x: origin.x, y: origin.y, width: x - origin.x, height: Self.height)
    ui.part(group.part(\.root), frame: row) { _ in
      for (i, (toggle, frame, _)) in frames.enumerated() {
        ui.part(group.part(\.item, toggle.id), frame: frame, z: 10) { look in
          let on = state.isOn(toggle.id)
          ctx.addRect(frame, radiusPt: 8, fill: on ? SIMD4(0, 0, 0, 0.86) : look.isHovered ? DialStyle.surfaceHover
                        : DialStyle.surface)
          if look.showsFocus {
            ctx.addRect(frame.insetBy(dx: -2, dy: -2), radiusPt: 10, fill: .zero, border: DialStyle.focus, borderWidthPt: 2)
          }
          func label(_ s: String, x: CGFloat, size: CGFloat, color: SIMD4<Float>) {
            _ = ctx.drawText(s, xPt: Float(x), yPt: DialStyle.top(centringCapsOn: frame.midY, size: size, scale: scale),
                             role: .systemMedium, sizePt: size, color: color)
          }
          label(toggle.name, x: frame.minX + 12, size: 13, color: on ? DialStyle.glass : DialStyle.textLabel)
          label("\(i + 1)", x: frame.maxX - 16, size: 11, color: on ? SIMD4(1, 1, 1, 0.5) : DialStyle.textTertiary)
        }
      }
    }
    for (toggle, _, frame) in frames {
      guard let frame else { continue }
      let trigger = popover(toggle.id).part(\.trigger, "", .init(label: "\(toggle.name) settings"))
      ui.part(trigger, frame: frame, z: 10) { look in
        if look.isHovered || popover(toggle.id).api.popup.isOpen {
          ctx.addRect(frame, radiusPt: 8, fill: DialStyle.surface)
        }
        _ = ctx.drawSymbol("chevron.down", centerXPt: Float(frame.midX), centerYPt: Float(frame.midY), pointSize: 10,
                           role: .semibold, color: DialStyle.textSecondary)
      }
    }
  }

  /// The open toggle's settings, over the canvas: `rows` draws them. Returns what there is to press.
  func drawSettings(_ ctx: RenderContext, area: CGRect, panel: PanelControls, hovered: String?,
                    help: @escaping (String) -> String?, rows: (String, DialBuilder) -> Void) -> [DialHit] {
    var hits: [DialHit] = []
    card = nil
    cardControls = []
    for toggle in toggles where toggle.hasSettings {
      let instance = popover(toggle.id)
      let height = min(heights[toggle.id] ?? 200, area.height - 56)
      guard let place = instance.api.position(for: CGSize(width: Self.cardWidth, height: height)) else { continue }
      ui.part(instance.part(\.content), frame: place.frame, z: 200) { look in
        let card = look.frame
        if instance.api.popup.isOpen { self.card = card }
        ctx.withOpacity(look.presence) {
          DialBuilder.card(ctx, card, layer: .popover)
          panel.baseZ = 200
          panel.layer = .popover
          defer {
            panel.baseZ = 0
            panel.layer = .baseChrome
          }
          let box = card.insetBy(dx: 1, dy: 1)
          panel.scroll(ctx, "\(prefix).card.\(toggle.id)", box: box) { offset in
            let builder = DialBuilder(ctx: ctx, x: card.minX + DialStyle.insetX, width: card.width - DialStyle.insetX * 2,
                                      top: card.minY + 10 - offset, clip: box, hovered: hovered, panel: panel, help: help)
            builder.layer = .popover
            builder.typesValues = false
            let start = builder.y
            ctx.withClip(box) { rows(toggle.id, builder) }
            hits = builder.hits
            cardControls = builder.controls.compactMap { row in
              let shown = row.rect.intersection(box)
              return shown.isNull ? nil : DialControl(id: row.id, rect: shown, help: row.help, card: card)
            }
            let used = builder.y - start + 14
            if heights[toggle.id] != used {
              heights[toggle.id] = used
              ui.runtime.onInvalidate()
            }
            return used
          }
        }
      }
    }
    return hits
  }
}
