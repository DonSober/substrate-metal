import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

/// What's on a button, side by side.
public struct ButtonFace {
  public var title: String
  public var icon: Symbol?
  /// An icon at its end: that it opens something.
  public var end: Symbol?

  public init(title: String = "", icon: Symbol? = nil, end: Symbol? = nil) {
    self.title = title
    self.icon = icon
    self.end = end
  }

  static let iconWidth: CGFloat = 16
  static let gap: CGFloat = 6
}

extension Kit {
  /// A button, with its action run as soon as it's pressed.
  public func button(_ id: String, _ title: String, variant: ButtonVariant = .standard, icon: Symbol? = nil,
                     label: String? = nil, isDisabled: Bool = false, keepsState: Bool = false,
                     action: @escaping @MainActor () throws -> Void) -> KitBox {
    let control = keeper.button(id, label: label ?? title, isDisabled: isDisabled, staysKept: keepsState, action: action)
    return button(control, ButtonFace(title: title, icon: icon), theme[button: variant])
  }

  /// A button whose action runs asynchronously, showing as pending until it returns.
  public func button(_ id: String, _ title: String, variant: ButtonVariant = .standard, icon: Symbol? = nil,
                     label: String? = nil, isDisabled: Bool = false, keepsState: Bool = false,
                     wait action: @escaping @MainActor () async throws -> Void) -> KitBox {
    let control = keeper.button(id, label: label ?? title, isDisabled: isDisabled, staysKept: keepsState, wait: action)
    return button(control, ButtonFace(title: title, icon: icon), theme[button: variant])
  }

  private func button(_ control: ControlKeeper.ButtonInstance, _ face: ButtonFace, _ style: ButtonStyle) -> KitBox {
    box(size(face, style)) { [self] ctx, frame in
      ui.part(control.part(\.root), frame: frame) { look in
        drawButton(ctx, look, control.state.isPending ? ButtonFace(title: "…") : face, style)
      }
    }
  }

  /// A button that stays pressed until pressed again.
  public func toggle(_ id: String, _ title: String, isOn: Control<Bool>, variant: ButtonVariant = .standard, icon: Symbol? = nil,
                     isDisabled: Bool = false, keepsState: Bool = false) -> KitBox {
    let control = keeper.toggle(id, isOn.checked, label: title, isDisabled: isDisabled, staysKept: keepsState)
    let face = ButtonFace(title: title, icon: icon), style = theme[button: variant]
    return box(size(face, style)) { [self] ctx, frame in
      ui.part(control.part(\.root), frame: frame) { drawButton(ctx, $0, face, style) }
    }
  }

  private func width(_ face: ButtonFace, _ text: TextStyle) -> CGFloat {
    var width: CGFloat = 0
    if face.icon != nil { width += ButtonFace.iconWidth }
    if !face.title.isEmpty { width += labelWidth(face.title, text) + (width > 0 ? ButtonFace.gap : 0) }
    if let end = face.end { width += end.size + ButtonFace.gap }
    return width
  }

  /// How big a button is with that on it.
  public func size(_ face: ButtonFace, _ style: ButtonStyle) -> CGSize {
    let kind = style.kind
    let ends = (style.padding?.cg ?? kind.pillPadding) + (style.hasHouse ? kind.padding : 0)
    return CGSize(width: width(face, kind.text) + 2 * ends, height: style.height)
  }

  /// Any part drawn as a button: a primitive's trigger, say.
  public func drawButton(_ ctx: RenderContext, _ look: PartVisuals, _ face: ButtonFace, _ style: ButtonStyle) {
    let kind = style.kind, state = look.state, frame = look.frame
    let shown = (style.states ?? kind.style).look(state)
    let pill = style.hasHouse ? frame.insetBy(dx: kind.padding, dy: kind.padding) : frame
    if style.hasHouse { kind.house(ctx, frame, theme.finish, opacity: shown.opacity) }
    if style.isRaised { kind.pills(ctx, [Tray.Pill(frame: pill)], theme.finish, opacity: shown.opacity) }
    let content = kind.content(theme.finish)
    Surface.wash(ctx, pill, radius: pill.height / 2, shown, kind.wash(ctx), opacity: shown.opacity, layer: content)
    drawRing(frame, amount: state.focus, radius: frame.height / 2, layer: content)

    var ink = style.ink.map { color($0, ctx) } ?? kind.ink(ctx)
    ink.w *= shown.ink
    @MainActor func drawFace() {
      let text = kind.text
      var x = (frame.midX - width(face, text) / 2).rounded()
      if let icon = face.icon {
        ctx.draw(icon, center: CGPoint(x: x + ButtonFace.iconWidth / 2, y: frame.midY), color: ink, opacity: shown.opacity, layer: content)
        x += ButtonFace.iconWidth + ButtonFace.gap
      }
      if !face.title.isEmpty {
        write(ctx, face.title, text, x: x, midY: frame.midY, ink, opacity: shown.opacity, layer: content)
        x += labelWidth(face.title, text) + ButtonFace.gap
      }
      if let end = face.end {
        ctx.draw(end, center: CGPoint(x: x + end.size / 2, y: frame.midY), color: ink, opacity: shown.opacity * 0.7, layer: content)
      }
    }
    if shown.size == 1 { drawFace() } else { ctx.withScale(shown.size, pivotPt: CGPoint(x: frame.midX, y: frame.midY), drawFace) }
  }
}
