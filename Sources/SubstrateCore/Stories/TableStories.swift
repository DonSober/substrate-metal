import CoreGraphics
import SubstrateMotion
import ZeroKitCore

/// A table of invoices for a story: the app's own state, motion and drawing for one `TableSlot`,
/// pressed, sorted, extended and folded as on the page.
@MainActor
final class StoryTable {
  private static let slot: TableSlot = 0
  private let env: StoryEnvironment
  /// The sort, the rows shown past the limit and the selection.
  private var state: PageState
  private var motion = TableMotion()
  private var rowShown = Fades(RowHover.fade)
  private var rowChecked = Fades(RowHover.fade)
  private var buttonHover = HoverFades()
  private var widths: (ids: Set<String>, content: [DocColumn: CGFloat])?

  /// The invoices, in the group's own order.
  private(set) var docs: [Doc] = []
  private(set) var label: SectionLabel
  /// How many rows show before "Show more" (nil: all).
  private(set) var limit: Int?
  /// Folded away; its rows stay until it has gone.
  private(set) var isOpen = true
  private var isGone = false

  let part: DocTableScene.Part
  private(set) var width: CGFloat = 640
  private var stage: CGRect = .zero
  /// The page's scrolling, for the story that shows it: without it, the table just stops at its ends.
  private var elastic: ScrollPosition?
  private var quietMs: Double?
  private var scrollY: CGFloat = 0
  private var pointer: CGPoint?
  /// The rows changed under the pointer: no row shows the hover until it moves.
  private var isHoverHeld = false

  private lazy var controls = env.pageControls(story) { [unowned self] id in
    if let action = InputMap.action(forHit: id) { apply(action) }
  }
  private let story: String

  init(_ env: StoryEnvironment, story: String, part: DocTableScene.Part = .table, docs: [Doc], label: SectionLabel,
       limit: Int? = nil) {
    self.env = env
    self.story = story
    self.part = part
    self.docs = docs
    self.label = label
    self.limit = limit
    state = PageState(today: env.days.today)
  }

  // MARK: What it shows

  var sort: DocSort? { state.sorts[Self.slot] }
  var selectedCount: Int { state.selected.count }
  private var size: PageState.TableSize? { limit.map { PageState.TableSize(limit: $0, total: docs.count) } }

  /// Down to its top row while it folds away, and until it has opened again.
  private var shown: [Doc] {
    let sorted = docs.sorted(by: sort)
    if !isOpen || motion.fold?.phase == .unfolding { return Array(sorted.prefix(1)) }
    return size.map { Array(sorted.prefix(state.shownCount(Self.slot, $0))) } ?? sorted
  }

  var shownCount: Int { shown.count }

  /// The middle of a column's header, counted from the left, and of a row.
  func headerPoint(_ column: Int) -> CGPoint? {
    let frame = frame, spots = motion.headerSpots(frame), row = frame.headerRow
    guard !spots.isEmpty else { return nil }
    let spot = spots[min(column, spots.count - 1)].spot
    return CGPoint(x: row.minX + spot.x + spot.width / 2, y: row.minY + DocTableMetrics.headerRowHeight / 2)
  }

  func rowPoint(_ i: Int) -> CGPoint {
    let row = frame.row(min(i, max(0, shown.count - 1)))
    return CGPoint(x: row.midX, y: row.midY)
  }

  /// The middle of the button under the rows, if one shows.
  var morePoint: CGPoint? {
    frame.more.flatMap { bar in more.boxes(in: bar, slot: Self.slot).first }.map { CGPoint(x: $0.box.midX, y: $0.box.midY) }
  }

  func showMore() { apply(.showMore(Self.slot)) }

  func headerPoint(_ column: DocColumn) -> CGPoint? {
    motion.headerSpots(frame).firstIndex { $0.column == column }.flatMap { headerPoint($0) }
  }

  func contains(_ point: CGPoint) -> Bool { frame.section.contains(point) }

  func pressHeader(_ key: SortKey) { apply(.sort(Self.slot, key)) }

  /// Scrolls as the page does from here on: elastic edges, and a spring to either end.
  func scrollsLikeThePage() { elastic = elastic ?? ScrollPosition() }

  func scroll(toEnd: Bool) { elastic?.scroll(to: toEnd ? Double(maxScroll) : 0, animated: !env.reduceMotion()) }

