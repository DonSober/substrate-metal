import CoreGraphics

/// Where one group's parts sit, unscrolled (`.group`, `.doc-table`).
public struct GroupFrame: Equatable, Sendable {
  public let top: CGFloat
  /// `.section-header`: the title on the left, the date range on the right.
  public let label: CGRect
  /// The faint tray around the header row and the card.
  public let tray: CGRect
  /// `.doc-table-header-row`'s 30 pt cells.
  public let headerRow: CGRect
  /// The white card the rows sit in.
  public let card: CGRect
  /// "Show more" / "Show less", when the group has more rows than its limit.
  public let more: CGRect?
  public let rowCount: Int
  /// To the next group: the table and the 32 pt under it.
  public let height: CGFloat

  public init(top: CGFloat, width: CGFloat, x: CGFloat, rows: Int, hasMore: Bool) {
    typealias M = DocTableMetrics
    self.top = top
    rowCount = rows
    label = CGRect(x: x, y: top, width: width, height: M.labelHeight)
    let trayTop = top + M.labelHeight + M.labelGap
    let inner = width - 2 * M.trayInset
    headerRow = CGRect(x: x + M.trayInset, y: trayTop + M.trayInset, width: inner, height: M.headerRowHeight)
    card = CGRect(x: x + M.trayInset, y: top + M.pinHeight, width: inner,
                  height: CGFloat(rows) * M.rowHeight + 2 * M.cardPadding)
    more = hasMore ? CGRect(x: card.minX, y: card.maxY + M.moreGap, width: inner, height: M.moreHeight) : nil
    let trayBottom = (more?.maxY ?? card.maxY) + M.trayInset
    tray = CGRect(x: x, y: trayTop, width: width, height: trayBottom - trayTop)
    height = trayBottom - top + M.groupBottom
  }

  /// The room the columns share: the header row less the card's padding.
  public var available: CGFloat { headerRow.width - 2 * DocTableMetrics.cardPadding }

  /// Where the first data column starts, after the padding and the checkbox track.
  public var tracksX: CGFloat { headerRow.minX + DocTableMetrics.cardPadding + TableTracks.lead }

  /// Row `i`'s rect inside the card.
  public func row(_ i: Int) -> CGRect {
    let pad = DocTableMetrics.cardPadding
    return CGRect(x: card.minX + pad, y: card.minY + pad + CGFloat(i) * DocTableMetrics.rowHeight,
                  width: card.width - 2 * pad, height: DocTableMetrics.rowHeight)
  }
}

/// The list's groups stacked under the toolbar.
public enum ListLayout {
  /// The list starts 32 pt under the toolbar's controls.
  public static let gapBelowToolbar: CGFloat = 32

  public static func top(_ layout: PageLayout) -> CGFloat {
    layout.toolbarControlsY + PageLayout.controlHeight + gapBelowToolbar
  }
}
