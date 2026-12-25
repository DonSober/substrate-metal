import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

extension Kit {
  /// Something with more to show: `summary` has the button that opens it, and `details` slide out under that.
  ///
  ///     kit.disclosure("shipping") { trigger, isOpen in
  ///       row(.line) { label("Shipping"); spacer(); row(.iconButton, trigger) { icon(isOpen ? "chevron.up" : "chevron.down") } }
  ///     } details: {
  ///       paragraph(terms)
  ///     }
  public func disclosure(_ id: String, _ style: Style = .none, isOpen: Control<Bool> = Control(initial: false), label: String? = nil, keepsState: Bool = false,
                         summary: (_ trigger: AnyPart, _ isOpen: Bool) -> KitBox, details: () -> KitBox) -> KitBox {
    let control = keeper.collapsible(id, isOpen, label: label, staysKept: keepsState), open = control.state.isOpen
    let shown = CGFloat(max(0, min(1, motion.eased(id, .grow, to: open ? 1 : 0, theme.motions.slide))))
    return column(style, control.part(\.root)) {
      summary(control.part(\.trigger), open)
      if open || shown > 0 { unrolled(details(), by: shown, open ? control.part(\.panel, "", .init()) : nil) }
    }
  }

  /// A box with only the top of it showing, `share` of its height.
  private func unrolled(_ inside: KitBox, by share: CGFloat, _ part: AnyPart?) -> KitBox {
    let piece = Piece(size: inside.size) { [self] ctx, frame in
      let whole = inside.fitted(to: frame.width)
      let body = { [self] in draw(whole, in: CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: whole.size.height)) }
      if let part { ui.part(part, frame: frame, clip: frame) { _ in body() } } else { ctx.withClip(frame, body) }
    }
    return Box(piece, size: inside.size) { width in CGSize(width: width, height: inside.fitted(to: width).size.height * share) }.sized(width: .fill)
  }
}