  /// A trackpad pull of `dy` from where it is, then let go.
  func pull(_ dy: CGFloat) { elastic?.gesture(Double(dy)) }
  func letGo() { elastic?.release() }

  private var more: DocTableScene.MoreButtons {
    guard isOpen, let size else { return DocTableScene.MoreButtons(less: false, more: false) }
    let count = shown.count
    return DocTableScene.MoreButtons(less: count > size.limit, more: count < size.total)
  }

  /// The frame, its top row's label at the stage's top; a header on its own sits mid-stage.
  private var frame: GroupFrame {
    let w = min(width, stage.width)
    func at(_ top: CGFloat, pinLine: CGFloat = -.infinity) -> GroupFrame {
      GroupFrame(top: top, width: w, x: (stage.midX - w / 2).rounded(), rows: shown.count,
                 hasMore: isOpen && size.map { docs.count > $0.limit } ?? false, pinLine: pinLine,
                 cardRows: motion.batch?.rows, openness: motion.fold?.height ?? 1)
    }
    switch part {
    case .table: return at(stage.minY + Self.top - scrollY, pinLine: stage.minY + Self.top)
    case .sectionHeader: return at((stage.midY - DocTableMetrics.labelHeight / 2).rounded())
    case .columnHeader: return at((stage.midY - at(0).headerRow.midY).rounded())
    }
  }

  private static let top: CGFloat = 20

  // MARK: Changes

  func setWidth(_ w: CGFloat) {
    width = w
    refresh(resized: true)
  }

  /// Shows other invoices, or the same ones in another order: rows morph in place, and any the
  /// table gains or loses reflow in or out.
  func show(_ next: [Doc], label: SectionLabel? = nil, limit: Int?) {
    let was = shown
    docs = next
    self.limit = limit
    if let label { self.label = label }
    motion.batch = nil
    let now = shown.count
    let reflows = was.count != now && !was.isEmpty && now > 0 && !env.reduceMotion()
    if reflows { motion.reflow(from: was, to: now) }
    isHoverHeld = true
    refresh(withBatch: reflows)
  }

  /// Folds the table away, or opens it again.
  func setOpen(_ open: Bool) {
    guard open != isOpen else { return }
    let was = shown
    isOpen = open
    motion.batch = nil
    if env.reduceMotion() {
      motion.fold = nil
      isGone = !open
    } else if open {
      isGone = false
      if motion.fold == nil { motion.fold = .opening() } else { motion.fold!.unfold() }
    } else if motion.fold == nil {
      motion.fold = .closing()
      if was.count > 1 { motion.reflow(from: was, to: 1) }
    } else {
      motion.fold!.fold()
    }
    refresh(withBatch: motion.batch != nil)
  }

  /// Sorts by `target` (nil: the group's own order), as presses on the headers would.
  func setSort(_ target: DocSort?) {
    guard target != sort, let key = target?.key ?? sort?.key else { return }
    for _ in 0..<3 where sort != target { _ = state.apply(.sort(Self.slot, key)) }
    motion.batch = nil
    isHoverHeld = true
    refresh()
  }

  func playDust() {
    motion.playDust(sort?.key ?? .amount, scale: env.scale())
  }

  private func apply(_ action: Action) {
    let before = shown.count
    let changes = state.apply(action, sizes: { [size] _ in size })
    guard !changes.isEmpty else { return }
    var withBatch = false
    switch action {
    case .showMore, .showLess:
      motion.batch = nil
      let now = shown.count
      if now != before, !env.reduceMotion() {
        motion.step(from: before, to: now, of: docs.sorted(by: sort))
        withBatch = true
      }
    case .sort(_, let key):
      motion.batch = nil
      isHoverHeld = true
      motion.pressedSort(key, clears: sort == nil, scale: env.scale(), reduceMotion: env.reduceMotion())
    default:
      break
    }
    refresh(withBatch: withBatch)
  }

  /// The design values changed: lay out again from them.
  func tokensChanged() {
    widths = nil
    refresh(resized: true)
  }

  private func content(_ shown: [Doc]) -> [DocColumn: CGFloat] {
    let ids = Set(shown.map(\.id))
    if let widths, widths.ids == ids { return widths.content }
    let measured = DocTableMetrics.contentWidths(shown, measurer: env.measurer)
    widths = (ids, measured)
    return measured
  }

