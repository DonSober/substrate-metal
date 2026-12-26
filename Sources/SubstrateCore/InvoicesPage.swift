import CoreGraphics
import Foundation
import ZeroKitMotion
import ZeroKitComponents
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// The invoices: the model, the list's tables, the heat map over them, the period bar, the menus and the scroll, with the motion
/// of each. `Page` holds the state and the geometry where both change them (`PageShared`), and sends every action through here.
@MainActor
final class InvoicesPage: PanelPage {
  /// What the page around the invoices does for them.
  struct Host {
    /// Sends an action through the page, so the rail and the inspector hear of it too. Returns whether anything changed.
    var send: (Action) -> Bool = { _ in false }
    /// Asks for a frame.
    var requestRender: () -> Void = {}
    /// Puts text on the clipboard.
    var copy: (String) -> Void = { _ in }
  }

  var host = Host()
  private let shared: PageShared
  private var state: PageState { shared.state }
  private var layout: PageLayout { shared.layout }
  private var backingScale: CGFloat { shared.backingScale }
  /// The controls' behaviour, which the page's rail shares.
  private let controls: PageControls
  private let avatars: Avatars
  private let measurer: TextMeasuring
  private let days: Days
  private let appearance: Appearance

  /// Every invoice: the seed's, and what's been done to them since.
  private var invoices: Invoices
  var docs: [Doc] { invoices.docs }
  /// The list's groups for the current period and search.
  private(set) var groups: [DocGroup] = []
  /// Tables whose slot has no group any more, drawn while they fold away: the group each last
  /// showed, held at its top row.
  private var leftGroups: [TableSlot: DocGroup] = [:]
  /// Each table in motion, by slot.
  private var tableMotion: [TableSlot: TableMotion] = [:]
  /// Each table's widest cells, kept against the rows it showed when measured.
  private var contentWidths: [String: [DocColumn: CGFloat]] = [:]
  /// The period bar's labels and widths, and the layout toggle's indicator.
  private var motion: PageMotion
  /// Where the pointer is over the page, if it is.
  private var pointer: CGPoint?
  /// The rows changed under the pointer (a sort, a filter): no row shows the hover until the
  /// pointer moves, as the web drops it then.
  private var rowHoverHeld = false
  /// Each row's checkbox showing and stripe going (hovered, or anything selected), and its
  /// checkbox filling in, by doc id.
  private var rowShown = Fades(RowHover.fade)
  private var rowChecked = Fades(RowHover.fade)
  private var selectionBar = SelectionBarMotion()
  /// The period select: the bar's trigger, opening into the list of units.
  private var periodSelect: PeriodSelectMotion
  /// The filter bar, and the filter, row and ⌘ Actions menus.
  private let menus: Menus
  /// The heat map in the hero.
  private let heatmap: Heatmap
  /// The backing scale every client's avatar has been painted at, ahead of being needed.
  private var avatarsWarmedScale: CGFloat = 0
  /// Settings › Accessibility › Reduce motion.
  var reduceMotion = false {
    didSet { heatmap.reduceMotion = reduceMotion }
  }
  /// Offers files to save (Download PDF).
  var saveFiles: (([InvoicePDF.File]) -> Void)?

  init(docs: [Doc], shared: PageShared, controls: PageControls, avatars: Avatars, measurer: TextMeasuring, days: Days,
       appearance: Appearance) {
    self.shared = shared
    self.controls = controls
    self.avatars = avatars
    self.measurer = measurer
    self.days = days
    self.appearance = appearance
    invoices = Invoices(docs)
    menus = Menus(measurer: measurer, appearance: appearance)
    heatmap = Heatmap(docs: docs, days: days, measurer: measurer)
    let start = shared.state
    motion = PageMotion(
      labels: start.labels,
      widths: PeriodBarWidths.resting(for: start.labels, kind: start.period, measurer: measurer),
      layout: start.layout
    )
    periodSelect = PeriodSelectMotion(selected: start.period.index, count: PeriodKind.allCases.count)
    menus.reduceMotion = { [unowned self] in self.reduceMotion }
    controls.periodAction = { [unowned self] action in
      let changed = host.send(action)
      self.controls.syncPeriod(state.period, open: state.isPeriodMenuOpen)
      if changed { host.requestRender() }
    }
    menus.controls = MenuControls(ui: controls.ui, states: controls.states, owner: MenuControls.Owner(
      state: { [unowned self] in state },
      send: { [unowned self] action in if host.send(action) { host.requestRender() } },
      type: { [unowned self] text in
        setCommandQuery(text)
        host.requestRender()
      },
      reveal: { [unowned self] in menus.reveal() }))
    controls.menus = menus.controls
    controls.search = SearchControl(
      ui: controls.ui, id: "search",
      text: Control(get: { [unowned self] in state.search.text },
                    set: { [unowned self] text, _ in editSearch { $0.setText(text) } }),
      isFocused: { [unowned self] in state.isSearchFocused },
      focusChanged: { [unowned self] focused in
        if host.send(focused ? .focusSearch : .blurSearch) { host.requestRender() }
      })
    regroup()
    refreshTables()
    refreshHeaders()
  }

