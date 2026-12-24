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
    float(lift: 1) { [self] ctx, _ in
      guard control.api.popup.state.isMounted else { return }
      let lines = ctx.atlas.layout(Paragraph(text, theme.smallText), widthPt: theme.tooltipWidth.cg)
      let size = CGSize(width: ceil(lines.size.width) + 20, height: ceil(lines.size.height) + 12)
      guard let spot = control.api.position(for: size) else { return }
      let place = place()
      ui.part(control.part(\.content, ""), frame: spot.frame, z: place.z) { look in
        let frame = spot.frame
        theme.house(PanelLook.Shape(ctx: ctx, frame: frame, radius: min(10, frame.height / 2), opacity: look.presence, glass: place.glass,
                                    content: place.content), finish)
        ctx.drawParagraph(lines, xPt: Float(frame.minX + 10), yPt: Float(frame.minY + 6), color: ctx.palette.textPrimary, opacity: look.presence,
                          layer: place.content)
      }
    }
    let face = ButtonFace(title: "", icon: Symbol("questionmark", size: 11)), style = theme[button: .icon]
    return box(size(face, style)) { [self] frame, layer in
      ui.part(control.part(\.trigger, "", .init(text, trigger: .init(label: label))), frame: frame) { drawButton($0, face, style, layer: layer) }
    }
  }
}