  /// Points the motion at what the table now shows.
  private func refresh(resized: Bool = false, withBatch: Bool = false) {
    guard stage != .zero else { return }
    let shown = shown, frame = frame, reduce = env.reduceMotion()
    if shown.isEmpty {
      motion.clear()
    } else {
      motion.show(shown, label: label, tracks: TableTracks(content: content(shown), available: frame.available),
                  frame: frame, in: stage, resized: resized, withBatch: withBatch, reduceMotion: reduce,
                  measurer: env.measurer)
    }
    let ids = shown.map(\.id), selected = Set(state.selected)
    motion.select(ids, selected: selected, reduceMotion: reduce)
    refreshPointer()
    let hovered = motion.hover.row
    for id in ids {
      rowShown.set(id, on: id == hovered || state.isSelecting, reduceMotion: reduce)
      rowChecked.set(id, on: selected.contains(id), reduceMotion: reduce)
    }
    rowShown.setOff(except: Set(ids), reduceMotion: reduce)
    rowChecked.setOff(except: Set(ids), reduceMotion: reduce)
  }

  /// The table under the pointer: its column header, row and button.
  private func refreshPointer() {
    let frame = frame, shown = shown, reduce = env.reduceMotion()
    let point = isGone ? nil : pointer
    let column = part == .sectionHeader ? nil : point.flatMap { motion.column(at: $0, frame) }
    _ = motion.refreshHeader(frame, hovered: column, sort: sort, reduceMotion: reduce)
    guard part == .table else { return }
    let row = isHoverHeld ? nil : point.flatMap { TableMotion.row(at: $0, frame, count: shown.count) }
    if motion.hoverRow(row.map { shown[$0].id }, index: row ?? 0, reduceMotion: reduce) {
      for doc in shown {
        rowShown.set(doc.id, on: doc.id == motion.hover.row || state.isSelecting, reduceMotion: reduce)
      }
    }
    buttonHover.hover(point.flatMap(button))
  }

  private func button(at point: CGPoint) -> String? {
    if let i = shown.indices.first(where: { DocTableScene.menuButton(in: frame.row($0)).contains(point) }) {
      return HitID.rowMenu(Self.slot, shown[i].id)
    }
    return frame.more.flatMap { bar in more.boxes(in: bar, slot: Self.slot).first { $0.box.contains(point) }?.id }
  }

  // MARK: Input

  func pointerMoved(to point: CGPoint?) {
    pointer = point
    isHoverHeld = false
    refreshPointer()
  }

  /// A press no control took. A row's checkbox track toggles it; while selecting, so does the rest of
  /// it but its menu.
  func press(at point: CGPoint) {
    guard !isGone, part == .table else { return }
    let frame = frame, shown = shown
    if let i = TableMotion.row(at: point, frame, count: shown.count),
       point.x < frame.row(i).minX + TableTracks.lead
         || state.isSelecting && point.x < frame.row(i).maxX - DocTableMetrics.moreIconRight - DocTableMetrics.moreButton {
      apply(.toggleSelected(shown[i].id))
    }
  }

  /// Scrolls the table under its headers, which pin at the stage's top as they do on the page.
  func scroll(by dy: CGFloat) -> Bool {
    if elastic != nil {
      elastic!.gesture(Double(dy))
      // Scrolls come here with no end, so the finger is taken to have lifted after a moment's quiet.
      quietMs = 0
      return true
    }
    let next = min(max(0, scrollY + dy), maxScroll)
    guard next != scrollY else { return false }
    scrollY = next
    refreshPointer()
    return true
  }

  private var maxScroll: CGFloat {
    part == .table ? max(0, frame.fullHeight + 2 * Self.top - stage.height) : 0
  }

  // MARK: Frames

  func draw(in ctx: RenderContext, stage: CGRect) {
    if stage != self.stage {
      let first = self.stage == .zero
      self.stage = stage
      refresh(resized: !first)
    }
    if elastic == nil { scrollY = min(scrollY, maxScroll) }
    let shown = shown
    guard !isGone, !shown.isEmpty else { return }
    let group = DocGroup(id: .period, title: label.title, subtitle: label.subtitle, range: nil, docs: docs, limit: limit,
                         slot: Self.slot)
    motion.draw(in: ctx, TableMotion.Content(
      group: group, shown: shown, sort: sort, more: more, rowShown: rowShown, rowChecked: rowChecked,
      selected: state.selected, buttonHover: { [buttonHover] in buttonHover.progress($0) }, days: env.days,
      avatars: env.avatars), frame: frame, clip: stage, part: part, controls: controls)
  }

