import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

extension Kit {
  /// A small info button that shows some text while hovered or focused.
  public func tooltip(_ id: String, _ text: String, label: String = "Help", keepsState: Bool = false) -> KitBox {
    let placement = PopupPlacement(side: .top, sideOffset: theme.popupOffset.cg)
    let control = keeper.tooltip(id, PopupOptions(placement: placement, animation: .init(enter: 0.12, exit: 0.1)), staysKept: keepsState)
    let face = ButtonFace(title: "", icon: Symbol("questionmark", size: 11)), style = theme[button: .icon]
    return box(size(face, style)) { [self] ctx, frame in
      ui.part(control.part(\.trigger, "", .init(text, trigger: .init(label: label))), frame: frame) { drawButton(ctx, $0, face, style) }
      guard control.api.popup.state.isMounted else { return }
      let lines = ctx.atlas.layout(Paragraph(text, theme.smallText), widthPt: theme.tooltipWidth.cg)
      let size = CGSize(width: ceil(lines.size.width) + 20, height: ceil(lines.size.height) + 12)
      guard let spot = control.api.position(for: size) else { return }
      ui.popup(control.part(\.content, ""), frame: spot.frame) { [self] look in
        let frame = spot.frame
        drawHouse(ctx, frame, radius: min(10, frame.height / 2), opacity: look.presence)
        ctx.raised {
          ctx.drawParagraph(lines, xPt: Float(frame.minX + 10), yPt: Float(frame.minY + 6), color: ctx.palette.textPrimary, opacity: look.presence)
        }
      }
    }
  }
}
