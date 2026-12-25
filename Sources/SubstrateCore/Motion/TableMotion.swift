import CoreGraphics
import ZeroKitMotion
import ZeroKitComponents
import ZeroKitCore

/// One table in motion: its row hover and selection fills, its column header, the columns settling
/// on their fit, each row morphing to the invoice now in its place, its section header's letters,
/// rows coming or going, and the whole section folding away or opening. The page keeps one per
/// `TableSlot`; the component browser's table stories keep their own.
struct TableMotion {
  private(set) var hover = RowHover()
  private var fills = SelectionFills()
  /// The runs the fills were last given.
  private var runs: [SelectionFills.Run]?
  /// The column header: its tab, label inks, dividers and sort glyphs.
  private(set) var header: HeaderMotion?
  /// Where the tab's column was last laid out, to follow the columns when they move.
  private var headerSpot: HeaderTab.Spot?
  /// A header press just turned the sort off: no preview there until the pointer moves on.
  private var sortCleared: SortKey?
  /// ...and whether its clearing line turned to dust.
  private var clearedToDust = false
  /// The columns, settling on the fit for the rows shown.
  private var columns = ColumnFit()
  /// Each row, by place: the invoice it shows and the morph to it.
  private(set) var rows: [RowMorph] = []
  /// The section header, morphing when the slot takes another group.
  private(set) var label: LabelMorph?
  /// Rows coming or going: a "Show more" / "Show less", or a reflow.
  var batch: RowBatch?
  /// The table folding away or opening up.
  var fold: SectionFold?

  // MARK: Rows coming and going

  /// A "Show more" or "Show less" from `from` rows of `sorted` to `to`.
  mutating func step(from: Int, to: Int, of sorted: [Doc]) {
    let leaving = to < from ? Array(sorted[min(to, sorted.count)..<min(from, sorted.count)]) : []
    batch = RowBatch(from: from, to: to, batch: PageState.batch, leaving: leaving)
  }

  /// The table's rows change from `was` to `count` rows: coming in or going out top first, all of
  /// them within one batch's time.
  mutating func reflow(from was: [Doc], to count: Int) {
    batch = RowBatch(from: was.count, to: count, batch: max(abs(count - was.count), PageState.batch),
                     leaving: was.count > count ? Array(was[count...]) : [], leavesTopFirst: true)
  }

  /// The rows to draw of those `shown`: with any still going out, as they were.
  func drawn(_ shown: [Doc]) -> [Doc] {
    guard let batch, batch.drawn > batch.to else { return shown }
    return Array(shown.prefix(batch.to)) + batch.leaving
  }

  // MARK: Pointing it at the state

  /// Points the columns at the fit for the rows, each row at the invoice now in its place (one
  /// inside `view` morphs to it; one outside, or under reduced motion, switches), and the section
  /// header at `label`. `resized`: the room changed rather than the rows. `withBatch`: the columns
  /// move over the batch's time.
  mutating func show(_ shown: [Doc], label new: SectionLabel, tracks: TableTracks?, frame: GroupFrame, in view: CGRect,
                     resized: Bool, withBatch: Bool, reduceMotion: Bool, measurer: TextMeasuring) {
    if resized {
      columns.refit(to: tracks, reduceMotion: reduceMotion)
    } else {
      columns.settle(on: tracks, reduceMotion: reduceMotion, durationMs: withBatch ? batch?.durationMs : nil)
    }
    for (i, now) in shown.enumerated() {
      guard i < rows.count else {
        rows.append(RowMorph(now))
        continue
      }
      guard rows[i].doc != now else { continue }
      rows[i].show(now, animate: frame.row(i).intersects(view) && !reduceMotion, measurer: measurer)
    }
    rows.removeLast(max(0, rows.count - shown.count))
    if label == nil {
      label = LabelMorph(new)
    } else {
      label!.show(new, animate: frame.label.intersects(view) && !reduceMotion, measurer: measurer)
    }
  }

