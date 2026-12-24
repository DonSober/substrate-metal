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
    let panel = chosen.map(content)
    let bar = segmentsSize(choices), gap = theme.labelGap.cg
    let size = CGSize(width: max(bar.width, panel?.size.width ?? 0), height: bar.height + (panel.map { gap + $0.size.height } ?? 0))
    return box(size) { [self] frame, layer in
      ui.part(control.part(\.root), frame: frame) { _ in
        let list = CGRect(origin: frame.origin, size: bar)
        ui.part(control.part(\.list), frame: list) { _ in
          drawSegments(id, choices, chosen: chosen, in: list, layer: layer) { control.part(\.tab, $0) }
        }
        guard let chosen, let panel else { return }
        let area = CGRect(x: frame.minX, y: list.maxY + gap, width: max(1, panel.size.width), height: panel.size.height)
        ui.part(control.part(\.panel, chosen, .init()), frame: area) { _ in draw(panel, in: area, layer: layer) }
      }
    }
  }
}
