import CoreGraphics
import Foundation
import ZeroKitMotion
import ZeroKitComponents
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// The list: the invoices' tables from top to bottom, which rows each shows, and the motion of each table and row. The
/// invoices' page says when something changed, and this moves the tables to it.
@MainActor
final class DocList {
  /// What the page around the list tells it.
  struct Owner {
    /// Every invoice, as it is now.
    var docs: () -> [Doc] = { [] }
    /// Where the pointer is over the page, if it is.
    var pointer: () -> CGPoint? = { nil }
    /// The docked selection bar, which lies over the rows and takes the pointer.
    var selectionBar: () -> CGRect? = { nil }
    /// Settings › Accessibility › Reduce motion.
    var reduceMotion: () -> Bool = { false }
  }

  var owner = Owner()
  private let shared: PageShared
  private var state: PageState { shared.state }
  private var layout: PageLayout { shared.layout }
  private var backingScale: CGFloat { shared.backingScale }
  private var pointer: CGPoint? { owner.pointer() }
  private var reduceMotion: Bool { owner.reduceMotion() }
  private let controls: PageControls
  private let avatars: Avatars
  private let measurer: TextMeasuring
  private let days: Days

  /// The list's groups for the current period and search.
  private(set) var groups: [DocGroup] = []
  /// Tables whose slot has no group any more, drawn while they fold away: the group each last
  /// showed, held at its top row.
  private var leftGroups: [TableSlot: DocGroup] = [:]
  /// Each table in motion, by slot.
  private var tableMotion: [TableSlot: TableMotion] = [:]
  /// Each table's widest cells, kept against the rows it showed when measured.
  private var contentWidths: [String: [DocColumn: CGFloat]] = [:]
  /// The rows changed under the pointer (a sort, a filter): no row shows the hover until the
  /// pointer moves, as the web drops it then.
  private var rowHoverHeld = false
  /// Each row's checkbox showing and stripe going (hovered, or anything selected), and its
  /// checkbox filling in, by doc id.
  private var rowShown = Fades(RowHover.fade)
  private var rowChecked = Fades(RowHover.fade)

  init(shared: PageShared, controls: PageControls, avatars: Avatars, measurer: TextMeasuring, days: Days) {
    self.shared = shared
    self.controls = controls
    self.avatars = avatars
    self.measurer = measurer
    self.days = days
  }

  // MARK: Groups and rows