  // MARK: Groups and tables

  private func regroup() {
    groups = DocGrouping.groups(docs, period: state.period, anchor: state.anchor, search: state.search.text,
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
  private func regroupMoving() -> Set<TableSlot> {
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
    group.limit.map { PageState.TableSize(limit: $0, total: group.docs.count) }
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

  // MARK: Actions

  /// Applies `action` and starts whatever motion it calls for. `stateChanged` runs once the state has the action, before anything
  /// here moves to it. Returns whether anything changed.
  func apply(_ action: Action, stateChanged: () -> Void) -> Bool {
    if case .chooseMenuItem(let id) = action {
      guard let item = menus.items(state, invoices).first(where: { $0.id == id }), item.isEnabled else { return false }
      _ = host.send(.closeMenu)
      switch item.command {
      case .page(let action): _ = host.send(action)
      case .docs(let action, let ids): perform(action, ids)
      }
      return true
    }
    if action == .undo { return changeInvoices { $0.undo() } }
    if action == .redo { return changeInvoices { $0.redo() } }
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
    let changes = shared.state.apply(action, sizes: sizeOf, menuItems: state.menu == nil ? [] : menus.items(state, invoices))
    stateChanged()
    refreshMenus()
    var batchStarted: TableSlot?
    switch action {
    case .showMore(let slot), .showLess(let slot):
      // A press mid-way finishes the batch running first.
      tableMotion[slot]?.batch = nil
      if let from = shownBefore, let size = sizeOf(slot), !reduceMotion {
        let to = state.shownCount(slot, size)
        if to != from {
          let sorted = groups.first { $0.slot == slot }.map { $0.docs.sorted(by: state.sorts[slot]) } ?? []
          tableMotion[slot]?.step(from: from, to: to, of: sorted)
          batchStarted = slot
        }
      }
    case .sort(let slot, _):
      // A sort reorders the rows a batch is moving: the batch jumps to its end.
      tableMotion[slot]?.batch = nil
    default:
      break
    }
    if changes.contains(.period) || changes.contains(.periodMenu) {
      refreshPeriodSelect()
    }
    if changes.contains(.period) {
      let labels = state.labels
      motion.reshape(from: oldLabels, to: labels,
                     resting: PeriodBarWidths.resting(for: labels, kind: state.period, measurer: measurer))
    }
    var moved: Set<TableSlot> = batchStarted.map { [$0] } ?? []
    if changes.contains(.period) || changes.contains(.search) || changes.contains(.filter) {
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
    if reorders || changes.contains(.period) || changes.contains(.search) || changes.contains(.filter) {
      rowHoverHeld = true
    }
    if changes.contains(.selection) {
      selectionBar.update(count: state.selected.count, reduceMotion: reduceMotion)
    }
    if case .sort(let slot, let key) = action {
      tableMotion[slot]?.pressedSort(key, clears: state.sorts[slot] == nil, scale: backingScale, reduceMotion: reduceMotion)
    }
    refreshRowHover()
    refreshRows()
    refreshTables(moving: moved)
    refreshHeaders()
    return !changes.isEmpty
  }

  private func perform(_ action: DocAction, _ ids: [String]) {
    let picked = ids.compactMap { invoices.byID[$0] }
    switch action {
    case .copyNumber: host.copy(picked.map(\.number).joined(separator: "\n"))
    case .download: saveFiles?(picked.map { InvoicePDF.file($0, days: days) })
    default: changeInvoices { $0.perform(action, ids, days: days) }
    }
  }

  /// Changes the invoices and moves the list to them, as a filter does: rows morph to what they now
  /// say, and come or go where a table gains or loses some. Returns whether anything changed.
  @discardableResult
  private func changeInvoices(_ change: (inout Invoices) -> Bool) -> Bool {
    guard change(&invoices) else { return false }
    let listed = { [self] in Set(groups.flatMap { $0.docs.map(\.id) }) }
    let before = listed()
    contentWidths = [:]
    heatmap.show(docs)
    let moved = regroupMoving()
    // One that's gone, or that just left the list (a late invoice paid), isn't selected any more.
    let left = before.subtracting(listed())
    let exists = invoices.byID
    shared.state.keepSelected { exists[$0] != nil && !left.contains($0) }
    selectionBar.update(count: state.selected.count, reduceMotion: reduceMotion)
    refreshMenus()
    holdScroll()
    rowHoverHeld = true
    refreshRowHover()
    refreshRows()
    refreshTables(moving: moved)
    refreshHeaders()
    return true
  }

  /// Text input's edits to the focused search field.
  func editSearch(_ mutate: (inout TextEditorState) -> Void) {
    let before = state.search.text
    shared.state.editSearch(mutate)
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

  func key(_ event: KeyEvent) -> Bool {
    guard let action = InputMap.action(forKey: event, in: state) else { return false }
    _ = host.send(action)
    return true
  }

  // MARK: Menus

  /// Points the menus at the state. The palette always has a row highlighted, for Return.
  private func refreshMenus() {
    placeMenus()
    if state.menu == .commands, state.menuHighlight == nil {
      shared.state.apply(.edgeMenuHighlight, menuItems: menus.items(state, invoices))
    }
    menus.update(state, invoices)
  }

  /// Where what they open from is now.
  private func placeMenus() {
    var places = Menus.Places(area: layout.panel, filter: layout.filter)
    let bar = selectionBarLayout
    if !state.selected.isEmpty { places.bar = bar }
    if let bar { places.bottomInset = layout.panel.maxY - bar.bar.minY + 8 }
    places.topInset = max(0, layout.toolbar.minY - layout.panel.minY) + PageLayout.toolbarControlsInset + PageLayout.controlHeight + 8
    if let row = menuRow { places.rowButton = DocTableScene.menuButton(in: row.frame.row(row.index)) }
    menus.place(places)
  }

  /// The row whose menu is open.
  private var menuRow: (slot: TableSlot, doc: String, index: Int, frame: GroupFrame)? {
    guard case .row(let slot, let doc) = state.menu,
          let (group, frame) = groupFrames().first(where: { $0.0.slot == slot }),
          let index = shownDocs(group).firstIndex(where: { $0.id == doc }) else { return nil }
    return (slot, doc, index, frame)
  }

  /// Whether `point` is on the open menu: a press anywhere else closes it.
  func menuContains(_ point: CGPoint) -> Bool { menus.contains(point, state) }

  /// The palette's field changed.
  private func setCommandQuery(_ text: String) {
    guard text != state.commandQuery.text else { return }
    shared.state.editCommandQuery { $0.setText(text) }
    // Another list: back to its first row.
    shared.state.apply(.highlightMenuItem(nil))
    refreshMenus()
    menus.reveal()
  }

  // MARK: Period select

  /// How far above the panel's top edge the open select may reach, from the window's top.
  private static let periodSelectTopRoom: CGFloat = 4

  private func refreshPeriodSelect() {
    let index = state.period.index
    // Open, the shell grows up around the selected row; where the window can't hold the rows above
    // it, the shell moves down, as a macOS pop-up menu does at the screen's edge.
    let wantedTop = layout.periodBar.minY + PeriodBarMetrics.pillLead - PeriodSelectMetrics.rowStep * CGFloat(index)
    let shift = max(0, Self.periodSelectTopRoom - wantedTop)
    periodSelect.update(open: state.isPeriodMenuOpen, selected: index, highlighted: state.periodHighlight.index,
                        shift: shift, reduceMotion: reduceMotion)
  }

  private var periodSelectScene: PeriodSelectScene {
    PeriodSelectScene(at: layout.periodBar.origin, width: motion.periodBarWidths[.unit], motion: periodSelect,
                      appearance: appearance, controls: controls)
  }

  // MARK: The pointer

  /// The pointer is at `point` now (nil: off the page), whichever page is open. A hover held off the rows is let go.
  func pointerIs(at point: CGPoint?) {
    pointer = point
    rowHoverHeld = false
  }

  func pointerMoved(to point: CGPoint?) -> Bool {
    var changed = refreshRowHover()
    if changed { refreshRows() }
    changed = refreshHeaders() || changed
    placeHeatmap()
    return heatmap.pointerMoved(to: state.menu == nil ? point : nil) || changed
  }

  /// Puts each table's hover on the row under the pointer. Rows count only where they show:
  /// inside the card, below its pinned top, inside the panel. Returns whether anything changed.
  @discardableResult
  private func refreshRowHover() -> Bool {
    var hit: (slot: TableSlot, doc: String, index: Int)?
    // The sticky toolbar's box and the selection bar sit over the rows and take the pointer.
    if let row = menuRow {
      // The row whose menu is open keeps the hover.
      hit = (row.slot, row.doc, row.index)
    } else if let pointer, !rowHoverHeld, state.menu == nil, state.layout == .list, layout.panel.contains(pointer),
       !layout.toolbar.contains(pointer), selectionBarLayout?.bar.contains(pointer) != true {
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
          selectionBarLayout?.bar.contains(pointer) != true else { return nil }
    for (group, frame) in groupFrames() {
      if let column = tableMotion[group.slot]?.column(at: pointer, frame) { return (group.slot, column) }
    }
    return nil
  }

  /// Points each table's header at the pointer and the sort. Returns whether anything changed.
  @discardableResult
  private func refreshHeaders() -> Bool {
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
  private func refreshTables(resized: Bool = false, moving: Set<TableSlot> = []) {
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
  private func refreshRows() {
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

  /// The selection bar at rest, while it's docked.
  private var selectionBarLayout: SelectionBarLayout? {
    guard selectionBar.isDocked else { return nil }
    return SelectionBarLayout(count: SelectionBarLayout.countText(selectionBar.count), panel: layout.panel,
                              measurer: measurer)
  }

  // MARK: Heat map

  /// A sideways swipe over the heat map, or over its timeline, where it moves the map a fifth as far. macOS's momentum is ignored: on
  /// lift the map coasts onto a week by itself. Returns whether to draw.
  func swipe(_ swipe: PanelSwipe) -> Bool {
    let onTimeline = swipe.zone == Heatmap.timelineZoneID
    guard onTimeline || swipe.zone == Heatmap.zoneID, !swipe.isMomentum else { return false }
    placeHeatmap()
    return heatmap.swipe(dx: swipe.dx, onTimeline: onTimeline, began: swipe.began, ended: swipe.ended, cancelled: swipe.cancelled)
  }

  /// A press at `point`. On the moving heat map it brakes the map; on the timeline it grabs the
  /// brush or jumps there, and the press is held until `release`. Returns whether it was used up.
  func press(at point: CGPoint) -> Bool {
    placeHeatmap()
    return heatmap.pressTimeline(at: point) || heatmap.press(at: point)
  }

  /// The held press moved. Returns whether to draw.
  func drag(to point: CGPoint) -> Bool {
    placeHeatmap()
    return heatmap.dragTimeline(to: point)
  }

  /// The held press let go. Returns whether to draw.
  func release(at point: CGPoint) -> Bool {
    heatmap.releaseTimeline()
  }

  /// The pointer the heat map's timeline asks for at `point`: an open hand over the brush
  /// (`.grab`), a closed one while it's held (`.grabbing`), else nil.
  func cursor(at point: CGPoint) -> TimelineCursor? { heatmap.cursor(at: point) }

  private func placeHeatmap() {
    heatmap.place(body: layout.heatmapBody, timeline: layout.heatmapTimeline, panel: layout.panel,
                  toolbar: layout.toolbar, scale: backingScale)
  }

  /// Re-measures text after the fonts change (for example when the system text size changes).
  func remeasure() {
    heatmap.remeasure()
    motion.snapWidths(to: PeriodBarWidths.resting(for: state.labels, kind: state.period, measurer: measurer))
    contentWidths = [:]
  }

  // MARK: Frames

  /// Advances the invoices' motion by `dtMs`. The page calls it whether or not they're open, so they're where they should be
  /// when they are again. Returns `true` while another frame is needed.
  func advance(dtMs: Double) -> Bool {
    // The scroll first, so everything after lays out at this frame's offset.
    var moving = scroller.step(dtMs: dtMs)
    if moving { applyScroll() }
    moving = motion.advance(dtMs: dtMs) || moving
    moving = periodSelect.advance(dtMs: dtMs) || moving
    moving = heatmap.advance(dtMs: dtMs) || moving
    moving = menus.advance(dtMs: dtMs) || moving
    if layout.filterWidth != menus.filterBar.width { shared.layout = pageLayout(layout.viewport, scrollY: layout.scrollY) }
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
    let wasDocked = selectionBar.isDocked
    moving = selectionBar.advance(dtMs: dtMs) || moving
    // The bar gone, the panel gives back the room it made for it, without pulling the view up.
    if wasDocked && !selectionBar.isDocked { holdScroll() }
    return moving
  }

  /// A tuned design value: everything laid out from the old ones lays out again.
  func tokensChanged() {
    remeasure()
    refreshTables(resized: true)
    refreshHeaders()
    if !state.isPeriodMenuOpen { periodSelect.relayout(shift: 0) }
    placeMenus()
    menus.relayout()
    shared.layout = pageLayout(layout.viewport, scrollY: layout.scrollY)
  }

  /// The window is `viewport` now.
  func resize(to viewport: CGSize) {
    shared.layout = pageLayout(viewport, scrollY: layout.scrollY)
    applyScroll()
    refreshTables(resized: true)
    refreshHeaders()
  }

  /// The page's geometry, with the filter bar as wide as it is now.
  private func pageLayout(_ viewport: CGSize, scrollY: CGFloat) -> PageLayout {
    PageLayout(viewport: viewport, scrollY: scrollY, filterWidth: menus.filterBar.width)
  }

  /// Paints every client's avatar ahead of being needed, once for each backing scale. Off the main thread, so no row's first
  /// frame on screen pays for its avatar.
  func warmAvatars(_ ctx: RenderContext) {
    guard avatarsWarmedScale != backingScale else { return }
    avatarsWarmedScale = backingScale
    avatars.prewarm(Set(docs.map(\.clientId)), size: DocTableMetrics.avatar, scale: backingScale,
                    device: ctx.atlas.device)
  }

  func draw(in ctx: RenderContext, area: CGRect) {
    // The panel's content scrolls inside its box (`.panel`: `overflow: hidden auto`).
    ctx.withClip(layout.panel) {
      PeriodBarScene(
        bar: layout.periodBar,
        newInvoice: layout.newInvoice,
        period: state.period,
        labels: state.labels,
        previousLabels: motion.previousLabels,
        widths: motion.periodBarWidths,
        labelProgress: motion.labelProgress,
        rangeAlpha: motion.rangeAlpha,
        appearance: appearance,
        controls: controls
      ).draw(in: ctx)
      if periodSelect.isAtRest { periodSelectScene.drawAtRest(in: ctx) }
      placeHeatmap()
      heatmap.draw(in: ctx)
      if state.layout == .list {
        for (group, frame) in groupFrames() { drawTable(ctx, group, frame) }
        if tables.isEmpty { drawEmpty(ctx) }
      }
      // The stuck toolbar's box takes presses over the rows scrolling under it.
      ctx.registerHit(HitRegion(id: HitID.toolbar, rectPt: layout.toolbar, role: .group))
      ToolbarScene(
        layout: layout,
        selectedLayout: state.layout,
        indicatorPosition: motion.layoutIndicatorPosition,
        filterBar: menus.filterBar,
        filterCovered: menus.filterCovered,
        appearance: appearance,
        controls: controls,
        isFilterOpen: menus.isFilterOpen
      ).draw(in: ctx)
      if let bar = selectionBarLayout, !menus.coversSelectionBar {
        SelectionBarScene(layout: bar, opacity: selectionBar.opacity,
                          offsetY: selectionBar.offsetY, scale: selectionBar.scale,
                          appearance: appearance, controls: controls).draw(in: ctx)
      }
    }
    if !periodSelect.isAtRest {
      // Open, the select floats over the page and may reach above the panel's top edge, but never
      // over the stuck toolbar.
      var clip = CGRect(x: layout.panel.minX, y: 0, width: layout.panel.width, height: layout.panel.maxY)
      if layout.toolbar.minY < layout.periodBar.minY {
        clip = clip.divided(atDistance: layout.toolbar.maxY, from: .minYEdge).remainder
      }
      periodSelectScene.drawFloating(in: ctx, clip: clip)
    }
    placeMenus()
    menus.draw(in: ctx, state, clip: layout.panel) { bar, opacity in
      SelectionBarScene(layout: bar, opacity: opacity, offsetY: 0, scale: 1,
                        appearance: appearance, isOnPalette: true, controls: controls).draw(in: ctx)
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

  /// Elastic edges on the panel (`ScrollPosition.bounces`). On by default; the web sets
  /// `overscroll-behavior: none`.
  var bounces: Bool {
    get { scroller.bounces }
    set { scroller.bounces = newValue }
  }

  /// Extra friction on the system's momentum, per second (`MomentumFriction`): a flick coasts
  /// about a third less far than macOS alone would carry it.
  var momentumFriction = 1.5

  /// Scrolls the panel by `dy` points (positive reads further down): a trackpad delta (finger or
  /// momentum) moves it at once, a wheel notch eases in over the next frames. Returns whether a
  /// frame is needed.
  func scroll(by dy: CGFloat, wheel: Bool, momentum: Bool) -> Bool {
    // The palette's list scrolls under the pointer; over the page, the page does. The other menus
    // belong to what they opened from, so a scroll closes them.
    if state.menu == .commands, let pointer, menuContains(pointer) { return menus.scroll(by: dy) }
    if state.menu != nil, state.menu != .commands, dy != 0 { _ = host.send(.closeMenu) }
    // A scroll closes the open period select, as it would a pop-up menu's.
    if state.isPeriodMenuOpen, dy != 0 { _ = host.send(.closePeriodMenu) }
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
  func endScroll() -> Bool {
    scroller.release()
    return applyScroll() || scroller.isMoving
  }

  /// Scrolls the panel to `y`, on a spring when `animated` (a gesture interrupts it).
  func scroll(to y: CGFloat, animated: Bool) {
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
    shared.layout = pageLayout(layout.viewport, scrollY: shown)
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

extension InvoicesPage {
  /// Where each piece of the invoices is, for the inspector to pick from, and the story that's its home.
  func regions() -> [InspectorRegion] {
    var found: [InspectorRegion] = []
    let panel = layout.panel
    // What's under the toolbar can't be picked through it.
    let list = CGRect(x: panel.minX, y: max(panel.minY, layout.toolbar.maxY), width: panel.width, height: max(0, panel.maxY - max(panel.minY, layout.toolbar.maxY)))
    func add(_ id: String, story: String? = nil, _ frame: CGRect, clip: CGRect? = nil, floor: Int = 0) {
      found.append(InspectorRegion(id: id, story: story ?? id, frame: frame, clip: clip ?? panel, floor: floor))
    }
    add("periodBar", layout.periodBar)
    if periodSelect.isAtRest { add("periodSelect", periodSelectScene.shell) }
    add("heatmap", layout.heatmapBody)
    add("timelineScrubber", layout.heatmapTimeline)
    if state.layout == .list {
      for (group, frame) in groupFrames() {
        add("docTable/\(group.slot)", story: "docTable", frame.tray, clip: list)
        add("sectionHeader/\(group.slot)", story: "sectionHeader", frame.label)
        add("tableHeader/\(group.slot)", story: "tableHeader", frame.headerRow)
        for (i, doc) in shownDocs(group).enumerated() { add("docRow/\(doc.id)", story: "docRow", frame.row(i), clip: frame.card.intersection(list)) }
      }
    }
    add("layoutToggle", layout.viewToggle)
    add("filterChip", layout.filter)
    add("searchField", layout.search)
    if let bar = selectionBarLayout?.bar, !menus.coversSelectionBar { add("selectionBar", bar, floor: 1) }
    if !periodSelect.isAtRest { add("periodSelect", periodSelectScene.shell, clip: CGRect(origin: .zero, size: layout.viewport), floor: 2) }
    if let menu = state.menu, let shell = menus.shell(state) {
      let story = switch menu {
      case .filter: "filterMenu"
      case .row: "rowMenu"
      case .commands: "commands"
      }
      add("menu", story: story, shell, clip: CGRect(origin: .zero, size: layout.viewport), floor: 3)
    }
    return found
  }
}
