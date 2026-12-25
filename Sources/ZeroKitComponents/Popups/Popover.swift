import CoreGraphics
import ZeroKitCore
import ZeroKitMotion
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

extension Kit {
  /// A button that opens a panel of content beside it. `content` is asked for only while it's open, and may have popups
  /// of its own: they open above it.
  public func popover(_ id: String, _ title: String, isOpen: Control<Bool>, variant: ButtonVariant = .standard, icon: Symbol? = nil,
                      isDisabled: Bool = false, keepsState: Bool = false, content: @escaping @MainActor () -> KitBox) -> KitBox {
    let control = keeper.popover(id, PopupOptions(open: isOpen, placement: below, animation: .init(MotionToken.fade, MotionToken.exit)), staysKept: keepsState)
    let face = ButtonFace(title: title, icon: icon, end: theme.icons.opens), style = theme[button: variant]
    return attached(button(control.part(\.trigger, "", .init(label: title, isDisabled: isDisabled)), face, style)) { [self] _, _ in
      popup(id, control.api.popup, control.part(\.content, ""), position: { control.api.position(for: $0) }, content)
    }
  }

  /// Whatever you like in a house that grows out of what opened it, for any primitive with a popup. Call it where you
  /// draw its trigger, after it.
  ///
  /// - Parameters:
  ///   - part: The primitive's content part.
  ///   - position: Where one of a size goes.
  ///   - content: Asked for only while it's open.
  public func popup(_ id: String, _ popup: Popup, _ part: AnyPart, position: (CGSize) -> PopupPosition?, _ content: () -> KitBox) {
    let padding = theme.popoverPadding.cg, style = theme.panel
    guard let ctx = ui.context, popup.isOpen || motion.isShown(id, .grow) else { return }
    let grow = CGFloat(motion.eased(id, .grow, to: popup.isOpen ? 1 : 0, style.motions.morph, from: 0))
    let open = Float(max(0, min(1, grow)))
    // It keeps the last place it had while it closes.
    guard let panel = motion.panel(id, { PanelMotion(.none, style: style) }) else { return }

    @MainActor func house(_ target: CGRect) -> CGRect {
      let shell = mix(panel.origin, target, grow)
      let closed = min(theme.fieldRadius, panel.origin.height / 2)
      let radius = min(closed + (style.radius.cg - closed) * CGFloat(open), shell.height / 2)
      drawHouse(ctx, shell, radius: radius, open: open, opacity: min(1, open * 5))
      return shell
    }
    ui.floor(id) {
      if popup.state.isMounted {
        let inside = content()
        let size = CGSize(width: inside.size.width + 2 * padding, height: inside.size.height + 2 * padding)
        if let spot = position(size) {
          panel.topLeft = spot.frame.origin
          panel.size = spot.frame.size
          panel.origin = popup.anchorFrame ?? panel.origin
          let shown = ui.part(part, frame: spot.frame) { _ in
            tree?.enter(ctx, .control("Popover"), nil, part, spot.frame)
            defer { tree?.leave() }
            let shell = house(spot.frame)
            ctx.raised {
              ctx.withClip(shell) {
                ctx.withOpacity(max(0, open * 2 - 1)) { draw(inside, in: spot.frame.insetBy(dx: padding, dy: padding)) }
              }
            }
          }
          if shown { return }
        }
      }
      _ = house(CGRect(origin: panel.topLeft, size: panel.size))
    }
  }
}