  /// Groups the invoices for the period, the search and the filter as they are now.
  func regroup() {
    groups = DocGrouping.groups(owner.docs(), period: state.period, anchor: state.anchor, search: state.search.text,
                                 statuses: state.statuses, days: days)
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
  func regroupMoving() -> Set<TableSlot> {
    let before = tables.map { (group: $0, shown: shownDocs($0)) }
    regroup()
    for slot in tableMotion.keys {
      tableMotion[slot]!.batch = nil
      if reduceMotion { tableMotion[slot]!.fold = nil }
    }
    guard !reduceMotion else {
      leftGroups = [:]
      return []
    }
    var moved = Set<TableSlot>()
    let live = Set(groups.map(\.slot))
    for (group, shown) in before where !live.contains(group.slot) {
      let slot = group.slot
      // Already on its way out: it carries on.
      if tableMotion[slot]?.fold?.phase == .folding { continue }
      leftGroups[slot] = DocGroup(id: group.id, title: group.title, subtitle: group.subtitle, range: group.range,
                                  docs: Array(shown.prefix(1)), limit: nil, slot: slot)
      tableMotion[slot, default: TableMotion()].fold = .closing()
      if shown.count > 1 {
        tableMotion[slot]!.reflow(from: shown, to: 1)
        moved.insert(slot)
      }
    }
    for group in groups {
      let slot = group.slot
      leftGroups[slot] = nil
      if tableMotion[slot]?.fold != nil {
        // Caught on its way out: it opens straight back up.
        tableMotion[slot]!.fold!.unfold()
        continue
      }
      guard let was = before.first(where: { $0.group.slot == slot })?.shown else {
        // A slot coming back from folded.
        tableMotion[slot, default: TableMotion()].fold = .opening()
        continue
      }
      let now = shownCount(group)
      if was.count != now {
        tableMotion[slot]!.reflow(from: was, to: now)
        moved.insert(slot)
      }
    }
    return moved
  }

  /// The rows `group` shows: sorted by its column sort, cut to its limit and the batches shown
  /// past it.
  func shownDocs(_ group: DocGroup) -> [Doc] {
    let sorted = group.docs.sorted(by: state.sorts[group.slot])
    // A table opening shows its top row; the rest reflow in once it's open.
    if tableMotion[group.slot]?.fold?.phase == .unfolding { return Array(sorted.prefix(1)) }
    guard let size = size(group) else { return sorted }
    return Array(sorted.prefix(state.shownCount(group.slot, size)))
  }

  /// How many rows `shownDocs` gives, without sorting them to count them: every frame asks this of every table.
  private func shownCount(_ group: DocGroup) -> Int {
    if tableMotion[group.slot]?.fold?.phase == .unfolding { return min(1, group.docs.count) }
    guard let size = size(group) else { return group.docs.count }
    return min(group.docs.count, max(0, state.shownCount(group.slot, size)))
  }

  private func size(_ group: DocGroup) -> PageState.TableSize? {
    group.limit.map { PageState.TableSize(limit: $0, total: group.docs.count, batch: DocTableMetrics.batch) }
  }

  private func widths(_ group: DocGroup, _ shown: [Doc]) -> [DocColumn: CGFloat] {
    // Order doesn't change a column's widest cell, so a sort measures nothing.
    let key = "\(group.slot):" + shown.map(\.id).sorted().joined(separator: ",")
    if let known = contentWidths[key] { return known }
    let measured = DocTableMetrics.contentWidths(shown, measurer: measurer)
    // Every search that finds another set of invoices adds one. Past a few dozen they start over.
    if contentWidths.count >= 64 { contentWidths = [:] }
    contentWidths[key] = measured
    return measured
  }

  /// The size of the table in `slot`, if it has a limit.
  func size(of slot: TableSlot) -> PageState.TableSize? {
    groups.first { $0.slot == slot }.flatMap(size)
  }

  /// The widths were measured with other fonts or other invoices: they're measured again.
  func forgetWidths() { contentWidths = [:] }

  /// The row whose menu is open.
  var menuRow: (slot: TableSlot, doc: String, index: Int, frame: GroupFrame)? {
    guard case .row(let slot, let doc) = state.menu,
          let (group, frame) = groupFrames().first(where: { $0.0.slot == slot }),
          let index = shownDocs(group).firstIndex(where: { $0.id == doc }) else { return nil }
    return (slot, doc, index, frame)
  }

  // MARK: What changed

  /// "Show more", "Show less" or a sort changed a table, after `shownBefore` rows showed. Returns the table whose rows
  /// started coming or going, if one's did.
  func rowsChanged(by action: Action, shownBefore: Int?) -> TableSlot? {
    switch action {
    case .showMore(let slot), .showLess(let slot):
      // A press mid-way finishes the batch running first.
      tableMotion[slot]?.batch = nil
      if let from = shownBefore, let size = size(of: slot), !reduceMotion {
        let to = state.shownCount(slot, size)
        if to != from {
          let sorted = groups.first { $0.slot == slot }.map { $0.docs.sorted(by: state.sorts[slot]) } ?? []
          tableMotion[slot]?.step(from: from, to: to, of: sorted)
          return slot
        }
      }
    case .sort(let slot, _):
      // A sort reorders the rows a batch is moving: the batch jumps to its end.
      tableMotion[slot]?.batch = nil
    default:
      break
    }
    return nil
  }

  /// A header's sort was pressed.
  func pressedSort(_ slot: TableSlot, _ key: SortKey) {
    tableMotion[slot]?.pressedSort(key, clears: state.sorts[slot] == nil, scale: backingScale, reduceMotion: reduceMotion)
  }

  /// The rows changed under a resting pointer: none shows the hover until it moves.
  func holdHover() { rowHoverHeld = true }

  /// The pointer moved: the rows show the hover again.
  func letHoverGo() { rowHoverHeld = false }

  /// Points the hover, the rows, the tables and their headers at what's shown now, in that order. `moving`: the tables whose
  /// rows just started coming or going.
  func refresh(moving: Set<TableSlot> = []) {
    refreshRowHover()
    refreshRows()
    refreshTables(moving: moving)
    refreshHeaders()
  }

  /// Puts each table's hover on the row under the pointer. Rows count only where they show:
  /// inside the card, below its pinned top, inside the panel. Returns whether anything changed.
  @discardableResult
  func refreshRowHover() -> Bool {
    var hit: (slot: TableSlot, doc: String, index: Int)?
    // The sticky toolbar's box and the selection bar sit over the rows and take the pointer.
    if let row = menuRow {
      // The row whose menu is open keeps the hover.
      hit = (row.slot, row.doc, row.index)
    } else if let pointer, !rowHoverHeld, state.menu == nil, state.layout == .list, layout.panel.contains(pointer),
       !layout.toolbar.contains(pointer), owner.selectionBar()?.contains(pointer) != true {
      for (group, frame) in groupFrames() where frame.card.contains(pointer) {
        let shown = shownDocs(group)
        if let index = TableMotion.row(at: pointer, frame, count: shown.count) {
          hit = (group.slot, shown[index].id, index)
        }
        break
      }
    }
    var changed = false
    for slot in Array(tableMotion.keys) {
      let target = hit?.slot == slot ? hit : nil
      changed = tableMotion[slot]!.hoverRow(target?.doc, index: target?.index ?? 0, reduceMotion: reduceMotion) || changed
    }
    return changed
  }

  /// The table header under the pointer, and its data column there.
  private func headerUnderPointer() -> (slot: TableSlot, column: DocColumn)? {
    guard let pointer, state.menu == nil, state.layout == .list, layout.panel.contains(pointer), !layout.toolbar.contains(pointer),
          owner.selectionBar()?.contains(pointer) != true else { return nil }
    for (group, frame) in groupFrames() {
      if let column = tableMotion[group.slot]?.column(at: pointer, frame) { return (group.slot, column) }
    }
    return nil
  }

  /// Points each table's header at the pointer and the sort. Returns whether anything changed.
  @discardableResult
  func refreshHeaders() -> Bool {
    let hit = headerUnderPointer()
    var changed = false
    for (group, frame) in groupFrames() {
      let hovered = hit?.slot == group.slot ? hit?.column : nil
      changed = tableMotion[group.slot, default: TableMotion()]
        .refreshHeader(frame, hovered: hovered, sort: state.sorts[group.slot], reduceMotion: reduceMotion) || changed
    }
    return changed
  }

  /// Points each table's columns at the fit for its rows, and each row at the invoice now in its
  /// place: a row on screen morphs to it, one off screen (or under reduced motion) switches.
  /// `resized`: the room changed rather than the rows.
  /// `moving`: the tables whose rows just started coming or going; their columns move with them.
  func refreshTables(resized: Bool = false, moving: Set<TableSlot> = []) {
    var live = Set<TableSlot>()
    for (group, frame) in groupFrames() {
      let shown = shownDocs(group)
      live.insert(group.slot)
      tableMotion[group.slot, default: TableMotion()].show(
        shown, label: SectionLabel(group, days: days),
        tracks: TableTracks(content: widths(group, shown), available: frame.available), frame: frame, in: layout.panel,
        resized: resized, withBatch: moving.contains(group.slot), reduceMotion: reduceMotion, measurer: measurer)
    }
    for slot in tableMotion.keys where !live.contains(slot) { tableMotion[slot]!.clear() }
  }

  /// Points every row's fades and each table's selection fills at what the rows now show.
  func refreshRows() {
    let selected = Set(state.selected)
    var keep = Set<String>()
    for group in groups {
      let ids = shownDocs(group).map(\.id)
      let hovered = tableMotion[group.slot]?.hover.row
      for id in ids {
        rowShown.set(id, on: id == hovered || state.isSelecting, reduceMotion: reduceMotion)
        rowChecked.set(id, on: selected.contains(id), reduceMotion: reduceMotion)
      }
      keep.formUnion(ids)
      tableMotion[group.slot, default: TableMotion()].select(ids, selected: selected, reduceMotion: reduceMotion)
    }
    rowShown.setOff(except: keep, reduceMotion: reduceMotion)
    rowChecked.setOff(except: keep, reduceMotion: reduceMotion)
  }

  // MARK: Frames

  /// Advances the tables and their rows by `dtMs`. Returns `true` while another frame is needed.
  func advance(dtMs: Double) -> Bool {
    var moving = false
    let slots = Array(tableMotion.keys)
    for slot in slots { moving = tableMotion[slot]!.advanceFills(dtMs: dtMs) || moving }
    if tableMotion.values.contains(where: { $0.batch != nil || $0.fold != nil }) {
      var settled: Set<TableSlot> = []
      for slot in slots {
        switch tableMotion[slot]!.advanceBatch(dtMs: dtMs) {
        case .folded:
          leftGroups[slot] = nil
          settled.insert(slot)
        case .opened:
          // Open with one row: the rest reflow in.
          guard let group = groups.first(where: { $0.slot == slot }) else { continue }
          let shown = shownDocs(group)
          guard shown.count > 1 else { continue }
          tableMotion[slot]!.reflow(from: Array(shown.prefix(1)), to: shown.count)
          settled.insert(slot)
        case nil:
          break
        }
      }
      if !settled.isEmpty {
        refreshTables(moving: settled.filter { tableMotion[$0]?.batch != nil })
        refreshRows()
      }
      moving = true
      // The card grows or shrinks under a resting pointer.
      if refreshRowHover() { refreshRows() }
    }
    var columnsMoved = false
    for slot in slots {
      columnsMoved = tableMotion[slot]!.advanceColumns(dtMs: dtMs) || columnsMoved
      moving = tableMotion[slot]!.advanceMorphs(dtMs: dtMs) || moving
    }
    // The header's tab follows its column as the columns settle.
    if columnsMoved {
      moving = true
      refreshHeaders()
    }
    for slot in slots { moving = tableMotion[slot]!.advanceHeader(dtMs: dtMs) || moving }
    moving = rowShown.advance(dtMs: dtMs) || moving
    moving = rowChecked.advance(dtMs: dtMs) || moving
    return moving
  }

  /// Draws each table, or a line saying there are none.
  func draw(in ctx: RenderContext) {
    for (group, frame) in groupFrames() { drawTable(ctx, group, frame) }
    if tables.isEmpty { drawEmpty(ctx) }
  }

  /// Each group with its frame, stacked under the toolbar, scrolled and pinned.
  func groupFrames() -> [(DocGroup, GroupFrame)] {
    var y = ListLayout.top(layout)
    return tables.map { group in
      let shown = shownCount(group)
      let hasMore = group.limit.map { group.docs.count > $0 } ?? false
      let frame = GroupFrame(top: y, width: layout.column.width, x: layout.column.minX, rows: shown,
                             hasMore: hasMore, pinLine: layout.pinLine, cardRows: tableMotion[group.slot]?.batch?.rows,
                             openness: tableMotion[group.slot]?.fold?.height ?? 1)
      y += frame.height
      return (group, frame)
    }
  }

  /// `.empty`: a search or filter that nothing matches.
  private func drawEmpty(_ ctx: RenderContext) {
    let text = "No invoices match.", style = AppTokens.Text.label.value
    let y = ListLayout.top(layout) + 40 + 6
    ctx.drawText(text, xPt: Float(snapX(layout.column.midX - style.width(text, measurer) / 2)),
                 yPt: Float(style.top(centringCapsOn: y, scale: backingScale)), role: style.role, sizePt: style.size,
                 color: Theme.color(.data.text.secondary), features: style.features)
  }

  private func drawTable(_ ctx: RenderContext, _ group: DocGroup, _ frame: GroupFrame) {
    guard let motion = tableMotion[group.slot] else { return }
    let shown = shownDocs(group), size = size(group)
    let more = DocTableScene.MoreButtons(less: size.map { shown.count > $0.limit } ?? false,
                                         more: size.map { shown.count < $0.total } ?? false)
    motion.draw(in: ctx, TableMotion.Content(
      group: group, shown: shown, sort: state.sorts[group.slot], more: more, rowShown: rowShown, rowChecked: rowChecked,
      selected: state.selected, days: days, avatars: avatars, menuOpen: menuRow?.doc),
      frame: frame, clip: layout.panel, controls: controls)
  }
}
