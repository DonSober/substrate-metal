import CoreGraphics
import ZeroKitCore
import ZeroKitMotion
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

extension Kit {
  /// A small info button that shows some text while hovered or focused.
  public func tooltip(_ id: String, _ text: String, label: String = "Help", keepsState: Bool = false) -> KitBox {
    let placement = PopupPlacement(side: .top, sideOffset: theme.popupOffset.cg)
    let control = keeper.tooltip(id, PopupOptions(placement: placement, animation: .init(MotionToken.fade, MotionToken.exit)), staysKept: keepsState)
    let face = ButtonFace(title: "", icon: Symbol("questionmark", size: 11)), style = theme[button: .icon]
    return attached(button(control.part(\.trigger, "", .init(text, trigger: .init(label: label))), face, style)) { [self] _, _ in
      guard control.api.popup.state.isMounted else { return }
      ui.floor(id) {
        let tip = column(theme.tooltip, control.part(\.content, "")) { paragraph(text) }.fitted(to: .infinity)
        if let spot = control.api.position(for: tip.size) { draw(tip, in: spot.frame) }
      }
    }
  }
}
