import CoreGraphics
import ZeroKitCore

/// The selection bar at rest (`.selection-dock`, `.selection-bar*` in styles.css): "N selected",
/// then Actions, the agent and clear, in a pill floating 16 pt above the panel's bottom edge and
/// centred on it. Points.
public struct SelectionBarLayout {
  /// `.selection-bar-count`, `.selection-bar-actions-button`: 500 12px, 0.12 px tracking; the
  /// count with tabular figures.
  public static let count = TextStyle(.medium, 12, tracking: 0.12, tabular: true)
  public static let label = TextStyle(.medium, 12, tracking: 0.12)
  /// `.selection-bar-key`: the ⌘ at 14 pt (the web asks for Inter, which falls back to the
  /// system font).
  public static let keySize: CGFloat = 14
  /// Its baseline below the button's middle.
  public static let keyBaseline: CGFloat = 5

  public static let padding: CGFloat = 8
  public static let countPadding: CGFloat = 10
  public static let height: CGFloat = 46
  public static let bottomInset: CGFloat = 16
  public static let buttonHeight: CGFloat = 30
  public static let actionsWidth: CGFloat = 88
  public static let iconButton: CGFloat = 30
  public static let gap: CGFloat = 8
  public static let keyGap: CGFloat = 4
  /// While the bar is up the panel scrolls far enough for its last row to clear it: the bar's
  /// 46, 16 below it and 24 above (`.panel-frame[data-docked] > .panel`).
  public static let dockedPanelPadding: CGFloat = 86

  public let bar: CGRect
  /// Where the count's text starts.
  public let countX: CGFloat
  public let actions: CGRect
  public let agent: CGRect
  public let clear: CGRect

  public init(count text: String, panel: CGRect, measurer: TextMeasuring) {
    let M = Self.self
    let countWidth = snapWidth(M.count.width(text, measurer)) + 2 * M.countPadding
    let width = 2 * M.padding + countWidth + M.actionsWidth + 2 * (M.gap + M.iconButton)
    bar = CGRect(x: snapX(panel.midX - width / 2), y: panel.maxY - M.bottomInset - M.height, width: width, height: M.height)
    countX = bar.minX + M.padding + M.countPadding
    let top = bar.minY + M.padding
    actions = CGRect(x: bar.minX + M.padding + countWidth, y: top, width: M.actionsWidth, height: M.buttonHeight)
    agent = CGRect(x: actions.maxX + M.gap, y: top, width: M.iconButton, height: M.buttonHeight)
    clear = CGRect(x: agent.maxX + M.gap, y: top, width: M.iconButton, height: M.buttonHeight)
  }

  public static func countText(_ count: Int) -> String { "\(count) selected" }
}
