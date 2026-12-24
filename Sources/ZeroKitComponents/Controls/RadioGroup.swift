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
    let side = theme.checkboxSize.cg, height = theme.optionHeight.cg
    let words = choices.reduce(0) { max($0, labelWidth($1.title)) }
    return box(CGSize(width: side + theme.labelGap.cg + words, height: CGFloat(choices.count) * height)) { [self] frame, layer in
      ui.part(control.part(\.root), frame: frame) { _ in
        for (index, choice) in choices.enumerated() {
          let row = CGRect(x: frame.minX, y: frame.minY + CGFloat(index) * height, width: frame.width, height: height)
          let part = control.part(\.item, choice.key)
          ui.part(part, frame: row) { look in
            guard let ctx = ui.context else { return }
            let circle = CGRect(x: row.minX, y: row.midY - side / 2, width: side, height: side)
            let on = on(part.ref.description, control.state.value == choice.key)
            drawMark(ctx, circle, radius: side / 2, look.state, on: on, title: choice.title, layer: layer) { opacity in
              let dot = circle.insetBy(dx: side * 0.32, dy: side * 0.32)
              ctx.addRect(dot, radiusPt: Float(dot.width / 2), fill: SIMD4(1, 1, 1, 1), opacity: opacity, layer: layer)
            }
          }
        }
      }
    }
  }
}
