import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

struct InputShape: Equatable {
  var label: String?
  var placeholder: String?
  var isSearch: Bool
  var isDisabled: Bool
  var help: String?
}

@MainActor final class InputSlot {
  typealias FieldInstance = PrimitiveInstance<FieldOptions, FieldModel.State, FieldApi, FieldSlots>
  typealias InputInstance = PrimitiveInstance<InputOptions, InputState, InputApi, InputSlots>
  let field: FieldInstance
  let model: FieldModel
  let input: InputInstance
  var shape: InputShape

  init(field: FieldInstance, model: FieldModel, input: InputInstance, shape: InputShape) {
    self.field = field
    self.model = model
    self.input = input
    self.shape = shape
  }

  func destroy() {
    field.destroy()
    input.destroy()
  }
}

extension Kit {
  /// A text field with a label, help and an error message. `isSearch` draws the search capsule.
  public func textField(_ id: String, _ value: Control<String>, label: String? = nil, placeholder: String? = nil,
                        help: String? = nil, error: String? = nil, isSearch: Bool = false, isDisabled: Bool = false,
                        width: CGFloat = 200, showsLabel: Bool = true, keepsState: Bool = false) -> KitBox {
    let showsLabel = label != nil && showsLabel
    let shape = InputShape(label: label, placeholder: placeholder, isSearch: isSearch, isDisabled: isDisabled, help: help)
    let slot = touch(&inputs, id, keep: keepsState) {
      let model = FieldModel(id)
      let fieldOptions = FieldOptions(model) { $0.isDisabled = isDisabled }
      let fieldInstance = ZeroKitUI.field.make(id: "\(id)/field", host: ui.runtime, options: fieldOptions)
      let inputOptions = InputOptions(value) {
        $0.label = label
        $0.placeholder = placeholder
        $0.isSearch = isSearch
        $0.isDisabled = isDisabled
        $0.field = model
      }
      let inputInstance = ZeroKitUI.input.make(id: "\(id)/input", host: ui.runtime, options: inputOptions)
      return SlotBox(InputSlot(field: fieldInstance, model: model, input: inputInstance, shape: shape)) { $0.destroy() }
    }
    if slot.value.shape != shape {
      slot.value.shape = shape
      slot.value.field.setOptions(FieldOptions(slot.value.model) { $0.isDisabled = isDisabled })
      slot.value.input.setOptions(InputOptions(value) {
        $0.label = label
        $0.placeholder = placeholder
        $0.isSearch = isSearch
        $0.isDisabled = isDisabled
        $0.field = slot.value.model
      })
    }
    slot.value.model.setErrors(error.map { [$0] } ?? [])
    let fieldStyle = theme.field
    let labelHeight: CGFloat = showsLabel ? 18 : 0
    let bottomText = error ?? help
    let bottomHeight: CGFloat = bottomText == nil ? 0 : 16
    let gap: CGFloat = 4
    let totalHeight = labelHeight + (showsLabel ? gap : 0) + fieldStyle.height + (bottomText == nil ? 0 : gap) + bottomHeight
    let radius = isSearch ? fieldStyle.height / 2 : fieldStyle.radius
    return box(CGSize(width: width, height: totalHeight)) { [weak self] frame, layer in
      guard let self, let ctx = self.ui.context else { return }
      let slot = slot.value
      let fieldFrame = CGRect(x: frame.minX, y: frame.minY + labelHeight + (showsLabel ? gap : 0),
                              width: frame.width, height: fieldStyle.height)
      self.ui.part(slot.field.part(\.root), frame: frame) { _ in
        if showsLabel, let label {
          let labelFrame = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: labelHeight)
          self.ui.part(slot.field.part(\.label), frame: labelFrame) { look in
            Surface.label(ctx, label, self.theme.smallText, x: labelFrame.minX, in: labelFrame,
                          color: self.color(look.isDisabled ? .muted : .secondary, ctx), layer: layer)
          }
        }
        self.ui.part(slot.input.part(\.root), frame: fieldFrame) { _ in
          let controlPart = slot.input.part(\.control)
          let state = self.ui.state(of: controlPart.ref, isOn: false, isDisabled: slot.input.state.isDisabled)
          let hasClear = slot.input.state.isFilled && !slot.input.state.isLocked
          let style = TextEditorStyle {
            $0.font = self.theme.text.role
            $0.fontSizePt = fieldStyle.fontSize
            $0.drawsField = false
            $0.radiusPt = Float(radius)
            $0.leadingInsetPt = fieldStyle.padding
          }
          self.ui.textEditor(controlPart, frame: fieldFrame, text: slot.input.api.value,
                             trailingInsetPt: hasClear ? 24 : 0, layer: layer, style: style, background: { look in
            self.drawFieldBackground(ctx, fieldFrame, state: look.state, radius: radius, layer: layer)
          }) { [slot] text in
            slot.input.api.setText(text)
          }
          if hasClear {
            let clearFrame = CGRect(x: fieldFrame.maxX - 24, y: fieldFrame.minY + 6, width: 20, height: 20)
            self.ui.part(slot.input.part(\.clear), frame: clearFrame) { look in
              let x = clearFrame.midX, y = clearFrame.midY
              let color = self.color(look.isHovered ? .primary : .muted, ctx)
              ctx.addRect(CGRect(x: x - 4, y: y - 0.75, width: 8, height: 1.5), radiusPt: 0.75, fill: color, layer: layer)
              ctx.addRect(CGRect(x: x - 0.75, y: y - 4, width: 1.5, height: 8), radiusPt: 0.75, fill: color, layer: layer)
            }
          }
          self.drawRing(ctx, fieldFrame, amount: state.focus, radius: radius, layer: layer)
        }
        if let bottomText {
          let textFrame = CGRect(x: frame.minX, y: fieldFrame.maxY + gap, width: frame.width, height: bottomHeight)
          let isError = error != nil
          let part = isError ? self.ui.part(slot.field.part(\.error, "", .init()), frame: textFrame) { _ in
            Surface.label(ctx, bottomText, self.theme.smallText, x: textFrame.minX, in: textFrame,
                          color: self.color(.danger, ctx), layer: layer)
          } : self.ui.part(slot.field.part(\.description), frame: textFrame) { _ in
            Surface.label(ctx, bottomText, self.theme.smallText, x: textFrame.minX, in: textFrame,
                          color: self.color(.muted, ctx), layer: layer)
          }
          _ = part
        }
      }
    }
  }
}
