import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

struct ToggleButtonShape: Equatable {
  var label: String
  var isDisabled: Bool
}

@MainActor final class ToggleSlot {
  typealias Instance = PrimitiveInstance<ToggleOptions, ToggleState, ToggleApi, ToggleSlots>
  let instance: Instance
  var shape: ToggleButtonShape

  init(_ instance: Instance, shape: ToggleButtonShape) {
    self.instance = instance
    self.shape = shape
  }
}

extension Kit {
  /// A button that stays pressed until pressed again.
  public func toggle(_ id: String, _ title: String, isOn: Control<Bool>, isDisabled: Bool = false,
                     keepsState: Bool = false) -> KitBox {
    let shape = ToggleButtonShape(label: title, isDisabled: isDisabled)
    let pressed = checked(isOn)
    let slot = touch(&toggles, id, keep: keepsState) {
      var options = ToggleOptions(pressed) { $0.label = title; $0.isDisabled = isDisabled }
      let instance = ZeroKitUI.toggle.make(id: id, host: ui.runtime, options: options)
      return SlotBox(ToggleSlot(instance, shape: shape)) { $0.instance.destroy() }
    }
    if slot.value.shape != shape {
      slot.value.shape = shape
      slot.value.instance.setOptions(ToggleOptions(pressed) { $0.label = title; $0.isDisabled = isDisabled })
    }
    let padding: CGFloat = 12
    let width = ceil(labelWidth(title) + padding * 2)
    return box(CGSize(width: width, height: 28)) { [weak self] frame, layer in
      guard let self, let ctx = self.ui.context else { return }
      let instance = slot.value.instance
      self.ui.part(instance.part(\.root), frame: frame) { look in
        let state = look.state
        let colors = ctx.palette
        let isOn = instance.state.pressed == .on
        let radius = frame.height / 2
        let opacity: Float = look.isDisabled ? 0.4 : 1
        Surface.pill(ctx, frame, fill: isOn ? colors.accentSoft : colors.surfaceElevated,
                     hairline: .init(isOn ? colors.accent : colors.border),
                     shadows: isOn ? [] : [.init(SIMD4(0, 0, 0, 0.06), y: 1, sigma: 1)], opacity: opacity, layer: layer)
        if state.hover > 0 {
          ctx.addRect(frame, radiusPt: Float(radius), fill: SIMD4(1, 1, 1, 0.06 * state.hover), opacity: opacity, layer: layer)
        }
        if state.press > 0 {
          ctx.addRect(frame, radiusPt: Float(radius), fill: SIMD4(0, 0, 0, 0.1 * state.press), opacity: opacity, layer: layer)
        }
        let color = self.color(look.isDisabled ? .muted : isOn ? .accent : .primary, ctx)
        Surface.centredLabel(ctx, title, self.theme.text, in: frame, color: color, opacity: opacity, layer: layer)
        self.drawRing(ctx, frame, amount: state.focus, radius: radius, layer: layer)
      }
    }
  }
}
