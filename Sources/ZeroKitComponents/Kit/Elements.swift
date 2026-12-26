import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

/// What an element hands to those in it: its state, and the ink of its text. A `kit.box` in one reads it as `kit.around`.
public struct Around {
  public var state = PartState.rest
  /// How far it has come to being on.
  public var on: Float = 0
  public var ink: SIMD4<Float>?
}

/// Lists an element's children, with `if` and `for`.
@resultBuilder public enum KitContent {
  public static func buildExpression(_ box: KitBox) -> [KitBox] { [box] }
  public static func buildExpression(_ boxes: [KitBox]) -> [KitBox] { boxes }
  public static func buildBlock() -> [KitBox] { [] }
  public static func buildBlock(_ only: [KitBox]) -> [KitBox] { only }
  public static func buildBlock(_ parts: [KitBox]...) -> [KitBox] { parts.flatMap { $0 } }
  public static func buildOptional(_ part: [KitBox]?) -> [KitBox] { part ?? [] }
  public static func buildEither(first: [KitBox]) -> [KitBox] { first }
  public static func buildEither(second: [KitBox]) -> [KitBox] { second }
  public static func buildArray(_ parts: [[KitBox]]) -> [KitBox] { parts.flatMap { $0 } }
}

/// Elements: a style, maybe a primitive's part, and what's in it. The style lays its children out and draws them, so no
/// position is written by hand:
///
///     let star = keeper.toggle(id, isOn.checked, label: "Star")
///     return row(.chip, star.part(\.root)) {
///       icon("star")
///       label("Star")
///     }
///
/// - One given a part is that part: it takes its input, and its style's states are the part's.
/// - One without takes the state of the element it's in. So a mark in a button lights up as the button does.
extension Kit {
  /// Children side by side.
  public func row(_ style: Style = .none, _ part: AnyPart? = nil, isOn: Bool? = nil, @KitContent _ content: () -> [KitBox] = { [] }) -> KitBox {
    element(.row, style, part, isOn, content)
  }

  /// Children one under another.
  public func column(_ style: Style = .none, _ part: AnyPart? = nil, isOn: Bool? = nil, @KitContent _ content: () -> [KitBox] = { [] }) -> KitBox {
    element(.column, style, part, isOn, content)
  }

  /// Children one over another, each in the middle or where it's `anchored`. A shape over another's text needs `ctx.raised`.
  public func stack(_ style: Style = .none, _ part: AnyPart? = nil, isOn: Bool? = nil, @KitContent _ content: () -> [KitBox] = { [] }) -> KitBox {
    element(.stack, style, part, isOn, content)
  }

  /// Children in rows of `columns`, all as wide as each other. The style's `gap` is between them both ways.
  public func grid(_ style: Style = .none, columns: Int, @KitContent _ content: () -> [KitBox]) -> KitBox {
    let children = content(), gap = style.layout.gap, line = Style { $0.gap = Size(gap); $0.fills = true }
    return column(style) {
      for start in stride(from: 0, to: children.count, by: columns) {
        row(line) {
          for i in start..<(start + columns) { i < children.count ? children[i].sized(width: .fill) : spacer() }
        }
      }
    }
  }

  /// An icon in the ink of the element it's in, unless it's given one.
  public func icon(_ symbol: Symbol, ink: Paint? = nil) -> KitBox {
    box(CGSize(width: symbol.size, height: symbol.size), as: .icon(symbol.name)) { [self] ctx, frame in
      ctx.draw(symbol, center: CGPoint(x: frame.midX, y: frame.midY), color: ink?.color(ctx) ?? around.ink ?? ctx.palette.textPrimary)
    }
  }

  public func icon(_ name: String, size: CGFloat = 14, ink: Paint? = nil) -> KitBox { icon(Symbol(name, size: size), ink: ink) }

  /// Text on as many lines as it needs, in at most the width of what it's in. `lineHeight` nil: the font's own.
  public func paragraph(_ words: String, _ style: TextStyle? = nil, ink: Paint? = nil, wrap: TextWrap = .pretty, lineHeight: CGFloat? = nil) -> KitBox {
    guard let atlas = ui.context?.atlas else { return box(.zero) { _, _ in } }
    let style = style ?? lettering ?? text
    return Box(Paragraph(words, style, wrap: wrap, lineHeightPt: lineHeight), atlas) { [self] lines in
      let piece = Piece(size: lines.size) { [self] ctx, frame in
        ui.says(words)
        ctx.drawParagraph(lines, xPt: Float(frame.minX), yPt: Float(frame.minY), color: ink?.color(ctx) ?? around.ink ?? ctx.palette.textPrimary)
      }
      return tree == nil ? piece : watched(piece, .text(words), .text(style))
    }
  }

  /// Takes the room a row or a column has left.
  public func spacer() -> KitBox { Box<Piece>().sized(width: .fill, height: .fill) }

