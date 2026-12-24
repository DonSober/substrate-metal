import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

extension Kit {
  /// A button that opens a panel of content beside it. `content` is asked for only while it's open, and may have popups
  /// of its own: they open above it.
  public func popover(_ id: String, _ title: String, isOpen: Control<Bool>, variant: ButtonVariant = .standard, icon: Symbol? = nil,
                      isDisabled: Bool = false, keepsState: Bool = false, content: @escaping @MainActor () -> KitBox) -> KitBox {
    let control = keeper.popover(id, PopupOptions(open: isOpen, placement: below, animation: .init(enter: 0.15, exit: 0.15)), staysKept: keepsState)
    let face = ButtonFace(title: title, icon: icon, end: theme.icons.opens), style = theme[button: variant]
    float { [self] in drawPopover($0, $1, id, control, content) }
    return box(size(face, style)) { [self] frame, layer in
      ui.part(control.part(\.trigger, "", .init(label: title, isDisabled: isDisabled)), frame: frame) { drawButton($0, face, style, layer: layer) }
    }
  }

  private func drawPopover(_ ctx: RenderContext, _ page: CGRect, _ id: String, _ control: ControlKeeper.PopoverInstance,
                           _ content: @MainActor () -> KitBox) {
    let popup = control.api.popup, padding = theme.popoverPadding.cg, style = theme.panel, place = place()
    guard popup.isOpen || motion.isShown(id, .grow) else { return }
    let grow = CGFloat(motion.eased(id, .grow, to: popup.isOpen ? 1 : 0, style.motions.morph, from: 0))
    let open = Float(max(0, min(1, grow)))
    // It keeps the last place it had while it closes.
    guard let panel = motion.panel(id, { PanelMotion(.none, style: style) }) else { return }

    @MainActor func house(_ target: CGRect) -> CGRect {
      let shell = mix(panel.origin, target, grow)
      let closed = min(theme.fieldRadius.cg, panel.origin.height / 2)
      let radius = min(closed + (style.radius.cg - closed) * CGFloat(open), shell.height / 2)
      theme.house(PanelLook.Shape(ctx: ctx, frame: shell, radius: radius, open: open, opacity: min(1, open * 5), glass: place.glass,
                                  content: place.content), finish)
      return shell
    }
    if popup.state.isMounted {
      let inside = content()
      let size = CGSize(width: inside.size.width + 2 * padding, height: inside.size.height + 2 * padding)
      if let spot = control.api.position(for: size) {
        panel.topLeft = spot.frame.origin
        panel.size = spot.frame.size
        panel.origin = popup.anchorFrame ?? panel.origin
        let shown = ui.part(control.part(\.content, ""), frame: spot.frame, z: place.z) { _ in
          let shell = house(spot.frame)
          ctx.withClip(shell) {
            ctx.withOpacity(max(0, open * 2 - 1)) {
              draw(inside, in: spot.frame.insetBy(dx: padding, dy: padding), layer: place.content)
            }
          }
        }
        if shown { return }
      }
    }
    _ = house(CGRect(origin: panel.topLeft, size: panel.size))
  }
}
