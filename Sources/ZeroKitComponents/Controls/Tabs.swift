import CoreGraphics
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

extension Kit {
  /// A row of tabs and the panel of the selected one.
  public func tabs(_ id: String, _ choices: [Segment], value: Control<String?>, label: String? = nil,
                   keepsState: Bool = false, content: @MainActor (String) -> KitBox) -> KitBox {
    let control = keeper.tabs(id, choices.map(\.item), value, label: label, staysKept: keepsState)
    let chosen = control.state.value ?? choices.first { !$0.isDisabled }?.key
    return column(.kitTabs, control.part(\.root)) {
      box(segmentsSize(choices), as: .control("Tab list"), part: control.part(\.list)) { [self] ctx, frame in
        ui.part(control.part(\.list), frame: frame) { _ in
          drawSegments(ctx, id, choices, chosen: chosen, in: frame) { control.part(\.tab, $0) }
        }
      }
      if let chosen { column(.none, control.part(\.panel, chosen, .init())) { content(chosen) } }
    }
  }
}
