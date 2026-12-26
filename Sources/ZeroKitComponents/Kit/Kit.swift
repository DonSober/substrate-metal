import CoreGraphics
import ZeroKitMotion
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

/// One thing in a layout: its size, and how it draws itself where it's put.
public struct Piece {
  public var size: CGSize
  let draw: @MainActor (RenderContext, CGRect) -> Void

  public init(size: CGSize, draw: @escaping @MainActor (RenderContext, CGRect) -> Void) {
    self.size = size
    self.draw = draw
  }
}

public typealias KitBox = Box<Piece>

/// Ready-made controls: `ControlKeeper`'s behaviour, drawn as a `Theme` says. One kit per window.
///
///     kit.render(ctx) {
///       kit.draw(kit.button("save", "Save") { save() }, in: frame)
///     }
///
/// Ask for a control each time you draw. It does what it was last told to, and one no longer asked for is let go of.
/// It comes back as a `Box`, and so does one you make yourself with `box`, so either goes wherever the other does.
/// Menus, dialogs and the rest that floats lie over the page, in the order they opened.
@MainActor public final class Kit {
  public let ui: ZeroKitRenderer
  /// The controls' behaviour, for those you draw yourself.
  public let keeper: ControlKeeper
  /// How everything looks. For only some of it, see `themed`.
  public var theme: Theme
  public let toaster: Toaster

