import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

public enum BadgeTone: Sendable {
  case neutral, accent, success, warning, danger
}

@MainActor final class BadgeSlot {
  typealias Instance = PrimitiveInstance<BadgeOptions, BadgeState, Void, BadgeSlots>
  let instance: Instance
  var shape: String

  init(_ instance: Instance, shape: String) {
    self.instance = instance
    self.shape = shape
  }
}

extension Kit {
  /// A small pill that labels a status or count.
  public func badge(_ id: String, _ title: String, tone: BadgeTone = .neutral, keepsState: Bool = false) -> KitBox {
    let slot = touch(&badges, id, keep: keepsState) {
      let instance = ZeroKitUI.badge.make(id: id, host: ui.runtime, options: BadgeOptions(title))
      return SlotBox(BadgeSlot(instance, shape: title)) { $0.instance.destroy() }
    }
    if slot.value.shape != title {
      slot.value.shape = title
      slot.value.instance.setOptions(BadgeOptions(title))
    }
    let style = TextStyle(.semibold, 11)
    let width = ceil(labelWidth(title, style) + 14)
    return box(CGSize(width: width, height: 18)) { [weak self] frame, layer in
      guard let self, let ctx = self.ui.context else { return }
      let instance = slot.value.instance
      self.ui.part(instance.part(\.root), frame: frame) { _ in
        let colors = ctx.palette
        let color: SIMD4<Float> = switch tone {
        case .neutral: colors.textSecondary
        case .accent: colors.accent
        case .success: colors.good
        case .warning: colors.warn
        case .danger: colors.danger
        }
        var fill = color
        fill.w = 0.16
        var border = color
        border.w = 0.35
        Surface.pill(ctx, frame, fill: fill, hairline: .init(border, width: 0.6), layer: layer)
        Surface.centredLabel(ctx, title, style, in: frame, color: color, layer: layer)
      }
    }
  }
}
