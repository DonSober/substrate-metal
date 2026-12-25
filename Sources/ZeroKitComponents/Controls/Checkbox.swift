import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

extension Kit {
  /// A checkbox with a title.
  public func checkbox(_ id: String, _ title: String, checked: Control<CheckedState>, isDisabled: Bool = false,
                       keepsState: Bool = false) -> KitBox {
    let control = keeper.checkbox(id, checked, label: title, isDisabled: isDisabled, staysKept: keepsState)
    let checked = control.state.checked
    return row(theme.choice, control.part(\.root), isOn: checked != .off) {
      stack(theme.checkbox) { stack(.kitTick) { icon(checked == .mixed ? theme.icons.mixed : theme.icons.check) } }
      label(title)
    }
  }

  /// A checkbox whose value is a `Bool`.
  public func checkbox(_ id: String, _ title: String, isOn: Control<Bool>, isDisabled: Bool = false,
                       keepsState: Bool = false) -> KitBox {
    checkbox(id, title, checked: isOn.checked, isDisabled: isDisabled, keepsState: keepsState)
  }

  /// A switch: a white pill in a tray that takes the accent colour as it goes on.
  public func switchControl(_ id: String, isOn: Control<Bool>, label: String? = nil, isDisabled: Bool = false,
                            keepsState: Bool = false) -> KitBox {
    let control = keeper.switchControl(id, isOn, label: label, isDisabled: isDisabled, staysKept: keepsState)
    return stack(theme.switchTrack, control.part(\.root), isOn: control.state.isOn) {
      box(.zero) { [self] ctx, room in
        // Pressed, it stretches toward where it's going.
        let width = room.height * (1 + 0.18 * CGFloat(around.state.press))
        drawHandle(ctx, CGRect(x: room.minX + (room.width - width) * CGFloat(around.on), y: room.minY, width: width, height: room.height))
      }.sized(width: .fill, height: .fill)
    }
  }

  /// What's taken hold of: a switch's pill and a slider's.
  func drawHandle(_ ctx: RenderContext, _ frame: CGRect, opacity: Float = 1) {
    Surface.pill(ctx, frame, fill: SIMD4(1, 1, 1, 1), hairline: .init(SIMD4(0, 0, 0, 0.1), width: 0.5),
                 shadows: [.init(SIMD4(0, 0, 0, 0.16), y: 1, sigma: 1.5)], opacity: opacity)
  }
}