  let motion: KitMotion
  /// The questions being asked, and those still fading out.
  var questions: [Question] = []
  var toastRegion: ToastRegionInstance?
  /// The text style of the element being made, for what's in it.
  var lettering: TextStyle?
  /// The element being drawn, for what's in it.
  public internal(set) var around = Around()
  /// Set one to have each frame's elements reported to it.
  public var tree: ElementTree?
  private var widths: [Words: CGFloat] = [:]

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
    if ui.animation == nil { ui.animates() }
  }

  // MARK: Frames

  /// Renders a whole frame: begins it, runs `body`, and ends it.
  public func frame(_ ctx: RenderContext, pointer: CGPoint? = nil, _ body: () -> Void) {
    ui.begin(ctx, pointer: pointer)
    render(ctx, body)
    ui.end()
  }

  /// Renders inside a frame the page already began.
  public func render(_ ctx: RenderContext, _ body: () -> Void) {
    tree?.begin()
    ctx.withAppearance(isLight: theme.isLight ?? ctx.isLightMode) {
      body()
      for question in questions { draw(question, ctx) }
      drawToasts(ctx)
    }
    tree?.end()
    questions.removeAll { question in
      guard question.isAnswered, !question.control.api.popup.state.isMounted else { return false }
      question.control.destroy()
      return true
    }
    keeper.sweep()
    motion.sweep()
  }

  /// Places and draws a box of pieces.
  public func draw(_ box: KitBox, in frame: CGRect) {
    guard let ctx = ui.context else { return }
    box.place(in: frame) { piece, rect in piece.draw(ctx, rect) }
  }

  // MARK: Looks for some of it

  /// A box with the theme changed for it alone: its controls, and the popups they open.
  ///
  ///     kit.themed(kit.segmented(…)) { $0.finish = .glass }
  ///
  /// Make the box right there, not before: its controls are measured by the theme they're made under.
  public func themed(_ box: @autoclosure () -> KitBox, _ change: (inout Theme) -> Void) -> KitBox {
    var inner = theme
    change(&inner)
    // The controls read the theme both when they're measured and when they're drawn.
    return wearing(inner, box).mapped { [self] piece in
      Piece(size: piece.size) { [self] ctx, frame in wearing(inner) { piece.draw(ctx, frame) } }
    }
  }

  private func wearing<T>(_ inner: Theme, _ body: () -> T) -> T {
    let outer = theme
    theme = inner
    defer { theme = outer }
    return body()
  }

  /// The theme's text. Read this way, the rest of the theme isn't copied for every label.
  var text: TextStyle { theme.textLettering.value }

  // MARK: Boxes

  /// A box you draw yourself. With a primitive from `keeper` and the drawing below, that's a control of your own.
  ///
  ///     func star(_ id: String, isOn: Control<Bool>) -> KitBox {
  ///       let star = keeper.toggle(id, isOn.checked, label: "Star")
  ///       return box(CGSize(width: 26, height: 26)) { [self] ctx, frame in
  ///         ui.part(star.part(\.root), frame: frame) { look in … }
  ///       }
  ///     }
  ///
  /// `kind`, `look` and `part` are only what an `ElementTree` says of it.
  public func box(_ size: CGSize, as kind: @autoclosure () -> ElementTree.Kind = .drawing, look: @autoclosure () -> ElementTree.Look? = nil,
                  part: @autoclosure () -> AnyPart? = nil, _ draw: @escaping @MainActor (RenderContext, CGRect) -> Void) -> KitBox {
    guard tree != nil else { return Box(Piece(size: size, draw: draw), size: size) }
    return Box(watched(Piece(size: size, draw: draw), kind(), look(), part()), size: size)
  }

  func watched(_ piece: Piece, _ kind: ElementTree.Kind, _ look: ElementTree.Look?, _ part: AnyPart? = nil) -> Piece {
    Piece(size: piece.size) { [self] ctx, frame in
      tree?.enter(ctx, kind, look, part, frame)
      piece.draw(ctx, frame)
      tree?.leave()
    }
  }

  /// A tray of elements, as a box among the kit's.
  public func box(_ tray: Tray, controls: (any ElementControls)? = nil) -> KitBox {
    box(tray.size, as: .control("Tray")) { [self] ctx, frame in tray.draw(ctx, in: frame, theme.finish, controls: controls) }
  }

  /// A line of text. Without a `style` or an `ink` it takes those of the element it's in, or the theme's.
  public func label(_ words: String, _ style: TextStyle? = nil, ink: Paint? = nil, width: CGFloat? = nil, height: CGFloat = 18,
                    align: Box<Piece>.Align = .start) -> KitBox {
    let style = style ?? lettering ?? text
    let measured = labelWidth(words, style)
    return box(CGSize(width: width ?? measured, height: height), as: .text(words), look: .text(style)) { [self] ctx, frame in
      let x: CGFloat = switch align {
      case .start: frame.minX
      case .center: (frame.midX - measured / 2).rounded()
      case .end: frame.maxX - measured
      }
      ui.says(words)
      write(ctx, words, style, x: x, midY: frame.midY, ink?.color(ctx) ?? around.ink ?? ctx.palette.textPrimary,
            maxWidth: frame.width < measured - 0.5 ? frame.width : nil)
    }
  }

  /// How wide a line of text is, up to a whole point.
  public func labelWidth(_ text: String, _ style: TextStyle? = nil) -> CGFloat {
    let style = style ?? self.text
    let key = Words(text: text, role: style.role, size: style.size, features: style.features)
    if let found = widths[key] { return found }
    guard let ctx = ui.context else { return 0 }
    let width = ceil(style.width(text, ctx.atlas))
    // Text that never repeats, like a clock's, mustn't pile up.
    if widths.count > 4000 { widths.removeAll(keepingCapacity: true) }
    widths[key] = width
    return width
  }

  // MARK: Drawing, for controls of your own

  /// A line of text with its capitals centred on `midY`.
  public func write(_ ctx: RenderContext, _ text: String, _ style: TextStyle, x: CGFloat, midY: CGFloat, _ color: SIMD4<Float>,
                    opacity: Float = 1, maxWidth: CGFloat? = nil, layer: RenderLayer = .baseChrome) {
    ctx.drawText(text, xPt: Float(x), yPt: Float(style.drawnTop(centringCapsOn: midY, scale: CGFloat(ctx.scale))), role: style.role,
                 sizePt: style.size, color: color, opacity: opacity, maxWidthPt: maxWidth, layer: layer, features: style.features)
  }

  /// The keyboard's focus ring round a shape, or just inside its edge. `amount` is a part's `state.focus`.
  public func drawRing(_ frame: CGRect, amount: Float, radius: CGFloat, isInside: Bool = false, layer: RenderLayer = .baseChrome) {
    guard amount > 0 else { return }
    let inset = isInside ? ui.tokens.ringOutset : 0, radius = max(0, radius - inset)
    ui.drawFocusRing(frame.insetBy(dx: inset, dy: inset), amount: amount, radius: Float(radius + ui.tokens.ringOutset), layer: layer)
  }

  /// What everything that floats lies on. Draw what's on it with `ctx.raised`, so it's over the house's glass.
  public func drawHouse(_ ctx: RenderContext, _ frame: CGRect, radius: CGFloat, open: Float = 1, opacity: Float = 1) {
    let layer = houseLayer
    theme.house(PanelLook.Shape(ctx: ctx, frame: frame, radius: radius, open: open, opacity: opacity, glass: layer, content: layer), theme.finish)
  }

  var houseLayer: RenderLayer { theme.finish.content(on: .baseChrome) }

  public func color(_ paint: Paint, _ ctx: RenderContext) -> SIMD4<Float> { paint.color(ctx) }

  /// A value on its way to `target`, this frame. It's kept by `id` while you ask for it, and asks for frames while it
  /// moves. Asked for the first time it's there already, or sets off from `start`.
  public func eased(_ id: String, to target: Double, _ preset: MotionPreset, from start: Double? = nil) -> Double {
    motion.eased(id, .own, to: target, preset, from: start)
  }

  /// How far something that plays has come, from 0 to 1 over `seconds`: from when `plays` turns true, or `replay`. It's 1 once
  /// it's done and while it doesn't play, and with reduced motion. `repeats` starts it over, for as long as it plays.
  public func progress(_ id: String, plays: Bool, over seconds: Double, repeats: Bool = false) -> Double {
    motion.progress(id, plays: plays, over: seconds, repeats: repeats)
  }

  /// Plays a `progress` from its start.
  public func replay(_ id: String) { motion.replay(id) }

  /// How far something that's on or off has come to being on.
  func on(_ id: String, _ isOn: Bool) -> Float {
    Float(max(0, min(1, motion.eased(id, .on, to: isOn ? 1 : 0, theme.motions.toggle))))
  }
}

func mix(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
  func at(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
  return CGRect(x: at(a.minX, b.minX), y: at(a.minY, b.minY), width: max(1, at(a.width, b.width)), height: max(1, at(a.height, b.height)))
}
