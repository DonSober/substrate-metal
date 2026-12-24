import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

@MainActor final class TooltipSlot {
  typealias Instance = PrimitiveInstance<TooltipOptions, PopupState, TooltipApi, TooltipSlots>
  let instance: Instance
  var shape: String

  init(_ instance: Instance, shape: String) {
    self.instance = instance
    self.shape = shape
  }
}

extension Kit {
  /// A small info button that shows a line of text while hovered or focused.
  public func tooltip(_ id: String, _ text: String, label: String = "Help", keepsState: Bool = false) -> KitBox {
    let shape = text
    let slot = touch(&tooltips, id, keep: keepsState) {
      let options = TooltipOptions(popup: PopupOptions(placement: PopupPlacement(side: .top, sideOffset: 8)))
      let instance = ZeroKitUI.tooltip.make(id: id, host: ui.runtime, options: options)
      return SlotBox(TooltipSlot(instance, shape: shape)) { $0.instance.destroy() }
    }
    if slot.value.shape != shape {
      slot.value.shape = shape
      let options = TooltipOptions(popup: PopupOptions(placement: PopupPlacement(side: .top, sideOffset: 8)))
      slot.value.instance.setOptions(options)
    }
    let style = theme[button: .icon]
    let textStyle = TextStyle(.medium, 12)
    let padding: CGFloat = 12
    let textWidth = ui.context.map { ceil(textStyle.width(text, $0.atlas)) } ?? 0
    let popupSize = CGSize(width: textWidth + padding * 2, height: 32)
    queue(PopupDraw(id: "tooltip/\(id)", order: 250) { [weak self] ctx, _ in
      guard let self, let instance = self.tooltips[id]?.value.instance else { return }
      guard instance.api.popup.state.isMounted else { return }
      guard let place = instance.api.position(for: popupSize) else { return }
      self.ui.part(instance.part(\.content, ""), frame: place.frame, z: 250) { look in
        ctx.withOpacity(look.presence) {
          let colors = ctx.palette
          ctx.addRect(look.frame, radiusPt: 10, fill: colors.surfaceElevated, border: colors.borderStrong,
                      borderWidthPt: 1, layer: .glassChrome)
          Surface.centredLabel(ctx, text, textStyle, in: look.frame, color: colors.textPrimary, layer: .glassChrome)
        }
      }
    })
    return box(CGSize(width: 22, height: style.height)) { [weak self] frame, layer in
      guard let self else { return }
      let instance = slot.value.instance
      self.ui.part(instance.part(\.trigger, "", .init(text, trigger: .init(label: label))), frame: frame) { look in
        self.drawButton(look, title: "?", icon: nil, style: style, layer: layer)
      }
    }
  }
}