  private func advanceScroll(dtMs: Double) -> Bool {
    guard elastic != nil, stage != .zero else { return false }
    if quietMs != nil {
      quietMs! += dtMs
      if quietMs! > 80 {
        quietMs = nil
        elastic!.release()
      }
    }
    elastic!.dimension = Double(max(1, stage.height))
    elastic!.clamp(to: 0...Double(maxScroll))
    let moving = elastic!.step(dtMs: dtMs)
    let next = CGFloat(elastic!.presented(scale: Double(env.scale())))
    if next != scrollY {
      scrollY = next
      refreshPointer()
    }
    return moving || quietMs != nil
  }

  func advance(dtMs: Double) -> Bool {
    var moving = advanceScroll(dtMs: dtMs)
    moving = motion.advanceFills(dtMs: dtMs) || moving
    if motion.batch != nil || motion.fold != nil {
      switch motion.advanceBatch(dtMs: dtMs) {
      case .folded:
        isGone = true
        refresh()
      case .opened:
        // Open with one row: the rest reflow in.
        let shown = shown
        if shown.count > 1 { motion.reflow(from: Array(shown.prefix(1)), to: shown.count) }
        refresh(withBatch: shown.count > 1)
      case nil:
        refreshPointer()
      }
      moving = true
    }
    if motion.advanceColumns(dtMs: dtMs) {
      moving = true
      refreshPointer()
    }
    moving = motion.advanceMorphs(dtMs: dtMs) || moving
    moving = motion.advanceHeader(dtMs: dtMs) || moving
    moving = buttonHover.advance(dtMs: dtMs) || moving
    moving = rowShown.advance(dtMs: dtMs) || moving
    return rowChecked.advance(dtMs: dtMs) || moving
  }
}

private let widthHelp = "The table's width here. Columns drop out when they don't fit, Paid first."

/// The sort, as controls: a column (or none) and a direction.
@MainActor
private enum SortControl {
  static let keys: [(label: String, key: SortKey?)] = [
    ("None", nil), ("Client", .client), ("Amount", .amount), ("Paid", .paid), ("Issued", .issued),
  ]

  static func controls(_ sort: DocSort?) -> [StoryControl] {
    [
      .choice("sort", "Sort", keys.map(\.label), keys.firstIndex { $0.key == sort?.key } ?? 0, showsLabel: false,
              help: "The column sorted by. A press on its header does the same."),
      .choice("direction", "Direction", ["Up", "Down"], sort?.direction == .descending ? 1 : 0,
              help: "Which way it's sorted."),
    ]
  }

  /// Returns whether `key` was one of these.
  static func set(_ key: String, to value: Double, _ table: StoryTable) -> Bool {
    switch key {
    case "sort":
      table.setSort(keys[Int(value)].key.map { DocSort(key: $0, direction: table.sort?.direction ?? .ascending) })
    case "direction":
      table.setSort(table.sort.map { DocSort(key: $0.key, direction: value == 1 ? .descending : .ascending) })
    default:
      return false
    }
    return true
  }
}

// MARK: Stories

@MainActor
final class SectionHeaderStory: ComponentStory {
  let info = StoryInfo(id: "sectionHeader", name: "SectionHeader", tier: .component,
                       description: "A table's heading and its dates. Its letters morph when the table shows another group; press it for the next one.")
  private let env: StoryEnvironment
  private var section = 0
  private var hasDates = true
  private var start = -30
  private var length = 29
  private lazy var table = StoryTable(env, story: "sectionHeader", part: .sectionHeader, docs: Array(env.docs.prefix(1)), label: label)

  private static let sections = [
    (name: "Overdue", title: "Overdue", subtitle: "Previous 30 days", start: -30, length: 29),
    (name: "Week", title: "Week", subtitle: "7 days", start: 0, length: 6),
    (name: "Due", title: "Due", subtitle: "Following 3 weeks", start: 7, length: 20),
    (name: "Results", title: "Results", subtitle: "12 matches", start: 0, length: 0),
  ]

  init(_ env: StoryEnvironment) { self.env = env }

