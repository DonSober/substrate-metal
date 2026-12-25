import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

extension Kit {
  /// A column of radio options, one chosen.
  public func radioGroup(_ id: String, _ choices: [Segment], value: Control<String?>, label: String? = nil,
                         isDisabled: Bool = false, keepsState: Bool = false) -> KitBox {
    let control = keeper.radioGroup(id, choices.map(\.item), value, label: label, axis: .vertical, isDisabled: isDisabled, staysKept: keepsState)
    return column(.kitOptions, control.part(\.root)) {
      for choice in choices {
        row(theme.option, control.part(\.item, choice.key), isOn: control.state.value == choice.key) {
          stack(theme.radio) { stack(.kitDot) }
          self.label(choice.title)
        }
      }
    }
  }
}
