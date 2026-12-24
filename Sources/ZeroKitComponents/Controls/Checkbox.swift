import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

struct ToggleShape: Equatable {
  var label: String
  var isDisabled: Bool
}

@MainActor final class CheckboxSlot {
  typealias Instance = PrimitiveInstance<CheckboxOptions, CheckboxState, CheckboxApi, CheckboxSlots>
  let instance: Instance
  var shape: ToggleShape

  init(_ instance: Instance, shape: ToggleShape) {
    self.instance = instance
    self.shape = shape
  }
}

@MainActor final class SwitchSlot {
  typealias Instance = PrimitiveInstance<SwitchOptions, SwitchState, SwitchApi, SwitchSlots>
  let instance: Instance
  var shape: ToggleShape

  init(_ instance: Instance, shape: ToggleShape) {
    self.instance = instance
    self.shape = shape
  }
}

extension Kit {
  func checked(_ source: Control<Bool>) -> Control<CheckedState> {
    if let current = source.value {
      return Control(get: { source.value == true ? .on : .off }, set: { value, details in
        source.onChange?(value == .on, details)
      }, onCommit: { value, details in
        source.onCommit?(value == .on, details)
      })
    }
    return Control(initial: CheckedState(source.initial), onChange: { value, details in
      source.onChange?(value == .on, details)
    }, onCommit: { value, details in
      source.onCommit?(value == .on, details)
    })
  }

  /// A checkbox with a title.
  public func checkbox(_ id: String, _ title: String, checked: Control<CheckedState>, isDisabled: Bool = false,
                       keepsState: Bool = false) -> KitBox {
    let shape = ToggleShape(label: title, isDisabled: isDisabled)
    let slot = touch(&checkboxes, id, keep: keepsState) {
      var options = CheckboxOptions(checked) { $0.label = title; $0.isDisabled = isDisabled }
      let instance = ZeroKitUI.checkbox.make(id: id, host: ui.runtime, options: options)
      return SlotBox(CheckboxSlot(instance, shape: shape)) { $0.instance.destroy() }
    }
    if slot.value.shape != shape {
      slot.value.shape = shape
      slot.value.instance.setOptions(CheckboxOptions(checked) { $0.label = title; $0.isDisabled = isDisabled })
    }
    let width = ceil(theme.checkboxSize + 8 + labelWidth(title))
    return box(CGSize(width: width, height: 22)) { [weak self] frame, layer in
      guard let self, let ctx = self.ui.context else { return }
      self.ui.part(slot.value.instance.part(\.root), frame: frame) { look in
        let state = look.state
        let boxSize = self.theme.checkboxSize
        let box = CGRect(x: frame.minX, y: frame.midY - boxSize / 2, width: boxSize, height: boxSize)
        self.drawCheckboxMark(box, state: state, checked: slot.value.instance.state.checked, layer: layer)
        self.drawRing(ctx, box, amount: state.focus, radius: self.theme.checkboxRadius, layer: layer)
        let color = self.color(look.isDisabled ? .muted : .primary, ctx)
        Surface.label(ctx, title, self.theme.text, x: box.maxX + 8, in: frame, color: color,
                      layer: layer)
      }
    }
  }

  /// A checkbox whose value is a `Bool`.
  public func checkbox(_ id: String, _ title: String, isOn: Control<Bool>, isDisabled: Bool = false,
                       keepsState: Bool = false) -> KitBox {
    checkbox(id, title, checked: checked(isOn), isDisabled: isDisabled, keepsState: keepsState)
  }

  func drawCheckboxMark(_ box: CGRect, state: PartState, checked: CheckedState, layer: RenderLayer) {
    guard let ctx = self.ui.context else { return }
    let colors = ctx.palette
    let isOn = checked != .off
    let fill = isOn ? colors.accent : colors.surface
    let radius = theme.checkboxRadius
    ctx.addRect(box, radiusPt: Float(radius), fill: fill, border: isOn ? colors.accent : colors.borderStrong,
                borderWidthPt: isOn ? 0 : 1, layer: layer)
    if state.hover > 0 {
      ctx.addRect(box, radiusPt: Float(radius), fill: SIMD4(0, 0, 0, 0.06 * state.hover), layer: layer)
    }
    if state.press > 0 {
      ctx.addRect(box, radiusPt: Float(radius), fill: SIMD4(0, 0, 0, 0.12 * state.press), layer: layer)
    }
    switch checked {
    case .off:
      break
    case .mixed:
      ctx.addRect(CGRect(x: box.minX + 4, y: box.midY - 1, width: box.width - 8, height: 2), radiusPt: 1,
                  fill: SIMD4(1, 1, 1, 1), layer: layer)
    case .on:
      let path = CGRect(x: box.minX + 4.5, y: box.midY - 1, width: 7, height: 4)
      ctx.addRect(path, radiusPt: 1, fill: SIMD4(1, 1, 1, 1), layer: layer)
    }
  }

  /// A switch: a white pill in a tray that turns blue when on.
  public func switchControl(_ id: String, isOn: Control<Bool>, label: String? = nil, isDisabled: Bool = false,
                            keepsState: Bool = false) -> KitBox {
    let shape = ToggleShape(label: label ?? "", isDisabled: isDisabled)
    let slot = touch(&switches, id, keep: keepsState) {
      var options = SwitchOptions(isOn) { $0.label = label; $0.isDisabled = isDisabled }
      let instance = ZeroKitUI.switchControl.make(id: id, host: ui.runtime, options: options)
      return SlotBox(SwitchSlot(instance, shape: shape)) { $0.instance.destroy() }
    }
    if slot.value.shape != shape {
      slot.value.shape = shape
      slot.value.instance.setOptions(SwitchOptions(isOn) { $0.label = label; $0.isDisabled = isDisabled })
    }
    let size = theme.switchSize
    return box(size) { [weak self] frame, layer in
      guard let self, let ctx = self.ui.context else { return }
      self.ui.part(slot.value.instance.part(\.root), frame: frame) { look in
        let state = look.state
        let on = slot.value.instance.state.isOn
        let colors = ctx.palette
        let radius = frame.height / 2
        let fill = on ? colors.accent : colors.surfaceSubtle
        ctx.addRect(frame, radiusPt: Float(radius), fill: fill, border: on ? colors.accent : colors.border,
                   borderWidthPt: on ? 0 : 1, layer: layer)
        let thumbSize = frame.height - 4
        let x = on ? frame.maxX - thumbSize - 2 : frame.minX + 2
        let thumb = CGRect(x: x, y: frame.minY + 2, width: thumbSize, height: thumbSize)
        Surface.pill(ctx, thumb, fill: SIMD4(1, 1, 1, 1), hairline: .init(SIMD4(0, 0, 0, 0.08), width: 0.5),
                     shadows: [.init(SIMD4(0, 0, 0, 0.15), y: 1, sigma: 1)], layer: layer)
        self.drawRing(ctx, frame, amount: state.focus, radius: radius, layer: layer)
      }
    }
  }
}