  private var label: SectionLabel {
    let s = Self.sections[section]
    guard hasDates else { return SectionLabel(title: s.title, subtitle: s.subtitle) }
    func date(_ offset: Int) -> String { Format.date(env.days.iso(offset: offset), .short, days: env.days) }
    return SectionLabel(title: s.title, subtitle: s.subtitle, start: date(start), end: date(start + length))
  }

  let swaps = Swaps(inks: [AppTokens.Inks.headingTitle, AppTokens.Inks.headingSubtitle, AppTokens.Inks.headingDates])

  var controls: [StoryControl] {
    [
      .choice("section", "Section", Self.sections.map(\.name), section, showsLabel: false, help: "The group the heading names."),
      .toggle("dates", "Dates", hasDates, help: "Shows the group's dates. Search results have none."),
      .slider("start", "Starts", Double(start), -365...365, help: "The first date, in days from today.") { "\(Int($0)) d" },
      .slider("length", "Length", Double(length), 0...120, help: "How many days after it the last date is.") { "\(Int($0)) d" },
      .slider("width", "Width", Double(table.width), 320...800, step: 4, help: "The heading's width here.") { "\(Int($0)) pt" },
    ]
  }

  var tokens: [Token] { AppTokens.SectionHeader.own }
  var paints: [Paint] {
    typealias P = AppTokens.Palette
    return [
      .color(P.ink), .strength(P.label), .strength(P.faint), .strength(P.secondary),
      .strength(P.headingDivider),
    ]
  }
  var styles: [TextToken] { [AppTokens.Text.section, AppTokens.Text.range] }
  var motions: [MotionPreset] { [AppMotion.letters] }

  func demo(_ transition: String) -> [DemoStep] {
    [(0.0, 0), (400, 1), (1500, 2), (2600, 0)].map { at, section in
      DemoStep(at) { [unowned self] in set("section", to: Double(section)) }
    }
  }

  func set(_ key: String, to value: Double) {
    switch key {
    case "section":
      section = Int(value)
      (start, length) = (Self.sections[section].start, Self.sections[section].length)
      hasDates = Self.sections[section].name != "Results"
    case "dates": hasDates = value == 1
    case "start": start = Int(value)
    case "length": length = Int(value)
    case "width": return table.setWidth(CGFloat(value))
    default: return
    }
    table.show(table.docs, label: label, limit: nil)
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) { table.draw(in: ctx, stage: stage) }
  func press(at point: CGPoint) { set("section", to: Double((section + 1) % Self.sections.count)) }
  func advance(dtMs: Double) -> Bool { table.advance(dtMs: dtMs) }
  func tokensChanged() { table.tokensChanged() }
}

@MainActor
final class TableHeaderStory: ComponentStory {
  let info = StoryInfo(id: "tableHeader", name: "TableHeader", tier: .component,
                       description: "Column names with a tab that follows the pointer. Press one to sort; a third press blows the sort away.")
  private let table: StoryTable

  init(_ env: StoryEnvironment) {
    table = StoryTable(env, story: "tableHeader", part: .columnHeader, docs: Array(env.docs.prefix(6)), label: SectionLabel(title: "", subtitle: ""))
  }

  var controls: [StoryControl] {
    SortControl.controls(table.sort) + [
      .slider("width", "Width", Double(table.width), 320...800, step: 4, help: widthHelp) { "\(Int($0)) pt" },
      .button("dust", "Play dust", help: "Plays the dust on the sorted column, or on Amount."),
    ]
  }

  var tokens: [Token] { AppTokens.TableHeader.all }
  var paints: [Paint] {
    typealias P = AppTokens.Palette
    return [
      .color(P.ink), .strength(P.divider), .strength(P.tray), .strength(P.hairline),
    ]
  }
  var styles: [TextToken] { [AppTokens.Text.header] }
  var motions: [MotionPreset] {
    [AppMotion.headerFollow, AppMotion.headerFillIn, AppMotion.headerFillOut, AppMotion.headerFade, AppMotion.sortQuick,
     AppMotion.sortTurn, AppMotion.sortGlyphFade, AppMotion.columnSettleResize]
  }

