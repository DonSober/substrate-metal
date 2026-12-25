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
    row(theme.badges[tone] ?? .none, keeper.badge(id, title, staysKept: keepsState).part(\.root)) { label(title) }
  }
}
