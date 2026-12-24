import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

struct RadioShape: Equatable {
  var items: [Segment]
  var label: String?
  var isDisabled: Bool
}

@MainActor final class RadioSlot {
  typealias Instance = RadioGroup.Instance
  let instance: Instance
  var shape: RadioShape

  init(_ instance: Instance, shape: RadioShape) {
    self.instance = instance
    self.shape = shape
  }
}

extension Kit {
  /// A column of radio options, one chosen.
  public func radioGroup(_ id: String, _ choices: [Segment], value: Control<String?>, label: String? = nil,
                         isDisabled: Bool = false, keepsState: Bool = false) -> KitBox {
    let shape = RadioShape(items: choices, label: label, isDisabled: isDisabled)
    let items = choices.map { NavigationItem($0.key, label: $0.title, isDisabled: $0.isDisabled) }
    let slot = touch(&radios, id, keep: keepsState) {
      var options = RadioGroup.Options(items: items, value: value, isDisabled: isDisabled, axis: .vertical)
      options.label = label
      let instance = RadioGroup.primitive.make(id: id, host: ui.runtime, options: options)
      return SlotBox(RadioSlot(instance, shape: shape)) { $0.instance.destroy() }
    }
    if slot.value.shape != shape {
      slot.value.shape = shape
      var options = RadioGroup.Options(items: items, value: value, isDisabled: isDisabled, axis: .vertical)
      options.label = label
      slot.value.instance.setOptions(options)
    }
    let rowHeight: CGFloat = 24
    let width = choices.map { choice in ceil((ui.context.map { theme.text.width(choice.title, $0.atlas) } ?? 0)) + 28 }.max() ?? 80
    return box(CGSize(width: max(width, 80), height: CGFloat(choices.count) * rowHeight)) { [weak self] frame, layer in
      guard let self, let ctx = self.ui.context else { return }
      let instance = slot.value.instance
      self.ui.part(instance.part(\.root), frame: frame) { _ in
        let selected = instance.state.value
        for (index, item) in choices.enumerated() {
          let row = CGRect(x: frame.minX, y: frame.minY + CGFloat(index) * rowHeight, width: frame.width, height: rowHeight)
          self.ui.part(instance.part(\.item, item.key), frame: row) { look in
            let state = look.state
            let size = self.theme.checkboxSize
            let circle = CGRect(x: row.minX, y: row.midY - size / 2, width: size, height: size)
            let colors = ctx.palette
            let isOn = selected == item.key
            ctx.addRect(circle, radiusPt: Float(size / 2), fill: isOn ? colors.accent : colors.surface,
                        border: isOn ? colors.accent : colors.borderStrong, borderWidthPt: isOn ? 0 : 1, layer: layer)
            if state.hover > 0 {
              ctx.addRect(circle, radiusPt: Float(size / 2), fill: SIMD4(0, 0, 0, 0.06 * state.hover), layer: layer)
            }
            if isOn {
              let dot = circle.insetBy(dx: size * 0.32, dy: size * 0.32)
              ctx.addRect(dot, radiusPt: Float(dot.width / 2), fill: SIMD4(1, 1, 1, 1), layer: layer)
            }
            let color = self.color(look.isDisabled ? .muted : .primary, ctx)
            Surface.label(ctx, item.title, self.theme.text, x: circle.maxX + 8, in: row, color: color, layer: layer)
            self.drawRing(ctx, row, amount: state.focus, radius: 8, layer: layer)
          }
        }
      }
    }
  }
}