  func demo(_ transition: String) -> [DemoStep] {
    switch transition {
    case AppMotion.sortQuick.name, AppMotion.sortTurn.name, AppMotion.sortGlyphFade.name:
      // Amount up, down, then cleared.
      let presses: [DemoStep] = [400.0, 1300, 2200].map { at in
        DemoStep(at) { [unowned self] in table.pressHeader(.amount) }
      }
      // The pointer stays on the header: the ✕ for the next press only shows there.
      let hold = DemoStep(200) { [unowned self] in
        pointerMoved(to: table.headerPoint(.amount))
      }
      return [DemoStep(0) { [unowned self] in table.setSort(nil) }, hold] + presses
        + [DemoStep(3100) { [unowned self] in pointerMoved(to: nil) }]
    case AppMotion.columnSettleResize.name:
      return [(0.0, 680), (400, 420), (1500, 680)].map { at, width in
        DemoStep(at) { [unowned self] in set("width", to: Double(width)) }
      }
    default:
      let visits: [DemoStep] = [(300.0, 0), (800, 1), (1300, 3), (1800, 2)].map { at, column in
        DemoStep(at) { [unowned self] in pointerMoved(to: table.headerPoint(column)) }
      }
      return visits + [DemoStep(2600) { [unowned self] in pointerMoved(to: nil) }]
    }
  }

  func set(_ key: String, to value: Double) {
    if SortControl.set(key, to: value, table) { return }
    switch key {
    case "width": table.setWidth(CGFloat(value))
    case "dust": table.playDust()
    default: break
    }
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) { table.draw(in: ctx, stage: stage) }
  func pointerMoved(to point: CGPoint?) { table.pointerMoved(to: point) }
  func press(at point: CGPoint) { table.press(at: point) }
  func advance(dtMs: Double) -> Bool { table.advance(dtMs: dtMs) }
  func tokensChanged() { table.tokensChanged() }
}

@MainActor
final class DocTableStory: ComponentStory {
  let info = StoryInfo(id: "docTable", name: "DocTable", tier: .composite,
                       description: "A group of invoices. Past its limit the rest wait behind Show more. Sort, select and scroll it.")
  private let env: StoryEnvironment
  private var rows = 12
  private var limit = 5
  private var status = 0
  private let table: StoryTable

  init(_ env: StoryEnvironment) {
    self.env = env
    table = StoryTable(env, story: "docTable", docs: Array(env.docs.prefix(rows)), label: SectionLabel(title: "Due", subtitle: "Following 3 weeks"),
                       limit: limit)
  }

  let swaps = Swaps(inks: [AppTokens.Inks.tableMore, AppTokens.Inks.moreChevron])

  var controls: [StoryControl] {
    [
      .slider("rows", "Invoices", Double(rows), 1...Double(max(1, env.docs.count)), help: "How many invoices are in the group."),
      .slider("limit", "Limit", Double(limit), 1...20, help: "How many rows show before Show more. On the page it's 3 in the first table and 5 in the rest."),
      StatusFilter.control(status),
      .slider("width", "Width", Double(table.width), 320...800, step: 4, help: widthHelp) { "\(Int($0)) pt" },
      .toggle("open", "Shown", table.isOpen, help: "Folds the table away, as when a period has no such group, or brings it back."),
    ]
  }

  /// The gap below it takes another table to see, so Shape and space tunes it.
  var tokens: [Token] { [AppTokens.SectionHeader.gapBelow] + AppTokens.DocTable.all.filter { $0 != AppTokens.DocTable.gapBelow } }
  var parts: [String] { ["sectionHeader", "tableHeader", "docRow"] }
  var paints: [Paint] {
    typealias P = AppTokens.Palette
    return [
      .color(P.ink), .color(P.canvas), .color(P.selected), .strength(P.tray), .strength(P.card),
      .strength(P.stripe), .strength(P.rowHover), .strength(P.divider), .strength(P.hairline),
      .strength(P.secondary),
      .color(P.checkBorder), .color(P.checkedBorder), .color(P.tick),
      .strength(P.unchecked), .color(P.avatarFill), .strength(P.avatarRing),
      .strength(P.rowButton), .strength(P.moreHover), .strength(P.muted), .strength(P.ringTrack),
      .strength(P.headingDivider),
    ]
  }
  var styles: [TextToken] { [AppTokens.Text.more] }
  var motions: [MotionPreset] {
    [AppMotion.rowBatch, AppMotion.sectionFold, AppMotion.columnSettle, AppMotion.columnSettleResize, AppMotion.rowHoverGlide,
     AppMotion.rowHoverFade, AppMotion.hoverFade]
  }

