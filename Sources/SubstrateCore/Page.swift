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
  /// Each table's row hover, by group.
  private var rowHovers: [TableSlot: RowHover] = [:]
  /// Where the pointer is over the page, if it is.
  private var pointer: CGPoint?
  /// The rows changed under the pointer (a sort, a filter): no row shows the hover until the
  /// pointer moves, as the web drops it then.
  private var rowHoverHeld = false
  /// Each row's checkbox showing and stripe going (hovered, or anything selected), and its
  /// checkbox filling in, by doc id.
  private var rowShown = Fades(RowHover.fade)
  private var rowChecked = Fades(RowHover.fade)
  /// Each table's selection fills, and the runs they were last given.
  private var selectionFills: [TableSlot: SelectionFills] = [:]
  private var selectionRuns: [TableSlot: [SelectionFills.Run]] = [:]
  private var selectionBar = SelectionBarMotion()
  /// Each table's column header: its tab, label inks, dividers and sort glyphs.
  private var headers: [TableSlot: HeaderMotion] = [:]
  /// Where each table's tab column was last laid out, to follow the columns when they move.
  private var headerSpots: [TableSlot: HeaderTab.Spot] = [:]
  /// A header press just turned a table's sort off: no preview there until the pointer moves on.
  private var sortCleared: [TableSlot: SortKey] = [:]
  /// ...and whether its clearing line turned to dust.
  private var clearedToDust: Set<TableSlot> = []
  /// Device pixels per point, from the last frame drawn.
  private var backingScale: CGFloat = 2
  /// Each table's columns, settling on the fit for the rows it shows.
  private var columnFits: [TableSlot: ColumnFit] = [:]
  /// Each table's rows, by place: the invoice each shows and the morph to it.
  private var rowMorphs: [TableSlot: [RowMorph]] = [:]
  /// Each table's section header, morphing when its slot takes another group.
  private var labelMorphs: [TableSlot: LabelMorph] = [:]
  /// Each table's rows coming or going: a "Show more" / "Show less", or a reflow.
  private var batches: [TableSlot: RowBatch] = [:]
  /// Tables whose slot has no group any more, drawn while they fold away: the group each last
  /// showed, held at its top row.
  private var leftGroups: [TableSlot: DocGroup] = [:]
  /// Tables folding away or opening up.
  private var folds: [TableSlot: SectionFold] = [:]
  /// Settings › Accessibility › Reduce motion.
  public var reduceMotion = false {
    didSet { heatmap.reduceMotion = reduceMotion }
  }
  private let measurer: TextMeasuring
  public let days: Days
  /// Every invoice, built once from the seed.
  public let docs: [Doc]
  private let docsByID: [String: Doc]
  /// The list's groups for the current period and search.
  public private(set) var groups: [DocGroup] = []
  private let avatars = Avatars()
  /// The heat map in the hero.
  private let heatmap: Heatmap
  /// The Liquid Glass lab, shown from the second rail item.
  private let glassLab = GlassLab()
  /// The backing scale every client's avatar has been painted at, ahead of being needed.
  private var avatarsWarmedScale: CGFloat = 0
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
    docsByID = Dictionary(docs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    let today = now
    let state = PageState(today: today)
    self.state = state
    self.layout = PageLayout(viewport: viewport)
    self.measurer = measurer
    heatmap = Heatmap(docs: docs, days: days, measurer: measurer)
    motion = PageMotion(
      labels: state.labels,
      widths: PeriodBarWidths.resting(for: state.labels, kind: state.period, measurer: measurer),
      layout: state.layout
    )
    regroup()
    refreshTables()
    refreshHeaders()
  }

  private func regroup() {
    groups = DocGrouping.groups(docs, period: state.period, anchor: state.anchor, search: state.search.text, days: days)
  }

  /// The tables drawn, top to bottom: the groups', and any folding away below them.
  private var tables: [DocGroup] {
    let live = Set(groups.map(\.slot))
    return (groups + leftGroups.values.filter { !live.contains($0.slot) }).sorted { $0.slot < $1.slot }
  }

  /// Regroups after the period or the search changed, moving the tables to the new groups (see
  /// `TableSlot`): a slot that keeps a group morphs its rows in place and reflows any it gains or
  /// loses; a slot left without one reflows down to its top row and folds away; a slot that gets
  /// one back opens with one row, then the rest reflow in. Returns the tables whose rows started
  /// moving, for their columns to move with them.
  private func regroupMoving() -> Set<TableSlot> {
    let before = tables.map { (group: $0, shown: shownDocs($0)) }
    regroup()
    batches = [:]
    guard !reduceMotion else {
      leftGroups = [:]
      folds = [:]
      return []
    }
    var moved = Set<TableSlot>()
    let live = Set(groups.map(\.slot))
    for (group, shown) in before where !live.contains(group.slot) {
      let slot = group.slot
      // Already on its way out: it carries on.
      if folds[slot]?.phase == .folding { continue }
      leftGroups[slot] = DocGroup(id: group.id, title: group.title, subtitle: group.subtitle, range: group.range,
                                  docs: Array(shown.prefix(1)), limit: nil, slot: slot)
      folds[slot] = .closing()
      if shown.count > 1 {
        batches[slot] = Self.reflow(from: shown.count, to: 1, leaving: Array(shown.dropFirst()))
        moved.insert(slot)
      }
    }
    for group in groups {
      let slot = group.slot
      leftGroups[slot] = nil
      if folds[slot] != nil {
        // Caught on its way out: it opens straight back up.
        folds[slot]!.unfold()
        continue
      }
      guard let was = before.first(where: { $0.group.slot == slot })?.shown else {
        // A slot coming back from folded.
        folds[slot] = .opening()
        continue
      }
      let now = shownDocs(group).count
      if was.count != now {
        batches[slot] = Self.reflow(from: was.count, to: now,
                                    leaving: was.count > now ? Array(was[now...]) : [])
        moved.insert(slot)
      }
    }
    return moved
  }

  /// A reflow's rows: coming in or going out top first, all of them within one batch's time.
  private static func reflow(from: Int, to: Int, leaving: [Doc]) -> RowBatch {
    RowBatch(from: from, to: to, batch: max(abs(to - from), PageState.batch), leaving: leaving, leavesTopFirst: true)
  }

  /// The rows `group` shows: sorted by its column sort, cut to its limit and the batches shown
  /// past it.
  public func shownDocs(_ group: DocGroup) -> [Doc] {
    let sorted = group.docs.sorted(by: state.sorts[group.slot])
    // A table opening shows its top row; the rest reflow in once it's open.
    if folds[group.slot]?.phase == .unfolding { return Array(sorted.prefix(1)) }
    guard let size = size(group) else { return sorted }
    return Array(sorted.prefix(state.shownCount(group.slot, size)))
  }

  /// The rows drawn: the ones shown, and any still going out, as they were.
  private func drawnDocs(_ group: DocGroup) -> [Doc] {
    let shown = shownDocs(group)
    guard let batch = batches[group.slot], batch.drawn > batch.to else { return shown }
    return Array(shown.prefix(batch.to)) + batch.leaving
  }

  private func size(_ group: DocGroup) -> PageState.TableSize? {
    group.limit.map { PageState.TableSize(limit: $0, total: group.docs.count) }
  }

  private func widths(_ group: DocGroup, _ shown: [Doc]) -> [DocColumn: CGFloat] {
    // Order doesn't change a column's widest cell, so a sort measures nothing.
    let key = "\(group.slot):" + shown.map(\.id).sorted().joined(separator: ",")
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
    let groups = self.groups
    let sizeOf: (TableSlot) -> PageState.TableSize? = { [self] slot in
      groups.first { $0.slot == slot }.flatMap(size)
    }
    let shownBefore: Int? = {
      switch action {
      case .showMore(let slot), .showLess(let slot): sizeOf(slot).map { state.shownCount(slot, $0) }
      default: nil
      }
    }()
    let changes = state.apply(action, sizes: sizeOf)
    var batchStarted: TableSlot?
    switch action {
    case .showMore(let slot), .showLess(let slot):
      // A press mid-way finishes the batch running first.
      batches[slot] = nil
      if let from = shownBefore, let size = sizeOf(slot), !reduceMotion {
        let to = state.shownCount(slot, size)
        if to != from {
          let sorted = groups.first { $0.slot == slot }.map { $0.docs.sorted(by: state.sorts[slot]) } ?? []
          let leaving = to < from ? Array(sorted[min(to, sorted.count)..<min(from, sorted.count)]) : []
          batches[slot] = RowBatch(from: from, to: to, batch: PageState.batch, leaving: leaving)
          batchStarted = slot
        }
      }
    case .sort(let slot, _):
      // A sort reorders the rows a batch is moving: the batch jumps to its end.
      batches[slot] = nil
    default:
      break
    }
    if changes.contains(.period) {
      let labels = state.labels
      motion.reshape(from: oldLabels, to: labels,
                     resting: PeriodBarWidths.resting(for: labels, kind: state.period, measurer: measurer))
    }
    var moved: Set<TableSlot> = batchStarted.map { [$0] } ?? []
    if changes.contains(.period) || changes.contains(.search) {
      moved = regroupMoving()
    }
    if changes.contains(.layout) {
      motion.moveLayoutIndicator(to: state.layout)
    }
    holdScroll()
    // Rows changing under a resting pointer drop the hover until it moves. "Show more" / "Show
    // less" leave the rows where they are, so the hover stays (and finds a row that comes in).
    let reorders: Bool = {
      switch action {
      case .showMore, .showLess: false
      default: changes.contains(.table)
      }
    }()
    if reorders || changes.contains(.period) || changes.contains(.search) {
      rowHoverHeld = true
    }
    if changes.contains(.selection) {
      selectionBar.update(count: state.selected.count, reduceMotion: reduceMotion)
    }
    if case .sort(let slot, let key) = action {
      // A press that clears the sort while previewing the line turns the line to dust; under
      // reduced motion it fades with its box.
      let previewed = headers[slot]?.input.previewing(key) ?? false
      let cleared = state.sorts[slot] == nil
      sortCleared[slot] = cleared ? key : nil
      if cleared, previewed, !reduceMotion {
        clearedToDust.insert(slot)
        headers[slot]?.turnToDust(key, scale: backingScale)
      } else {
        clearedToDust.remove(slot)
      }
    }
    refreshRowHover()
    refreshRows()
    refreshTables(moving: moved)
    refreshHeaders()
    return !changes.isEmpty
  }

  /// The pointer moved to `point` (nil: off the page), over the hit region `id`. Returns whether
  /// to draw.
  @discardableResult
  public func pointerMoved(to point: CGPoint?, over id: String?) -> Bool {
    pointer = point
    rowHoverHeld = false
    if isGlassLabActive {
      guard id != hover.hoveredID else { return false }
      hover.hover(id)
      return true
    }
    var changed = refreshRowHover()
    if changed { refreshRows() }
    changed = refreshHeaders() || changed
    placeHeatmap()
    changed = heatmap.pointerMoved(to: point) || changed
    guard id != hover.hoveredID else { return changed }
    hover.hover(id)
    return true
  }

  /// Puts each table's hover on the row under the pointer. Rows count only where they show:
  /// inside the card, below its pinned top, inside the panel. Returns whether anything changed.
  @discardableResult
  private func refreshRowHover() -> Bool {
    var hit: (slot: TableSlot, doc: String, index: Int)?
    // The sticky toolbar's box and the selection bar sit over the rows and take the pointer.
    if let pointer, !rowHoverHeld, state.layout == .list, layout.panel.contains(pointer),
       !layout.toolbar.contains(pointer), selectionBarLayout?.bar.contains(pointer) != true {
      for (group, frame) in groupFrames() where frame.card.contains(pointer) {
        let index = Int(((pointer.y - frame.row(0).minY) / DocTableMetrics.rowHeight).rounded(.down))
        let shown = shownDocs(group)
        if shown.indices.contains(index), frame.row(index).contains(pointer) {
          hit = (group.slot, shown[index].id, index)
        }
        break
      }
    }
    var changed = false
    for id in Set(rowHovers.keys).union(hit.map { [$0.slot] } ?? []) {
      var table = rowHovers[id] ?? RowHover()
      let target = hit?.slot == id ? hit : nil
      if table.row != target?.doc {
        table.hover(target?.doc, index: target?.index ?? 0, reduceMotion: reduceMotion)
        changed = true
      }
      rowHovers[id] = table
    }
    return changed
  }

  /// The table header under the pointer, and its data column there (`columnAt`): each header's
  /// stretch runs divider to divider, Client's back to the row's start and the last one's on to
  /// its end. The row takes the pointer over its 30 pt cells and the 2 pt under them.
  private func headerUnderPointer() -> (slot: TableSlot, column: DocColumn)? {
    guard let pointer, state.layout == .list, layout.panel.contains(pointer), !layout.toolbar.contains(pointer),
          selectionBarLayout?.bar.contains(pointer) != true else { return nil }
    for (group, frame) in groupFrames() {
      let row = frame.headerRow
      guard pointer.y >= row.minY, pointer.y < row.minY + DocTableMetrics.headerRowHeight + DocTableMetrics.cardPadding,
            pointer.x >= row.minX, pointer.x < row.maxX else { continue }
      let spots = headerSpots(group, frame)
      let column = spots.first { pointer.x >= row.minX + $0.spot.x && pointer.x < row.minX + $0.spot.x + $0.spot.width }
      return column.map { (group.slot, $0.column) }
    }
    return nil
  }

  /// Each laid-out column's header box, from the row's start, in order.
  private func headerSpots(_ group: DocGroup, _ frame: GroupFrame) -> [(column: DocColumn, spot: HeaderTab.Spot)] {
    guard let layout = columnFits[group.slot]?.applied else { return [] }
    let row = frame.headerRow
    let columns = layout.tracks(from: frame.tracksX)
    return columns.map { column, minX, width in
      let start = column == .client ? DocTableMetrics.reachStart : 0
      let end = column == columns.last?.column ? DocTableMetrics.reachEnd : 0
      return (column, HeaderTab.Spot(x: minX - start - row.minX, width: width + start + end, rowWidth: row.width))
    }
  }

  /// Points each table's header at the pointer and the sort. Returns whether anything changed.
  @discardableResult
  private func refreshHeaders() -> Bool {
    let hit = headerUnderPointer()
    var changed = false
    for (group, frame) in groupFrames() {
      let spots = headerSpots(group, frame)
      let hovered = hit?.slot == group.slot ? hit?.column : nil
      // A cleared column previews again once the pointer is off it.
      if let cleared = sortCleared[group.slot], hovered?.sortKey != cleared {
        sortCleared[group.slot] = nil
        clearedToDust.remove(group.slot)
      }
      let input = HeaderMotion.Input(hovered: hovered, focused: nil, sort: state.sorts[group.slot],
                                     cleared: sortCleared[group.slot],
                                     clearedToDust: clearedToDust.contains(group.slot))
      var header = headers[group.slot] ?? HeaderMotion()
      let spot: (DocColumn) -> HeaderTab.Spot? = { c in spots.first { $0.column == c }?.spot }
      if header.input != input || headers[group.slot] == nil {
        header.update(input, columns: spots.map(\.column), spot: spot, reduceMotion: reduceMotion)
        changed = true
      }
      // The columns moved under the tab: it follows.
      let now = header.tab.key.flatMap(spot)
      if let now, let was = headerSpots[group.slot], was != now, header.tab.key != nil {
        header.relayout(spot: now, reduceMotion: reduceMotion)
        changed = true
      }
      headerSpots[group.slot] = now
      headers[group.slot] = header
    }
    return changed
  }

  /// Points each table's columns at the fit for its rows, and each row at the invoice now in its
  /// place: a row on screen morphs to it, one off screen (or under reduced motion) switches.
  /// `resized`: the room changed rather than the rows.
  /// `moving`: the tables whose rows just started coming or going; their columns move with them.
  private func refreshTables(resized: Bool = false, moving: Set<TableSlot> = []) {
    var live = Set<TableSlot>()
    for (group, frame) in groupFrames() {
      let shown = shownDocs(group)
      live.insert(group.slot)
      let target = TableTracks(content: widths(group, shown), available: frame.available)
      var fit = columnFits[group.slot] ?? ColumnFit()
      if resized {
        fit.refit(to: target, reduceMotion: reduceMotion)
      } else {
        let duration = moving.contains(group.slot) ? batches[group.slot]?.durationMs : nil
        fit.settle(on: target, reduceMotion: reduceMotion, durationMs: duration)
      }
      columnFits[group.slot] = fit
      var morphs = rowMorphs[group.slot] ?? []
      for (i, doc) in shown.enumerated() {
        guard i < morphs.count else {
          morphs.append(RowMorph(doc))
          continue
        }
        guard morphs[i].docID != doc.id, let old = docsByID[morphs[i].docID] else { continue }
        let onScreen = frame.row(i).intersects(layout.panel)
        morphs[i].show(doc, from: old, animate: onScreen && !reduceMotion, measurer: measurer)
      }
      morphs.removeLast(max(0, morphs.count - shown.count))
      rowMorphs[group.slot] = morphs
      let label = SectionLabel(group, days: days)
      if labelMorphs[group.slot] == nil {
        labelMorphs[group.slot] = LabelMorph(label)
      } else {
        labelMorphs[group.slot]!.show(label, animate: frame.label.intersects(layout.panel) && !reduceMotion,
                                      measurer: measurer)
      }
    }
    for slot in columnFits.keys where !live.contains(slot) { columnFits[slot] = nil }
    for slot in rowMorphs.keys where !live.contains(slot) { rowMorphs[slot] = nil }
    for slot in labelMorphs.keys where !live.contains(slot) { labelMorphs[slot] = nil }
  }

  /// Points every row's fades and each table's selection fills at what the rows now show.
  private func refreshRows() {
    let selected = Set(state.selected)
    var keep = Set<String>()
    for group in groups {
      let ids = shownDocs(group).map(\.id)
      let hovered = rowHovers[group.slot]?.row
      for id in ids {
        rowShown.set(id, on: id == hovered || state.isSelecting, reduceMotion: reduceMotion)
        rowChecked.set(id, on: selected.contains(id), reduceMotion: reduceMotion)
      }
      keep.formUnion(ids)
      let runs = SelectionFills.runs(ids, selected: selected)
      if selectionRuns[group.slot] != runs {
        selectionRuns[group.slot] = runs
        selectionFills[group.slot, default: SelectionFills()].update(runs, reduceMotion: reduceMotion)
      }
    }
    rowShown.setOff(except: keep, reduceMotion: reduceMotion)
    rowChecked.setOff(except: keep, reduceMotion: reduceMotion)
  }

  /// The selection bar at rest, while it's docked.
  private var selectionBarLayout: SelectionBarLayout? {
    guard selectionBar.isDocked else { return nil }
    return SelectionBarLayout(count: SelectionBarLayout.countText(selectionBar.count), panel: layout.panel,
                              measurer: measurer)
  }

  /// Text input's edits to the focused search field.
  public func editSearch(_ mutate: (inout TextEditorState) -> Void) {
    let before = state.search.text
    state.editSearch(mutate)
    if state.search.text != before {
      let moved = regroupMoving()
      holdScroll()
      rowHoverHeld = true
      refreshRowHover()
      refreshRows()
      refreshTables(moving: moved)
      refreshHeaders()
    }
  }

  // MARK: Glass lab

  /// Whether the Liquid Glass lab page is showing (the second rail item).
  public var isGlassLabActive: Bool { state.activeNav == .inbox }

  @discardableResult
  public func glassLabPointerDown(at point: CGPoint) -> Bool {
    glassLab.pointerDown(at: point, in: layout.panel)
  }

  public func glassLabPointerDragged(to point: CGPoint) {
    glassLab.pointerDragged(to: point, in: layout.panel)
  }

  public func glassLabPointerUp() {
    glassLab.pointerUp()
  }

  // MARK: Heat map

  /// The canvas's scroll-zone ids for sideways swipes over the heat map and over its timeline.
  public static let heatmapZoneID = Heatmap.zoneID
  public static let heatmapTimelineZoneID = Heatmap.timelineZoneID

  /// A sideways swipe over the heat map (or, `onTimeline`, its timeline, where it moves the map a
  /// fifth as far) moved `dx` points (positive: toward the future), handed over once per frame;
  /// `ended` once the fingers lift. Returns whether to draw.
  @discardableResult
  public func swipeHeatmap(by dx: CGFloat, onTimeline: Bool = false, began: Bool, ended: Bool,
                           cancelled: Bool) -> Bool {
    placeHeatmap()
    return heatmap.swipe(dx: dx, onTimeline: onTimeline, began: began, ended: ended, cancelled: cancelled)
  }

  /// A press at `point`. On the moving heat map it brakes the map; on the timeline it grabs the
  /// brush or jumps there, and the press is held until `releaseHeatmap`. Returns whether it was
  /// used up.
  public func pressHeatmap(at point: CGPoint) -> Bool {
    placeHeatmap()
    return heatmap.pressTimeline(at: point) || heatmap.press(at: point)
  }

  /// A press on the timeline being held: drags pass to `dragHeatmap`, the release to
  /// `releaseHeatmap`.
  public var isHoldingHeatmapTimeline: Bool { heatmap.isHoldingTimeline }

  /// The held press moved. Returns whether to draw.
  public func dragHeatmap(to point: CGPoint) -> Bool {
    placeHeatmap()
    return heatmap.dragTimeline(to: point)
  }

  /// The held press let go. Returns whether to draw.
  public func releaseHeatmap() -> Bool {
    heatmap.releaseTimeline()
  }

  /// The pointer the heat map's timeline asks for at `point`: an open hand over the brush
  /// (`.grab`), a closed one while it's held (`.grabbing`), else nil.
  public func heatmapCursor(at point: CGPoint?) -> HeatmapCursor? {
    switch heatmap.cursor(at: point) {
    case .grab: .grab
    case .grabbing: .grabbing
    case nil: nil
    }
  }

  public enum HeatmapCursor { case grab, grabbing }

  private func placeHeatmap() {
    heatmap.place(body: layout.heatmapBody, timeline: layout.heatmapTimeline, panel: layout.panel,
                  toolbar: layout.toolbar, scale: backingScale)
  }

  /// Re-measures text after the fonts change (for example when the system text size changes).
  public func remeasure() {
    heatmap.remeasure()
    motion.snapWidths(to: PeriodBarWidths.resting(for: state.labels, kind: state.period, measurer: measurer))
    contentWidths = [:]
  }

  // MARK: Frames

  /// Advances motion by `dtMs`. Returns `true` while another frame is needed. A focused field
  /// does not keep frames coming: the canvas drives the caret's blink on its own timer.
  public func advance(dtMs: Double) -> Bool {
    // The scroll first, so everything after lays out at this frame's offset.
    var moving = scroller.step(dtMs: dtMs)
    if moving { applyScroll() }
    moving = motion.advance(dtMs: dtMs) || moving
    moving = hover.advance(dtMs: dtMs) || moving
    moving = heatmap.advance(dtMs: dtMs) || moving
    for id in Array(rowHovers.keys) {
      moving = rowHovers[id]!.advance(dtMs: dtMs) || moving
    }
    for id in Array(selectionFills.keys) {
      moving = selectionFills[id]!.advance(dtMs: dtMs) || moving
    }
    if !batches.isEmpty || !folds.isEmpty {
      for slot in Array(batches.keys) where !batches[slot]!.advance(dtMs: dtMs) {
        batches[slot] = nil
      }
      var settled: Set<TableSlot> = []
      for slot in Array(folds.keys) {
        _ = folds[slot]!.advance(dtMs: dtMs)
        switch folds[slot]!.phase {
        case .waiting where batches[slot] == nil:
          // Down to its top row: now it folds.
          folds[slot]!.fold()
        case .folding where folds[slot]!.isFolded:
          folds[slot] = nil
          leftGroups[slot] = nil
          settled.insert(slot)
        case .unfolding where folds[slot]!.isOpen:
          folds[slot] = nil
          // Open with one row: the rest reflow in.
          if let group = groups.first(where: { $0.slot == slot }) {
            let count = shownDocs(group).count
            if count > 1 {
              batches[slot] = Self.reflow(from: 1, to: count, leaving: [])
              settled.insert(slot)
            }
          }
        default:
          break
        }
      }
      if !settled.isEmpty {
        refreshTables(moving: settled.filter { batches[$0] != nil })
        refreshRows()
      }
      moving = true
      // The card grows or shrinks under a resting pointer.
      if refreshRowHover() { refreshRows() }
    }
    var columnsMoved = false
    for slot in Array(columnFits.keys) {
      columnsMoved = columnFits[slot]!.advance(dtMs: dtMs) || columnsMoved
    }
    for slot in Array(rowMorphs.keys) {
      for i in rowMorphs[slot]!.indices where rowMorphs[slot]![i].isMoving {
        moving = rowMorphs[slot]![i].advance(dtMs: dtMs) || moving
      }
    }
    for slot in Array(labelMorphs.keys) where labelMorphs[slot]!.isMoving {
      moving = labelMorphs[slot]!.advance(dtMs: dtMs) || moving
    }
    // The header's tab follows its column as the columns settle.
    if columnsMoved {
      moving = true
      refreshHeaders()
    }
    for id in Array(headers.keys) {
      moving = headers[id]!.advance(dtMs: dtMs) || moving
    }
    moving = rowShown.advance(dtMs: dtMs) || moving
    moving = rowChecked.advance(dtMs: dtMs) || moving
    let wasDocked = selectionBar.isDocked
    moving = selectionBar.advance(dtMs: dtMs) || moving
    // The bar gone, the panel gives back the room it made for it, without pulling the view up.
    if wasDocked && !selectionBar.isDocked { holdScroll() }
    return moving
  }

  public func build(_ ctx: RenderContext, viewport: CGSize) {
    backingScale = CGFloat(ctx.scale)
    if avatarsWarmedScale != backingScale {
      // Off the main thread, so no row's first frame on screen pays for its avatar.
      avatarsWarmedScale = backingScale
      avatars.prewarm(Set(docs.map(\.clientId)), size: DocTableMetrics.avatar, scale: backingScale,
                      device: ctx.atlas.device)
    }
    if layout.viewport != viewport {
      layout = PageLayout(viewport: viewport, scrollY: layout.scrollY)
      applyScroll()
      refreshTables(resized: true)
      refreshHeaders()
    }
    ctx.addRect(CGRect(origin: .zero, size: viewport), fill: Theme.canvas, layer: .baseChrome)
    ShellScene(layout: layout, activeNav: state.activeNav, hover: hover).draw(in: ctx)
    if isGlassLabActive {
      searchTextLayout = nil
      ctx.withClip(layout.panel) {
        glassLab.draw(in: ctx, panel: layout.panel)
      }
      return
    }
    // The panel's content scrolls inside its box (`.panel`: `overflow: hidden auto`).
    ctx.withClip(layout.panel) {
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
      placeHeatmap()
      heatmap.draw(in: ctx)
      if state.layout == .list {
        for (group, frame) in groupFrames() {
          guard let fold = folds[group.slot] else {
            drawTable(ctx, group, frame)
            continue
          }
          // Folding: cut off at the height it has left, fading and shrinking from its top.
          guard frame.height > 0.01 else { continue }
          ctx.withClip(frame.section.intersection(layout.panel)) {
            ctx.withOpacity(fold.opacity) {
              ctx.withScale(fold.scale, pivotPt: CGPoint(x: frame.section.midX, y: frame.section.minY)) {
                drawTable(ctx, group, frame)
              }
            }
          }
        }
      }
      // The stuck toolbar's box takes presses over the rows scrolling under it.
      ctx.registerHit(HitRegion(id: HitID.toolbar, rectPt: layout.toolbar, role: .group))
      searchTextLayout = ToolbarScene(
        layout: layout,
        selectedLayout: state.layout,
        indicatorPosition: motion.layoutIndicatorPosition,
        search: state.search,
        isSearchFocused: state.isSearchFocused,
        appearance: appearance
      ).draw(in: ctx)
      if let bar = selectionBarLayout {
        SelectionBarScene(layout: bar, count: selectionBar.count, opacity: selectionBar.opacity,
                          offsetY: selectionBar.offsetY, scale: selectionBar.scale, hover: hover,
                          appearance: appearance).draw(in: ctx)
      }
    }
  }

  // MARK: Scrolling

  /// The furthest the panel can scroll for its content now.
  private var contentMaxScroll: CGFloat {
    let restingBottom = (groupFrames().last.map { $0.1.top + $0.1.height } ?? ListLayout.top(layout)) + layout.scrollY
    let padding = selectionBar.isDocked ? SelectionBarLayout.dockedPanelPadding : PageLayout.panelPadding
    return max(0, restingBottom + padding - layout.panel.maxY)
  }

  /// `scroll-floor.tsx`: when the content gets shorter the view stays where it is rather than
  /// jumping up; scrolling back up gives the room up, and it never comes back.
  private var heldMaxScroll: CGFloat = 0

  /// The panel's scroll offset: trackpad 1:1, wheel eased, programmatic on a spring; drawn at
  /// whole device pixels (`ScrollPosition`).
  private var scroller = ScrollPosition()

  /// Elastic edges on the panel (`ScrollPosition.bounces`). Off: the web sets
  /// `overscroll-behavior: none`. `--bounce` turns it on to try.
  public var bounces: Bool {
    get { scroller.bounces }
    set { scroller.bounces = newValue }
  }

  /// Extra friction on the system's momentum, per second (`MomentumFriction`): a flick coasts
  /// about a third less far than macOS alone would carry it.
  public var momentumFriction = 1.5

  /// Scrolls the panel by `dy` points (positive reads further down): a trackpad delta (finger or
  /// momentum) moves it at once, a wheel notch eases in over the next frames. Returns whether a
  /// frame is needed.
  @discardableResult
  public func scroll(by dy: CGFloat, wheel: Bool = false, momentum: Bool = false) -> Bool {
    if wheel {
      scroller.wheel(Double(dy))
      return true
    }
    // The edges first: a gesture before any frame has laid out would otherwise meet none.
    syncScrollBounds()
    scroller.gesture(Double(dy), phase: momentum ? .momentum : .finger)
    return applyScroll() || scroller.isMoving
  }

  /// The trackpad gesture ended (finger lifted, or its momentum ran out): past an edge, the panel
  /// springs back. Returns whether a frame is needed.
  @discardableResult
  public func endScroll() -> Bool {
    scroller.release()
    return applyScroll() || scroller.isMoving
  }

  /// Scrolls the panel to `y`, on a spring when `animated` (a gesture interrupts it).
  public func scroll(to y: CGFloat, animated: Bool) {
    scroller.scroll(to: Double(y), animated: animated && !reduceMotion)
    _ = applyScroll()
  }

  /// Keeps the offset inside what the content allows and lays the panel out at it, rounded to
  /// device pixels so text (which snaps to pixels) and boxes move together. Returns whether the
  /// drawn offset changed.
  @discardableResult
  private func applyScroll() -> Bool {
    let contentMax = syncScrollBounds()
    // Where it rests, not where an overscroll has it: stretching past the bottom isn't the
    // content getting shorter.
    let value = CGFloat(scroller.resting)
    heldMaxScroll = value > contentMax ? value : 0
    let shown = CGFloat(scroller.presented(scale: Double(backingScale)))
    guard shown != layout.scrollY else { return false }
    layout = PageLayout(viewport: layout.viewport, scrollY: shown)
    // Rows, headers and the heat map move under a resting pointer.
    if refreshRowHover() { refreshRows() }
    refreshHeaders()
    placeHeatmap()
    heatmap.refreshHover()
    return true
  }

  /// Gives the scroller its range and the length its rubber band stretches against. Returns how
  /// far the content alone lets the panel scroll.
  @discardableResult
  private func syncScrollBounds() -> CGFloat {
    let contentMax = contentMaxScroll
    scroller.dimension = Double(layout.panel.height)
    scroller.clamp(to: 0...Double(max(contentMax, heldMaxScroll)))
    return contentMax
  }

  /// Holds the scroll position against content that just got shorter (call after any change).
  private func holdScroll() {
    heldMaxScroll = max(heldMaxScroll, CGFloat(scroller.resting))
    applyScroll()
  }

  // MARK: List

  /// Each group with its frame, stacked under the toolbar, scrolled and pinned.
  private func groupFrames() -> [(DocGroup, GroupFrame)] {
    var y = ListLayout.top(layout)
    return tables.map { group in
      let shown = shownDocs(group).count
      let hasMore = group.limit.map { group.docs.count > $0 } ?? false
      let frame = GroupFrame(top: y, width: layout.column.width, x: layout.column.minX, rows: shown,
                             hasMore: hasMore, pinLine: layout.pinLine, cardRows: batches[group.slot]?.rows,
                             openness: folds[group.slot]?.height ?? 1)
      y += frame.height
      return (group, frame)
    }
  }

  private func rowStates(_ group: DocGroup) -> TableRowStates {
    let shown = rowShown, checked = rowChecked
    return TableRowStates(shown: { shown.progress($0) }, checked: { checked.progress($0) },
                          selected: Set(state.selected), isSelecting: state.isSelecting,
                          fills: selectionFills[group.slot]?.rects ?? [])
  }

  private func drawTable(_ ctx: RenderContext, _ group: DocGroup, _ frame: GroupFrame) {
    guard let columns = columnFits[group.slot]?.applied else { return }
    let shown = shownDocs(group).count
    let buttons = DocTableScene.MoreButtons(less: size(group).map { shown > $0.limit } ?? false,
                                            more: size(group).map { shown < $0.total } ?? false)
    DocTableScene(group: group, docs: drawnDocs(group), frame: frame, layout: columns, sort: state.sorts[group.slot],
                  more: buttons, batch: batches[group.slot], buttonHover: { [hover] in hover.progress($0) },
                  days: days, avatars: avatars,
                  hover: rowHovers[group.slot] ?? RowHover(), rowStates: rowStates(group), header: headers[group.slot] ?? HeaderMotion(),
                  morphs: rowMorphs[group.slot] ?? [], labelMorph: labelMorphs[group.slot], clip: layout.panel).draw(in: ctx)
  }

}
