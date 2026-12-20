import CoreGraphics
import Foundation
import ZeroKitCore

/// The page: state, motion and drawing, with no platform types. A host (the AppKit controller
/// today, a UIKit one later) feeds it actions and frames and draws what it builds.
@MainActor
public final class Page {
  public private(set) var state: PageState
  public private(set) var layout: PageLayout
  public let appearance: Appearance
  private var motion: PageMotion
  private var hover = HoverFades()
  private let measurer: TextMeasuring
  public let days: Days
  /// Every invoice, built once from the seed.
  public let docs: [Doc]
  /// The list's groups for the current period and search.
  public private(set) var groups: [DocGroup] = []
  private let avatars = Avatars()
  /// Each table's widest cells, kept against the rows it showed when measured.
  private var contentWidths: [String: [DocColumn: CGFloat]] = [:]
  /// The search field's text layout from the last frame, for caret and IME geometry.
  public private(set) var searchTextLayout: TextEditorLayout?

  /// `now` is the moment the page opens: the system clock in the app, the web reference's clock
  /// in snapshots.
  public init(today now: Date, viewport: CGSize, measurer: TextMeasuring, appearance: Appearance = Appearance()) {
    self.appearance = appearance
    let days = Days(now: now)
    self.days = days
    docs = DocSeed.load(days: days)
    let today = now
    let state = PageState(today: today)
    self.state = state
    self.layout = PageLayout(viewport: viewport)
    self.measurer = measurer
    motion = PageMotion(
      labels: state.labels,
      widths: PeriodBarWidths.resting(for: state.labels, kind: state.period, measurer: measurer),
      layout: state.layout
    )
    regroup()
  }

  private func regroup() {
    groups = DocGrouping.groups(docs, period: state.period, anchor: state.anchor, search: state.search.text, days: days)
  }

  /// The rows `group` shows: sorted by its column sort, cut to its limit unless expanded.
  public func shownDocs(_ group: DocGroup) -> [Doc] {
    let sorted = group.docs.sorted(by: state.sorts[group.id])
    guard let limit = group.limit, !state.expanded.contains(group.id) else { return sorted }
    return Array(sorted.prefix(limit))
  }

  private func widths(_ group: DocGroup, _ shown: [Doc]) -> [DocColumn: CGFloat] {
    // Order doesn't change a column's widest cell, so a sort measures nothing.
    let key = group.id.rawValue + ":" + shown.map(\.id).sorted().joined(separator: ",")
    if let known = contentWidths[key] { return known }
    let measured = DocTableMetrics.contentWidths(shown, measurer: measurer)
    contentWidths[key] = measured
    return measured
  }

  // MARK: Actions

  /// Applies `action` and starts whatever motion it calls for. Returns whether anything changed,
  /// so the host knows to draw.
  @discardableResult
  public func apply(_ action: Action) -> Bool {
    let oldLabels = state.labels
    let changes = state.apply(action)
    if changes.contains(.period) {
      let labels = state.labels
      motion.reshape(from: oldLabels, to: labels,
                     resting: PeriodBarWidths.resting(for: labels, kind: state.period, measurer: measurer))
    }
    if changes.contains(.period) || changes.contains(.search) {
      regroup()
    }
    if changes.contains(.layout) {
      motion.moveLayoutIndicator(to: state.layout)
    }
    return !changes.isEmpty
  }

  /// The pointer moved onto the hit region `id` (nil: onto none). Returns whether to draw.
  @discardableResult
  public func hover(_ id: String?) -> Bool {
    guard id != hover.hoveredID else { return false }
    hover.hover(id)
    return true
  }

  /// Text input's edits to the focused search field.
  public func editSearch(_ mutate: (inout TextEditorState) -> Void) {
    let before = state.search.text
    state.editSearch(mutate)
    if state.search.text != before { regroup() }
  }

  /// Re-measures text after the fonts change (for example when the system text size changes).
  public func remeasure() {
    motion.snapWidths(to: PeriodBarWidths.resting(for: state.labels, kind: state.period, measurer: measurer))
    contentWidths = [:]
  }

  // MARK: Frames

  /// Advances motion by `dtMs`. Returns `true` while another frame is needed. A focused field
  /// does not keep frames coming: the canvas drives the caret's blink on its own timer.
  public func advance(dtMs: Double) -> Bool {
    let moving = motion.advance(dtMs: dtMs)
    return hover.advance(dtMs: dtMs) || moving
  }

  public func build(_ ctx: RenderContext, viewport: CGSize) {
    if layout.viewport != viewport { layout = PageLayout(viewport: viewport) }
    ctx.addRect(CGRect(origin: .zero, size: viewport), fill: Theme.canvas, layer: .baseChrome)
    ShellScene(layout: layout, activeNav: state.activeNav, hover: hover).draw(in: ctx)
    PeriodBarScene(
      layout: layout,
      period: state.period,
      labels: state.labels,
      previousLabels: motion.previousLabels,
      widths: motion.periodBarWidths,
      labelProgress: motion.labelProgress,
      rangeAlpha: motion.rangeAlpha,
      appearance: appearance
    ).draw(in: ctx)
    if state.layout == .list { drawList(ctx) }
    searchTextLayout = ToolbarScene(
      layout: layout,
      selectedLayout: state.layout,
      indicatorPosition: motion.layoutIndicatorPosition,
      search: state.search,
      isSearchFocused: state.isSearchFocused,
      appearance: appearance
    ).draw(in: ctx)
  }

  /// The list layout: one table per group, stacked under the toolbar.
  private func drawList(_ ctx: RenderContext) {
    var y = ListLayout.top(layout)
    for group in groups {
      let shown = shownDocs(group)
      let hasMore = group.limit.map { group.docs.count > $0 } ?? false
      let frame = GroupFrame(top: y, width: layout.column.width, x: layout.column.minX, rows: shown.count,
                             hasMore: hasMore)
      y += frame.height
      guard let tracks = TableTracks(content: widths(group, shown), available: frame.available) else { continue }
      DocTableScene(group: group, docs: shown, frame: frame, tracks: tracks, sort: state.sorts[group.id],
                    isExpanded: state.expanded.contains(group.id), days: days, avatars: avatars,
                    clip: layout.panel).draw(in: ctx)
    }
  }
}