  private func step(_ at: Double, _ key: String, _ value: Double) -> DemoStep {
    DemoStep(at) { [unowned self] in set(key, to: value) }
  }

  func demo(_ transition: String) -> [DemoStep] {
    let start = [step(0, "status", 0), step(0, "rows", 6), step(0, "limit", 3), step(0, "width", 640), step(0, "open", 1)]
    switch transition {
    case AppMotion.rowBatch.name:
      let more = DemoStep(400) { [unowned self] in table.showMore() }
      return start + [more, step(1800, "rows", 3), step(2900, "rows", 6)]
    case AppMotion.hoverFade.name:
      return start + [(400.0, true), (1100, false), (1800, true), (2500, false)].map { at, on in
        DemoStep(at) { [unowned self] in pointerMoved(to: on ? table.morePoint : nil) }
      }
    case AppMotion.sectionFold.name:
      return start + [step(400, "open", 0), step(1600, "open", 1)]
    case AppMotion.columnSettle.name:
      return start + [step(400, "status", 1), step(1500, "status", 3), step(2600, "status", 0)]
    case AppMotion.columnSettleResize.name:
      return start + [step(400, "width", 420), step(1500, "width", 640)]
    default:
      let visits: [DemoStep] = [(300.0, 0), (800, 1), (1300, 2), (1800, 0)].map { at, row in
        DemoStep(at) { [unowned self] in pointerMoved(to: table.rowPoint(row)) }
      }
      return start + visits + [DemoStep(2600) { [unowned self] in pointerMoved(to: nil) }]
    }
  }

  var note: String? {
    if table.docs.isEmpty { return "No invoices with this status." }
    return table.selectedCount > 0 ? "\(table.selectedCount) selected" : nil
  }

  func set(_ key: String, to value: Double) {
    switch key {
    case "rows": rows = Int(value)
    case "limit": limit = Int(value)
    case "status": status = Int(value)
    case "width": return table.setWidth(CGFloat(value))
    case "open": return table.setOpen(value == 1)
    default: return
    }
    table.show(Array(StatusFilter.apply(status, env.docs).prefix(rows)), limit: limit)
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) { table.draw(in: ctx, stage: stage) }
  func pointerMoved(to point: CGPoint?) { table.pointerMoved(to: point) }
  func press(at point: CGPoint) { table.press(at: point) }
  func scroll(by dy: CGFloat) -> Bool { table.scroll(by: dy) }
  func advance(dtMs: Double) -> Bool { table.advance(dtMs: dtMs) }
  func tokensChanged() { table.tokensChanged() }
}

@MainActor
final class ScrollTableStory: ComponentStory {
  let info = StoryInfo(id: "scrollTable", name: "Scroll table", tier: .composite,
                       description: "A long table that scrolls as the page does: its ends stretch and spring back.")
  private let table: StoryTable

  init(_ env: StoryEnvironment) {
    table = StoryTable(env, story: "scrollTable", docs: env.docs, label: SectionLabel(title: "Invoices", subtitle: "All of them"))
    table.scrollsLikeThePage()
  }

  var controls: [StoryControl] {
    [
      .button("top", "To top", help: "Scrolls to the first invoice on the page's spring."),
      .button("end", "To end", help: "Scrolls to the last one."),
    ]
  }

  var parts: [String] { ["docTable"] }
  var motions: [MotionPreset] { [AppMotion.scrollTo, AppMotion.scrollBounceBack] }

  func set(_ key: String, to value: Double) {
    switch key {
    case "top": table.scroll(toEnd: false)
    case "end": table.scroll(toEnd: true)
    default: break
    }
  }

  func demo(_ transition: String) -> [DemoStep] {
    if transition == AppMotion.scrollTo.name {
      return [(0.0, "top"), (400, "end"), (1600, "top")].map { at, key in
        DemoStep(at) { [unowned self] in set(key, to: 1) }
      }
    }
    // Pulled past the top and let go, twice.
    var steps = [DemoStep(0) { [unowned self] in set("top", to: 1) }]
    for at in [500.0, 1700] {
      for n in 0..<12 { steps.append(DemoStep(at + Double(n) * 16) { [unowned self] in table.pull(-22) }) }
      steps.append(DemoStep(at + 220) { [unowned self] in table.letGo() })
    }
    return steps
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) { table.draw(in: ctx, stage: stage) }
  func pointerMoved(to point: CGPoint?) { table.pointerMoved(to: point) }
  func press(at point: CGPoint) { table.press(at: point) }
  func scroll(by dy: CGFloat) -> Bool { table.scroll(by: dy) }
  func advance(dtMs: Double) -> Bool { table.advance(dtMs: dtMs) }
  func tokensChanged() { table.tokensChanged() }
}