  /// A primitive's part drawn as a button: a popup's trigger, say.
  public func button(_ part: AnyPart, _ face: ButtonFace, _ style: ButtonStyle) -> KitBox {
    box(size(face, style), as: .control("Button"), look: .button(style), part: part) { [self] ctx, frame in
      // Whether it's busy is in its semantics. Its state is read once, where it's drawn: reading it costs four lookups.
      ui.part(part, frame: frame) { drawButton(ctx, $0, $0.semantics.isBusy ? ButtonFace(title: "…") : face, style) }
    }
  }

  /// A box with something drawn after it, like the popup it opens.
  public func attached(_ box: KitBox, _ after: @escaping @MainActor (RenderContext, CGRect) -> Void) -> KitBox {
    box.sealed(as: Piece(size: box.size) { [self] ctx, frame in
      box.place(in: frame) { piece, rect in piece.draw(ctx, rect) }
      let outer = around
      around = Around()
      defer { around = outer }
      after(ctx, frame)
    })
  }

  // MARK: Making one

  private func element(_ axis: KitBox.Axis, _ style: Style, _ part: AnyPart?, _ isOn: Bool?, _ content: () -> [KitBox]) -> KitBox {
    let layout = style.layout, outer = lettering
    if let text = layout.text { lettering = text }
    let align: KitBox.Align = switch layout.align {
    case .start: .start
    case .center: .center
    case .end: .end
    }
    var inside = Box(axis, gap: layout.gap, align: align, content())
    lettering = outer
    inside = inside.padding(leading: layout.leading, trailing: layout.trailing, top: layout.top, bottom: layout.bottom)
    if let width = layout.width { inside.width = .fixed(width) } else if layout.fills { inside.width = .fill }
    if let height = layout.height { inside.height = .fixed(height) }
    if let limits = layout.limits {
      inside = inside.limited(minWidth: limits.minWidth, maxWidth: limits.maxWidth, minHeight: limits.minHeight, maxHeight: limits.maxHeight)
    }
    return inside.sealed(as: Piece(size: inside.size) { [self, inside] ctx, frame in
      guard let part else { return draw(ctx, axis, nil, frame, style, layout, around.state, isOn.map { $0 ? 1 : 0 } ?? around.on, nil, inside) }
      ui.part(part, frame: frame) { look in
        var state = look.state
        if let isOn { state.isOn = isOn }
        draw(ctx, axis, part, frame, style, layout, state, on(part.ref.description, state.isOn), look.presence, inside)
      }
    })
  }

  private func draw(_ ctx: RenderContext, _ axis: KitBox.Axis, _ part: AnyPart?, _ frame: CGRect, _ style: Style, _ layout: Style.Layout,
                    _ state: PartState, _ on: Float, _ presence: Float?, _ inside: KitBox) {
    let tree = tree
    tree?.enter(ctx, axis == .row ? .row : axis == .column ? .column : .stack, .style(style), part, frame, state, on: on)
    defer { tree?.leave() }
    let outer = around
    let now = style.settled(ctx, state, on: on, presence: presence ?? 1, ink: outer.ink ?? ctx.palette.textPrimary)
    around = Around(state: state, on: on, ink: now.ink ?? outer.ink)
    if let wash = now.wash, wash.ink != 1 {
      var ink = around.ink ?? ctx.palette.textPrimary
      ink.w *= wash.ink
      around.ink = ink
    }
    defer { around = outer }

    @MainActor func children() {
      guard !inside.isEmpty else { return }
      @MainActor func place() { if layout.clips { ctx.withClip(frame, pieces) } else { pieces() } }
      @MainActor func pieces() { inside.place(in: frame) { piece, rect in piece.draw(ctx, rect) } }
      // What a tuned state shrinks is what's on it.
      let size = now.wash?.size ?? 1
      if size != 1 { ctx.withScale(size, pivotPt: CGPoint(x: frame.midX, y: frame.midY), place) } else { place() }
    }
    @MainActor func body() {
      let radius = min(now.radius, min(frame.width, frame.height) / 2)
      if layout.isHouse { drawHouse(ctx, frame, radius: radius) } else { style.drawSurface(ctx, frame, now) }
      if layout.hasRing ?? (presence != nil) { drawRing(frame, amount: state.focus, radius: radius, isInside: layout.ringIsInside) }
      // Over glass, or whatever it drew for itself.
      if layout.raises { ctx.raised(children) } else { children() }
    }
    @MainActor func scaled() {
      if now.scale != 1 { ctx.withScale(now.scale, pivotPt: CGPoint(x: frame.midX, y: frame.midY), body) } else { body() }
    }
    if now.opacity != 1 { ctx.withOpacity(now.opacity, scaled) } else { scaled() }
  }
}
