import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

@MainActor final class PopoverSlot {
  typealias Instance = PrimitiveInstance<PopupOptions, PopupState, PopoverApi, PopoverSlots>
  let instance: Instance
  var shape: String

  init(_ instance: Instance, shape: String) {
    self.instance = instance
    self.shape = shape
  }
}

extension Kit {
  /// A button that opens a panel of content beside it.
  public func popover(_ id: String, _ title: String, isOpen: Control<Bool>, variant: ButtonVariant = .standard,
                      keepsState: Bool = false, content: @escaping @MainActor () -> KitBox) -> KitBox {
    let shape = title
    let slot = touch(&popovers, id, keep: keepsState) {
      let options = PopupOptions(open: isOpen, placement: PopupPlacement(side: .bottom, sideOffset: 8),
                                 animation: .init(enter: 0.15, exit: 0.1))
      let instance = ZeroKitUI.popover.make(id: id, host: ui.runtime, options: options)
      return SlotBox(PopoverSlot(instance, shape: shape)) { $0.instance.destroy() }
    }
    if slot.value.shape != shape {
      slot.value.shape = shape
      slot.value.instance.setOptions(PopupOptions(open: isOpen, placement: PopupPlacement(side: .bottom, sideOffset: 8),
                                                  animation: .init(enter: 0.15, exit: 0.1)))
    }
    let contentBox = content()
    let padding = theme.panel.padding
    let contentSize = CGSize(width: contentBox.size.width + padding * 2, height: contentBox.size.height + padding * 2)
    let buttonStyle = resolvedButtonStyle(variant, nil)
    let width = ceil(labelWidth(title) + buttonStyle.padding * 2)
    queue(PopupDraw(id: "popover/\(id)", order: 200) { [weak self] ctx, _ in
      guard let self, let slot = self.popovers[id]?.value else { return }
      let instance = slot.instance
      guard instance.api.popup.state.isMounted else { return }
      guard let place = instance.api.position(for: contentSize) else { return }
      self.ui.part(instance.part(\.content, ""), frame: place.frame, z: 200) { look in
        ctx.withOpacity(look.presence) {
          self.drawPanel(ctx, look.frame, layer: .glassChrome)
          let inner = look.frame.insetBy(dx: padding, dy: padding)
          contentBox.place(in: inner) { piece, rect in piece.draw(rect, .glassChrome) }
        }
      }
    })
    return box(CGSize(width: max(width, 60), height: buttonStyle.height)) { [weak self] frame, layer in
      guard let self, let ctx = self.ui.context else { return }
      let instance = slot.value.instance
      self.ui.part(instance.part(\.trigger, "", .init(label: title)), frame: frame) { look in
        self.drawButton(look, title: title, icon: nil, style: buttonStyle, layer: layer)
        if instance.api.isOpen {
          self.drawRing(ctx, frame, amount: 0.4, radius: buttonStyle.radius ?? frame.height / 2, layer: layer)
        }
      }
    }
  }
}
