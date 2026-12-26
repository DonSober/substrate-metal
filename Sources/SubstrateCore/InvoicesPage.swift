import CoreGraphics
import Foundation
import ZeroKitMotion
import ZeroKitComponents
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// The invoices: the model, the heat map over the list, the period bar, the menus and the scroll, with the motion of each. The
/// list's tables are a `DocList`. `Page` holds the state and the geometry where both change them (`PageShared`), and sends every
/// action through here.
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
  /// The list: its tables, their rows and the motion of both.
  private let list: DocList
  /// The list's groups for the current period and search.
  var groups: [DocGroup] { list.groups }
  /// The period bar's labels and widths, and the layout toggle's indicator.
  private var motion: PageMotion
  /// Where the pointer is over the page, if it is.
  private var pointer: CGPoint?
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
    list = DocList(shared: shared, controls: controls, avatars: avatars, measurer: measurer, days: days)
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
    list.owner = DocList.Owner(
      docs: { [unowned self] in self.docs }, pointer: { [unowned self] in pointer },
      selectionBar: { [unowned self] in selectionBarLayout?.bar }, reduceMotion: { [unowned self] in self.reduceMotion })
    list.regroup()
    list.refreshTables()
    list.refreshHeaders()
  }

  /// The rows `group` shows: sorted by its column sort, cut to its limit and the batches shown
  /// past it.
  func shownDocs(_ group: DocGroup) -> [Doc] { list.shownDocs(group) }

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
    let list = self.list
    let shownBefore: Int? = {
      switch action {
      case .showMore(let slot), .showLess(let slot): list.size(of: slot).map { state.shownCount(slot, $0) }
      default: nil
      }
    }()
    let changes = shared.state.apply(action, sizes: { list.size(of: $0) }, menuItems: state.menu == nil ? [] : menus.items(state, invoices))
    stateChanged()
    refreshMenus()
    let batchStarted = list.rowsChanged(by: action, shownBefore: shownBefore)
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
      moved = list.regroupMoving()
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
      list.holdHover()
    }
    if changes.contains(.selection) {
      selectionBar.update(count: state.selected.count, reduceMotion: reduceMotion)
    }
    if case .sort(let slot, let key) = action { list.pressedSort(slot, key) }
    list.refresh(moving: moved)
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
    list.forgetWidths()
    heatmap.show(docs)
    let moved = list.regroupMoving()
    // One that's gone, or that just left the list (a late invoice paid), isn't selected any more.
    let left = before.subtracting(listed())
    let exists = invoices.byID
    shared.state.keepSelected { exists[$0] != nil && !left.contains($0) }
    selectionBar.update(count: state.selected.count, reduceMotion: reduceMotion)
    refreshMenus()
    holdScroll()
    list.holdHover()
    list.refresh(moving: moved)
    return true
  }

  /// Text input's edits to the focused search field.
  func editSearch(_ mutate: (inout TextEditorState) -> Void) {
    let before = state.search.text
    shared.state.editSearch(mutate)
    if state.search.text != before {
      let moved = list.regroupMoving()
      holdScroll()
      list.holdHover()
      list.refresh(moving: moved)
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
    if let row = list.menuRow { places.rowButton = DocTableScene.menuButton(in: row.frame.row(row.index)) }
    menus.place(places)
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
    list.letHoverGo()
  }

  func pointerMoved(to point: CGPoint?) -> Bool {
    var changed = list.refreshRowHover()
    if changed { list.refreshRows() }
    changed = list.refreshHeaders() || changed
    placeHeatmap()
    return heatmap.pointerMoved(to: state.menu == nil ? point : nil) || changed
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
    list.forgetWidths()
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
    moving = list.advance(dtMs: dtMs) || moving
    let wasDocked = selectionBar.isDocked
    moving = selectionBar.advance(dtMs: dtMs) || moving
    // The bar gone, the panel gives back the room it made for it, without pulling the view up.
    if wasDocked && !selectionBar.isDocked { holdScroll() }
    return moving
  }

  /// A tuned design value: everything laid out from the old ones lays out again.
  func tokensChanged() {
    remeasure()
    list.refreshTables(resized: true)
    list.refreshHeaders()
    if !state.isPeriodMenuOpen { periodSelect.relayout(shift: 0) }
    placeMenus()
    menus.relayout()
    shared.layout = pageLayout(layout.viewport, scrollY: layout.scrollY)
  }

  /// The window is `viewport` now.
  func resize(to viewport: CGSize) {
    shared.layout = pageLayout(viewport, scrollY: layout.scrollY)
    applyScroll()
    list.refreshTables(resized: true)
    list.refreshHeaders()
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
      if state.layout == .list { list.draw(in: ctx) }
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
    let restingBottom = (list.groupFrames().last.map { $0.1.top + $0.1.height } ?? ListLayout.top(layout)) + layout.scrollY
    let padding = selectionBar.isDocked ? SelectionBarLayout.dockedPanelPadding : PageLayout.panelPadding
    return max(0, restingBottom + padding - layout.panel.maxY)
  }

  /// The panel's scroll offset, and the room held under it when the content gets shorter.
  private var scroller = PanelScroll()

  /// Elastic edges on the panel (`ScrollPosition.bounces`). On by default; the web sets
  /// `overscroll-behavior: none`.
  var bounces: Bool {
    get { scroller.bounces }
    set { scroller.bounces = newValue }
  }

  /// Extra friction on the system's momentum, per second (`MomentumFriction`): a flick coasts
  /// about a third less far than macOS alone would carry it.
  var momentumFriction: Double {
    get { scroller.momentumFriction }
    set { scroller.momentumFriction = newValue }
  }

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
      scroller.wheel(dy)
      return true
    }
    // The edges first: a gesture before any frame has laid out would otherwise meet none.
    scroller.bound(contentMax: contentMaxScroll, panelHeight: layout.panel.height)
    scroller.gesture(dy, momentum: momentum)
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
    scroller.scroll(to: y, animated: animated && !reduceMotion)
    _ = applyScroll()
  }

  /// Keeps the offset inside what the content allows and lays the panel out at it. Returns whether the
  /// drawn offset changed.
  @discardableResult
  private func applyScroll() -> Bool {
    let shown = scroller.settle(contentMax: contentMaxScroll, panelHeight: layout.panel.height, scale: backingScale)
    guard shown != layout.scrollY else { return false }
    shared.layout = pageLayout(layout.viewport, scrollY: shown)
    // Rows, headers and the heat map move under a resting pointer.
    if list.refreshRowHover() { list.refreshRows() }
    list.refreshHeaders()
    placeHeatmap()
    heatmap.refreshHover()
    return true
  }

  /// Holds the scroll position against content that just got shorter (call after any change).
  private func holdScroll() {
    scroller.hold()
    applyScroll()
  }

}

