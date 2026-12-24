import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

public enum BadgeTone: Sendable {
  case neutral, accent, success, warning, danger
}

extension Kit {
  /// A small pill that labels a status or count.
  public func badge(_ id: String, _ title: String, tone: BadgeTone = .neutral, keepsState: Bool = false) -> KitBox {
    let control = keeper.badge(id, title, staysKept: keepsState)
    let style = theme.smallText, width = labelWidth(title, style)
    return box(CGSize(width: width + 14, height: 18)) { [self] frame, layer in
      ui.part(control.part(\.root), frame: frame) { _ in
        guard let ctx = ui.context else { return }
        let colors = ctx.palette
        let color: SIMD4<Float> = switch tone {
        case .neutral: colors.textSecondary
        case .accent: colors.accent
        case .success: colors.good
        case .warning: colors.warn
        case .danger: colors.danger
        }
        var fill = color, border = color
        fill.w = 0.14
        border.w = 0.3
        Surface.pill(ctx, frame, fill: fill, hairline: .init(border, width: 0.6), layer: layer)
        write(ctx, title, style, x: frame.minX + 7, midY: frame.midY, color, layer: layer)
      }
    }
  }
}
