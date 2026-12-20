import CoreGraphics

/// Where one group's parts sit (`.group`, `.doc-table`), scrolled and pinned.
///
/// While the list scrolls, a group's label and column header stick at the pin line (under the
/// stuck toolbar) and its rows slide up beneath them, cut off along the card's top edge. Once only
/// the last row is left the group lets go and scrolls on (styles.css, "Pinned sections").
public struct GroupFrame: Equatable, Sendable {
  typealias M = DocTableMetrics

  /// The group's top as laid out, before pinning.
  public let top: CGFloat
  public let rowCount: Int
  /// How far the pinned parts have been held down: 0 until the group reaches the pin line, at most
  /// every row but the last.
  public let pinOffset: CGFloat
  /// To the next group: the table and the 32 pt under it (as much as shows while it folds).
  public let height: CGFloat
  /// The section's height open.
  public let fullHeight: CGFloat

  /// The section's box as it shows, for clipping a folding section.
  public var section: CGRect { CGRect(x: x, y: top, width: width, height: height) }

  private let x: CGFloat
  private let width: CGFloat
  private let restingCard: CGRect
  private let restingTrayTop: CGFloat
  private let trayBottom: CGFloat

  /// "Show more" / "Show less", when the group has more rows than its limit. It scrolls with the rows.
  public let more: CGRect?

  /// `cardRows`: the rows' worth of height the card holds, while a batch of rows comes or goes
  /// (`--rows`); `rows` otherwise.
  /// `openness`: the share of its height the section takes while it folds away or opens up.
  public init(top: CGFloat, width: CGFloat, x: CGFloat, rows: Int, hasMore: Bool, pinLine: CGFloat = -.infinity,
              cardRows: CGFloat? = nil, openness: CGFloat = 1) {
    let cardRows = cardRows ?? CGFloat(rows)
    self.top = top
    self.x = x
    self.width = width
    rowCount = rows
    let inner = width - 2 * M.trayInset
    restingTrayTop = top + M.labelHeight + M.labelGap
    restingCard = CGRect(x: x + M.trayInset, y: top + M.pinHeight, width: inner,
                         height: cardRows * M.rowHeight + 2 * M.cardPadding)
    more = hasMore ? CGRect(x: restingCard.minX, y: restingCard.maxY + M.moreGap, width: inner, height: M.moreHeight) : nil
    trayBottom = (more?.maxY ?? restingCard.maxY) + M.trayInset
    fullHeight = trayBottom - top + M.groupBottom
    height = fullHeight * openness
    let travel = max(0, cardRows - 1) * M.rowHeight
    pinOffset = min(max(pinLine - top, 0), travel)
  }

  /// `.section-header`: the title on the left, the date range on the right.
  public var label: CGRect { CGRect(x: x, y: top + pinOffset, width: width, height: M.labelHeight) }

  /// `.doc-table-header-row`'s 30 pt cells.
  public var headerRow: CGRect {
    CGRect(x: x + M.trayInset, y: restingTrayTop + pinOffset + M.trayInset, width: width - 2 * M.trayInset,
           height: M.headerRowHeight)
  }

  /// The faint tray around the header row and the card: its top pinned, its foot scrolling.
  public var tray: CGRect {
    CGRect(x: x, y: restingTrayTop + pinOffset, width: width, height: trayBottom - restingTrayTop - pinOffset)
  }

  /// The white card as it shows: its top edge pinned under the header, its foot scrolling.
  public var card: CGRect {
    CGRect(x: restingCard.minX, y: restingCard.minY + pinOffset, width: restingCard.width,
           height: restingCard.height - pinOffset)
  }

  /// The room the columns share: the header row less the card's padding.
  public var available: CGFloat { headerRow.width - 2 * M.cardPadding }

  /// Where the first data column starts, after the padding and the checkbox track.
  public var tracksX: CGFloat { headerRow.minX + M.cardPadding + TableTracks.lead }

  /// Row `i`'s rect as laid out; rows scroll freely and are clipped to `card`.
  public func row(_ i: Int) -> CGRect {
    CGRect(x: restingCard.minX + M.cardPadding, y: restingCard.minY + M.cardPadding + CGFloat(i) * M.rowHeight,
           width: restingCard.width - 2 * M.cardPadding, height: M.rowHeight)
  }
}

/// The list's groups stacked under the toolbar.
public enum ListLayout {
  /// The list starts 32 pt under the toolbar's controls.
  public static let gapBelowToolbar: CGFloat = 32

  /// The first group's top, scrolled.
  public static func top(_ layout: PageLayout) -> CGFloat {
    layout.restingToolbarControlsY + PageLayout.controlHeight + gapBelowToolbar - layout.scrollY
  }
}