extension InvoicesPage {
  /// Where each piece of the invoices is and what it's one of, for the tooling to pick from.
  func regions() -> [PageRegion] {
    var found: [PageRegion] = []
    let panel = layout.panel
    // What's under the toolbar can't be picked through it.
    let list = CGRect(x: panel.minX, y: max(panel.minY, layout.toolbar.maxY), width: panel.width, height: max(0, panel.maxY - max(panel.minY, layout.toolbar.maxY)))
    func add(_ id: String, as component: String? = nil, _ frame: CGRect, clip: CGRect? = nil, floor: Int = 0) {
      found.append(PageRegion(id: id, component: component ?? id, frame: frame, clip: clip ?? panel, floor: floor))
    }
    add("periodBar", layout.periodBar)
    if periodSelect.isAtRest { add("periodSelect", periodSelectScene.shell) }
    add("heatmap", layout.heatmapBody)
    add("timelineScrubber", layout.heatmapTimeline)
    if state.layout == .list {
      for (group, frame) in self.list.groupFrames() {
        add("docTable/\(group.slot)", as: "docTable", frame.tray, clip: list)
        add("sectionHeader/\(group.slot)", as: "sectionHeader", frame.label)
        add("tableHeader/\(group.slot)", as: "tableHeader", frame.headerRow)
        for (i, doc) in shownDocs(group).enumerated() { add("docRow/\(doc.id)", as: "docRow", frame.row(i), clip: frame.card.intersection(list)) }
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
      add("menu", as: story, shell, clip: CGRect(origin: .zero, size: layout.viewport), floor: 3)
    }
    return found
  }
}