  /// The table is gone: its columns, rows and label start afresh if the slot is used again.
  mutating func clear() {
    columns = ColumnFit()
    rows = []
    label = nil
  }

  /// Puts the hover on the row `id` at `index` (nil: off the table). Returns whether it moved.
  mutating func hoverRow(_ id: String?, index: Int, reduceMotion: Bool) -> Bool {
    guard hover.row != id else { return false }
    hover.hover(id, index: index, reduceMotion: reduceMotion)
    return true
  }

  /// Points the selection fills at the rows `ids` that are `selected`.
  mutating func select(_ ids: [String], selected: Set<String>, reduceMotion: Bool) {
    let now = SelectionFills.runs(ids, selected: selected)
    guard runs != now else { return }
    runs = now
    fills.update(now, reduceMotion: reduceMotion)
  }

  /// A press on `key`'s header, which now `clears` the sort or not. One that clears it while
  /// previewing the line turns the line to dust; under reduced motion it fades with its box.
  mutating func pressedSort(_ key: SortKey, clears: Bool, scale: CGFloat, reduceMotion: Bool) {
    let previewed = header?.input.previewing(key) ?? false
    sortCleared = clears ? key : nil
    clearedToDust = clears && previewed && !reduceMotion
    if clearedToDust { header?.turnToDust(key, scale: scale) }
  }

  /// Blows `key`'s clearing line away, whatever the sort (for the component browser).
  mutating func playDust(_ key: SortKey, scale: CGFloat) { header?.turnToDust(key, scale: scale) }

  /// Points the column header at the column hovered and the sort. Returns whether anything changed.
  mutating func refreshHeader(_ frame: GroupFrame, hovered: DocColumn?, sort: DocSort?, reduceMotion: Bool) -> Bool {
    let spots = headerSpots(frame)
    // A cleared column previews again once the pointer is off it.
    if let cleared = sortCleared, hovered?.sortKey != cleared {
      sortCleared = nil
      clearedToDust = false
    }
    let input = HeaderMotion.Input(hovered: hovered, focused: nil, sort: sort, cleared: sortCleared,
                                   clearedToDust: clearedToDust)
    var changed = false
    var header = self.header ?? HeaderMotion()
    let spot: (DocColumn) -> HeaderTab.Spot? = { c in spots.first { $0.column == c }?.spot }
    if header.input != input || self.header == nil {
      header.update(input, columns: spots.map(\.column), spot: spot, reduceMotion: reduceMotion)
      changed = true
    }
    // The columns moved under the tab: it follows.
    let now = header.tab.key.flatMap(spot)
    if let now, let was = headerSpot, was != now, header.tab.key != nil {
      header.relayout(spot: now, reduceMotion: reduceMotion)
      changed = true
    }
    headerSpot = now
    self.header = header
    return changed
  }

  // MARK: Hit testing

  /// Each laid-out column's header box, from the row's start, in order.
  func headerSpots(_ frame: GroupFrame) -> [(column: DocColumn, spot: HeaderTab.Spot)] {
    guard let layout = columns.applied else { return [] }
    let row = frame.headerRow
    let tracks = layout.tracks(from: frame.tracksX)
    return tracks.map { column, minX, width in
      let start = column == .client ? DocTableMetrics.reachStart : 0
      let end = column == tracks.last?.column ? DocTableMetrics.reachEnd : 0
      return (column, HeaderTab.Spot(x: minX - start - row.minX, width: width + start + end, rowWidth: row.width))
    }
  }

  /// The data column whose header is at `point` (`columnAt`): each header's stretch runs divider
  /// to divider, Client's back to the row's start and the last one's on to its end. The row takes
  /// the pointer over its cells and the card's padding under them.
  func column(at point: CGPoint, _ frame: GroupFrame) -> DocColumn? {
    let row = frame.headerRow
    guard point.y >= row.minY, point.y < row.minY + DocTableMetrics.headerRowHeight + DocTableMetrics.cardPadding,
          point.x >= row.minX, point.x < row.maxX else { return nil }
    return headerSpots(frame).first {
      point.x >= row.minX + $0.spot.x && point.x < row.minX + $0.spot.x + $0.spot.width
    }?.column
  }

