import CoreGraphics
import SubstrateMotion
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

/// Ready-made controls: `ControlKeeper`'s behaviour, drawn as a `Theme` says. One kit per window.
///
///     kit.render(ctx, viewport: size) {
///       kit.draw(kit.button("save", "Save") { save() }, in: frame)
///     }
///
/// Ask for a control each time you draw. It does what it was last told to, and one no longer asked for is let go of.
/// Menus, dialogs and the rest that floats are drawn after the page, and one opened from inside another lies above it.
@MainActor public final class Kit {
  public let ui: ZeroKitRenderer
  /// The controls' behaviour, for a page that draws some of its own beside the kit's.
  public let keeper: ControlKeeper
  public var theme: Theme
  public let toaster: Toaster
  /// Whether trays, pills and panels are flat or glass.
  public var finish: Finish = .flat

  let motion: KitMotion
  /// The questions being asked, and those still fading out.
  var questions: [Question] = []
  var toastRegion: ToastRegionInstance?
  private var floating: [Floating] = []
  /// How many popups deep the one being drawn is. The page is 0.
  private var level = 0
  private var widths: [Words: CGFloat] = [:]

  /// Something drawn after the page. `lift` puts it further up than one level above what it was opened from.
  private struct Floating {
    var lift: Int
    var draw: @MainActor (RenderContext, CGRect) -> Void
  }

  /// Where in the stack a popup goes.
  struct Place {
    var z: Int
    var glass: RenderLayer
    var content: RenderLayer
  }

  private struct Words: Hashable {
    var text: String
    var role: FontRole
    var size: CGFloat
    var features: TextFeatures
  }

  public init(ui: ZeroKitRenderer = ZeroKitRenderer(), theme: Theme = Theme(), toaster: Toaster = Toaster()) {
    self.ui = ui
    self.theme = theme
    self.toaster = toaster
    keeper = ControlKeeper(ui)
    motion = KitMotion(ui.runtime)
  }

  // MARK: Frames

  /// Renders a whole frame: begins it, runs `body`, draws what floats above the page, and ends it.
  public func frame(_ ctx: RenderContext, viewport: CGSize, pointer: CGPoint? = nil, _ body: () -> Void) {
    ui.begin(ctx, pointer: pointer)
    render(ctx, viewport: viewport, body)
    ui.end()
  }

  /// Renders inside a frame the page already began.
  public func render(_ ctx: RenderContext, viewport: CGSize, _ body: () -> Void) {
    let page = CGRect(origin: .zero, size: viewport)
    floating.removeAll(keepingCapacity: true)
    body()
    for question in questions { float(lift: 1) { [self] in draw(question, $0, $1) } }
    drawFloating(ctx, page)
    drawToasts(ctx, viewport)
    questions.removeAll { question in
      guard question.isAnswered, !question.control.api.popup.state.isMounted else { return false }
      question.control.destroy()
      return true
    }
    keeper.sweep()
    motion.sweep()
  }

  /// Draws something after the page, above whatever is being drawn now.
  func float(lift: Int = 0, _ draw: @escaping @MainActor (RenderContext, CGRect) -> Void) {
    floating.append(Floating(lift: lift, draw: draw))
  }

  /// Each, then at once what was opened from inside it.
  private func drawFloating(_ ctx: RenderContext, _ page: CGRect) {
    guard !floating.isEmpty else { return }
    let mine = floating
    floating = []
    for item in mine {
      level += 1 + item.lift
      item.draw(ctx, page)
      drawFloating(ctx, page)
      level -= 1 + item.lift
    }
  }

  /// The place of the popup being drawn, or of one `above` it. A layer draws its text over all its shapes, so each
  /// level has one of its own; past the last they share it.
  func place(above: Int = 0) -> Place {
    let level = level + above
    let layers: [RenderLayer] = finish == .flat ? [.glassChrome, .promotedCard, .overlay, .popover] : [.promotedCard, .overlay, .popover]
    let layer = layers[min(max(level, 1), layers.count) - 1]
    return Place(z: 200 + level * 20, glass: layer, content: layer)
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
    let measured = labelWidth(text, style)
    return box(CGSize(width: width ?? measured, height: height)) { [self] frame, layer in
      guard let ctx = ui.context else { return }
      let x: CGFloat = switch align {
      case .start: frame.minX
      case .center: (frame.midX - measured / 2).rounded()
      case .end: frame.maxX - measured
      }
      write(ctx, text, style, x: x, midY: frame.midY, color(ink, ctx), layer: layer)
    }
  }

  /// How wide a line of text is, up to a whole point.
  public func labelWidth(_ text: String, _ style: TextStyle? = nil) -> CGFloat {
    let style = style ?? theme.text
    let key = Words(text: text, role: style.role, size: style.size, features: style.features)
    if let found = widths[key] { return found }
    guard let ctx = ui.context else { return 0 }
    let width = ceil(style.width(text, ctx.atlas))
    // Text that never repeats, like a clock's, mustn't pile up.
    if widths.count > 4000 { widths.removeAll(keepingCapacity: true) }
    widths[key] = width
    return width
  }

  // MARK: Shared drawing

  /// A line of text with its capitals centred on `midY`.
  func write(_ ctx: RenderContext, _ text: String, _ style: TextStyle, x: CGFloat, midY: CGFloat, _ color: SIMD4<Float>, opacity: Float = 1,
             maxWidth: CGFloat? = nil, layer: RenderLayer) {
    ctx.drawText(text, xPt: Float(x), yPt: Float(style.drawnTop(centringCapsOn: midY, scale: CGFloat(ctx.scale))), role: style.role,
                 sizePt: style.size, color: color, opacity: opacity, maxWidthPt: maxWidth, layer: layer, features: style.features)
  }

  func drawRing(_ frame: CGRect, amount: Float, radius: CGFloat, layer: RenderLayer) {
    guard amount > 0 else { return }
    ui.drawFocusRing(frame, amount: amount, radius: Float(radius + ui.tokens.ringOutset), layer: layer)
  }

  /// What a checkbox, a radio button and a field are drawn on.
  func drawWell(_ ctx: RenderContext, _ frame: CGRect, radius: CGFloat, look: StateLook, border: SIMD4<Float>, layer: RenderLayer) {
    ctx.addRect(frame, radiusPt: Float(radius), fill: ctx.palette.surface, border: border, borderWidthPt: 1, opacity: look.opacity, layer: layer)
    Surface.wash(ctx, frame, radius: radius, look, theme.segments.wash(ctx), opacity: look.opacity, layer: layer)
  }

  func color(_ ink: Ink, _ ctx: RenderContext) -> SIMD4<Float> { theme.color(ink, ctx.palette) }

  /// How far something that's on or off has come to being on.
  func on(_ id: String, _ isOn: Bool) -> Float {
    Float(max(0, min(1, motion.eased(id, .on, to: isOn ? 1 : 0, theme.motions.toggle))))
  }
}

func mix(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
  func at(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
  return CGRect(x: at(a.minX, b.minX), y: at(a.minY, b.minY), width: max(1, at(a.width, b.width)), height: max(1, at(a.height, b.height)))
}
