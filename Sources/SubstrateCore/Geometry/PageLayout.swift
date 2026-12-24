import CoreGraphics

/// Page geometry in points, derived from the viewport the way the deployed web page's CSS lays it
/// out. At the reference viewport (1440 × 900) every rect equals the box in
/// `reference/web/rest-boxes.json`; `PageLayoutTests` holds that.
public struct PageLayout: Equatable, Sendable {
  public static let referenceViewport = CGSize(width: 1440, height: 900)

  /// Shell: 8 pt margin, a 50 pt rail, 8 pt gap, then the panel.
  static let shellInset: CGFloat = 8
  static let railWidth: CGFloat = 50
  static let columnMaxWidth: CGFloat = 800
  static let columnTop: CGFloat = 24 // below the panel's top edge
  /// The hero: the period bar, the stats row (still to come), the heat map and its timeline.
  static var heroHeight: CGFloat { timelineTop + TimelineGeometry.height + 4 }
  /// `.hm-body` (day labels, month row, tiles) from the hero's top: the period bar, 20, the 90 pt
  /// stats row, 20, and the map's 4 pt padding.
  static var heatmapTop: CGFloat { PeriodBarMetrics.height + 134 }
  /// `.hm-timeline` from the hero's top: 20 pt under the map's 170 pt body.
  static var timelineTop: CGFloat { heatmapTop + HeatmapGeometry.restingHeight + 20 }
  /// `.toolbar` starts 8 pt under the hero and holds its controls 24 pt down.
  static let toolbarTop: CGFloat = 8
  static let toolbarControlsInset: CGFloat = 24
  static var controlHeight: CGFloat { PeriodBarMetrics.height }
  static let controlGap: CGFloat = 8
  static var viewToggleWidth: CGFloat { ToolbarScene.viewToggle(selected: .list, indicatorPosition: 0).size.width }
  /// The filter button with no filters on.
  public static var filterButtonWidth: CGFloat { FilterBarScene.button.size.width }
  /// What the filter chips leave of the search field, at least.
  static let searchMinWidth: CGFloat = 96

  public let viewport: CGSize
  /// How far the panel has scrolled. The period bar, the hero and the list move with it; the
  /// toolbar sticks to the panel's top edge once it gets there.
  public let scrollY: CGFloat
  /// The filter bar: the button, or the chips it turned into.
  public let filterWidth: CGFloat
  private let toggleWidth = PageLayout.viewToggleWidth, buttonWidth = PageLayout.filterButtonWidth
  public let rail: CGRect
  public let panel: CGRect
  /// The centred content column. Its height runs to the panel's bottom; content may scroll past it.
  public let column: CGRect

  public init(viewport: CGSize, scrollY: CGFloat = 0, filterWidth: CGFloat = PageLayout.filterButtonWidth) {
    self.viewport = viewport
    self.filterWidth = filterWidth
    self.scrollY = scrollY
    let inset = Self.shellInset
    rail = CGRect(x: inset, y: inset, width: Self.railWidth, height: viewport.height - 2 * inset)
    let panelX = rail.maxX + inset
    panel = CGRect(x: panelX, y: inset, width: max(0, viewport.width - panelX - inset),
                   height: max(0, viewport.height - 2 * inset))
    // Assumption: below 800 pt the column takes the panel's width; only 1440 is verified.
    let width = min(Self.columnMaxWidth, panel.width)
    column = CGRect(x: (panel.midX - width / 2).rounded(), y: panel.minY + Self.columnTop,
                    width: width, height: max(0, panel.maxY - panel.minY - Self.columnTop))
  }

  // MARK: Rail (`.rail`)

  /// `.rail-item`: 36 × 36, 6 pt apart, the list centred down the rail.
  static let railItemSize: CGFloat = 36
  static let railItemGap: CGFloat = 6

  public func railItem(_ item: NavItem) -> CGRect {
    let count = CGFloat(NavItem.allCases.count)
    let listHeight = count * Self.railItemSize + (count - 1) * Self.railItemGap
    let top = (rail.midY - listHeight / 2).rounded()
    return CGRect(x: rail.midX - Self.railItemSize / 2,
                  y: top + CGFloat(item.rawValue) * (Self.railItemSize + Self.railItemGap),
                  width: Self.railItemSize, height: Self.railItemSize)
  }

  /// `.avatar`: 24 pt, 13 pt above the rail's foot.
  public var avatar: CGRect {
    CGRect(x: rail.midX - 12, y: rail.maxY - 13 - 24, width: 24, height: 24)
  }

  // MARK: Period bar (`.period-bar`)

  public var periodBar: CGRect {
    CGRect(x: column.minX, y: column.minY - scrollY, width: column.width, height: PeriodBarMetrics.height)
  }

  /// Right-aligned, and centred on the bar.
  public var newInvoice: CGRect {
    Self.newInvoice(in: periodBar)
  }

  static func newInvoice(in bar: CGRect) -> CGRect {
    let size = PeriodBarScene.newInvoice.size
    return CGRect(x: bar.maxX - size.width, y: bar.midY - size.height / 2, width: size.width, height: size.height)
  }

  // MARK: Heat map (`.hm`)

  /// `.hm-body`, scrolled: as wide as the column, as tall as the map.
  public var heatmapBody: CGRect {
    CGRect(x: column.minX, y: column.minY + Self.heatmapTop - scrollY, width: column.width,
           height: HeatmapGeometry.restingHeight)
  }

  /// `.hm-timeline`, scrolled: the scrubber under the map.
  public var heatmapTimeline: CGRect {
    CGRect(x: column.minX, y: column.minY + Self.timelineTop - scrollY, width: column.width,
           height: TimelineGeometry.height)
  }

  // MARK: Toolbar (`.toolbar`)

  /// Where the toolbar's controls sit with the panel unscrolled.
  public var restingToolbarControlsY: CGFloat {
    column.minY + Self.heroHeight + Self.toolbarTop + Self.toolbarControlsInset
  }

  /// `.toolbar` is sticky at the panel's top edge (`top: -24px` against the panel's padding).
  public var toolbarControlsY: CGFloat {
    max(restingToolbarControlsY - scrollY, panel.minY + Self.toolbarControlsInset)
  }

  /// The toolbar's box: 24 pt of padding, the controls, and 32 pt below them that fades out.
  public var toolbar: CGRect {
    CGRect(x: column.minX, y: toolbarControlsY - Self.toolbarControlsInset, width: column.width,
           height: Self.toolbarControlsInset + Self.controlHeight + Self.toolbarFade)
  }

  static let toolbarFade: CGFloat = 32

  /// Where pinned section headers stick: the stuck toolbar's bottom edge.
  public var pinLine: CGFloat {
    panel.minY + Self.toolbarControlsInset + Self.controlHeight + Self.toolbarFade
  }

  /// The panel keeps 24 pt of padding under its content.
  static let panelPadding: CGFloat = 24

  public var viewToggle: CGRect {
    CGRect(x: column.minX, y: toolbarControlsY, width: toggleWidth, height: Self.controlHeight)
  }

  public var filter: CGRect {
    let x = viewToggle.maxX + Self.controlGap
    let room = max(buttonWidth, column.maxX - x - Self.controlGap - Self.searchMinWidth)
    return CGRect(x: x, y: toolbarControlsY, width: min(filterWidth, room), height: Self.controlHeight)
  }

  /// `.search-field`: the rest of the row.
  public var search: CGRect {
    let x = filter.maxX + Self.controlGap
    return CGRect(x: x, y: toolbarControlsY, width: max(0, column.maxX - x), height: Self.controlHeight)
  }
}