  /// The row at `point`, where rows show: inside the card, below its pinned top.
  static func row(at point: CGPoint, _ frame: GroupFrame, count: Int) -> Int? {
    guard frame.card.contains(point) else { return nil }
    let index = Int(((point.y - frame.row(0).minY) / DocTableMetrics.rowHeight).rounded(.down))
    return (0..<count).contains(index) && frame.row(index).contains(point) ? index : nil
  }

  // MARK: Frames. Each returns whether anything still moves.

  mutating func advanceFills(dtMs: Double) -> Bool {
    let moving = hover.advance(dtMs: dtMs)
    return fills.advance(dtMs: dtMs) || moving
  }

  enum Settled { case folded, opened }

  /// Advances the rows coming or going and the fold: a table on its way out folds once it's down
  /// to its top row. Returns the fold ending, if it did.
  mutating func advanceBatch(dtMs: Double) -> Settled? {
    if batch != nil, !batch!.advance(dtMs: dtMs) { batch = nil }
    guard fold != nil else { return nil }
    _ = fold!.advance(dtMs: dtMs)
    switch fold!.phase {
    case .waiting where batch == nil:
      fold!.fold()
    case .folding where fold!.isFolded:
      fold = nil
      return .folded
    case .unfolding where fold!.isOpen:
      fold = nil
      return .opened
    default:
      break
    }
    return nil
  }

  mutating func advanceColumns(dtMs: Double) -> Bool { columns.advance(dtMs: dtMs) }

  mutating func advanceMorphs(dtMs: Double) -> Bool {
    var moving = false
    for i in rows.indices where rows[i].isMoving { moving = rows[i].advance(dtMs: dtMs) || moving }
    if label?.isMoving == true { moving = label!.advance(dtMs: dtMs) || moving }
    return moving
  }

  mutating func advanceHeader(dtMs: Double) -> Bool { header?.advance(dtMs: dtMs) ?? false }

  // MARK: Drawing

  /// What the table shows besides its motion.
  @MainActor
  struct Content {
    let group: DocGroup
    /// The rows shown, in display order.
    let shown: [Doc]
    let sort: DocSort?
    let more: DocTableScene.MoreButtons
    var rowShown: Fades
    var rowChecked: Fades
    let selected: [String]
    let days: Days
    let avatars: Avatars
    var menuOpen: String?
  }

  /// Draws the table in `frame`, inside `clip`. Folding, it's cut off at the height it has left,
  /// fading and shrinking from its top.
  @MainActor
  func draw(in ctx: RenderContext, _ content: Content, frame: GroupFrame, clip: CGRect,
            part: DocTableScene.Part = .table, controls: PageControls? = nil) {
    guard let layout = columns.applied else { return }
    let shown = content.rowShown, checked = content.rowChecked
    let states = TableRowStates(shown: { shown.progress($0) }, checked: { checked.progress($0) },
                                selected: Set(content.selected), isSelecting: !content.selected.isEmpty, fills: fills.rects,
                                menuOpen: content.menuOpen)
    var scene = DocTableScene(group: content.group, docs: drawn(content.shown), frame: frame, layout: layout,
                              sort: content.sort, more: content.more, batch: batch,
                              days: content.days, avatars: content.avatars, hover: hover, rowStates: states,
                              header: header ?? HeaderMotion(), morphs: rows, labelMorph: label, clip: clip)
    scene.controls = controls
    scene.heldRows = controls?.states.held[AppTokens.States.row.id]
    guard let fold else {
      scene.draw(in: ctx, part)
      return
    }
    guard frame.height > 0.01 else { return }
    ctx.withClip(frame.section.intersection(clip)) {
      ctx.withOpacity(fold.opacity) {
        ctx.withScale(fold.scale, pivotPt: CGPoint(x: frame.section.midX, y: frame.section.minY)) {
          scene.draw(in: ctx, part)
        }
      }
    }
  }
}