@MainActor
final class MorphingTableStory: ComponentStory {
  let info = StoryInfo(id: "morphingTable", name: "Morphing table", tier: .composite,
                       description: "Rows stay where they are and morph into the invoice that now belongs there. Shuffle, filter or sort to change them.")
  private let env: StoryEnvironment
  private var count = 8
  private var status = 0
  private var seed: UInt64 = 0
  private let table: StoryTable

  init(_ env: StoryEnvironment) {
    self.env = env
    table = StoryTable(env, story: "morphingTable", docs: Array(env.docs.prefix(count)), label: Self.label(min(count, env.docs.count)))
  }

  private static func label(_ count: Int) -> SectionLabel { SectionLabel(title: "Invoices", subtitle: "\(count) shown") }

  var controls: [StoryControl] {
    [
      .button("shuffle", "Shuffle", help: "Puts other invoices in the rows."),
      .button("next", "Next status", help: "Shows the next status's invoices."),
      .button("restore", "Restore", help: "Goes back to the first invoices, unsorted."),
      StatusFilter.control(status),
      .slider("count", "Rows", Double(count), 1...12, help: "How many invoices show, if there are that many."),
    ] + SortControl.controls(table.sort)
  }

  var parts: [String] { ["docTable"] }
  var paints: [Paint] {
    typealias P = AppTokens.Palette
    return [.color(P.ink), .color(P.overdue), .color(P.paid), .strength(P.secondary), .strength(P.stripe), .strength(P.rowHover),
            .color(P.avatarFill), .strength(P.avatarRing), .strength(P.ringTrack), .strength(P.headingDivider)]
  }
  var styles: [TextToken] { [AppTokens.Text.primary, AppTokens.Text.number, AppTokens.Text.secondary, AppTokens.Text.inline] }
  var motions: [MotionPreset] {
    [AppMotion.letters, AppMotion.statusOut, AppMotion.statusIn, AppMotion.ringSweep, AppMotion.columnSettle, AppMotion.rowBatch]
  }

  /// The rows taken over by other invoices, or for the batch, rows coming and going.
  func demo(_ transition: String) -> [DemoStep] {
    let start = [DemoStep(0) { [unowned self] in
      set("restore", to: 1)
      set("count", to: 4)
    }]
    if transition == AppMotion.rowBatch.name {
      let counts: [DemoStep] = [(400.0, 8), (1800, 4)].map { at, count in
        DemoStep(at) { [unowned self] in set("count", to: Double(count)) }
      }
      return start + counts
    }
    let shuffles: [DemoStep] = [400.0, 1600, 2800].map { at in
      DemoStep(at) { [unowned self] in set("shuffle", to: 1) }
    }
    return start + shuffles
  }

  var note: String? { table.docs.isEmpty ? "No invoices with this status." : nil }

  func set(_ key: String, to value: Double) {
    if SortControl.set(key, to: value, table) { return }
    switch key {
    case "shuffle": seed += 1
    case "next": status = (status + 1) % StatusFilter.options.count
    case "restore":
      (seed, status) = (0, 0)
      table.setSort(nil)
    case "status": status = Int(value)
    case "count": count = Int(value)
    default: return
    }
    var docs = StatusFilter.apply(status, env.docs)
    if seed > 0 {
      var random = SplitMix(seed)
      for i in stride(from: docs.count - 1, to: 0, by: -1) { docs.swapAt(i, Int(random.next() * Double(i + 1))) }
    }
    docs = Array(docs.prefix(count))
    table.show(docs, label: Self.label(docs.count), limit: nil)
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) { table.draw(in: ctx, stage: stage) }
  func pointerMoved(to point: CGPoint?) { table.pointerMoved(to: point) }
  func press(at point: CGPoint) { table.press(at: point) }
  func scroll(by dy: CGFloat) -> Bool { table.scroll(by: dy) }
  func advance(dtMs: Double) -> Bool { table.advance(dtMs: dtMs) }
  func tokensChanged() { table.tokensChanged() }
}
