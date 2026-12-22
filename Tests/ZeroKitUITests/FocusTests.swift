import CoreGraphics
import XCTest
@testable import ZeroKitUI

/// Parity with UI SDK where a mistake wouldn't show: key maps, the Tab stop, moves to items that
/// aren't rendered, matching and scoring. Expected values are from its source and tests.
@MainActor final class FocusTests: XCTestCase {
  /// Renders parts in a row, 10 points each.
  private func commit(_ host: UIRuntime, _ parts: [AnyPart]) {
    host.commit(parts.enumerated().map { index, part in
      ComponentNode(part: part, frame: CGRect(x: index * 10, y: 0, width: 10, height: 10))
    })
  }
  private func press(_ host: UIRuntime, _ keys: Key...) { for key in keys { host.key(KeyPress(key)) } }
  private func stops(_ host: UIRuntime) -> [String] { host.tabStops(in: nil).map(\.key) }

  // MARK: Rows and cells rendered on demand

  private struct NoState: Equatable {}
  private struct RowSlots { let row: Slot<NoState, Void, Void> }
  private func rows(_ row: Slot<NoState, Void, Void>, host: UIRuntime) -> (ClosedRange<Int>) -> [AnyPart] {
    let list = definePrimitive(name: "list", state: { (_: Void) in NoState() }, api: { _ in }, slots: RowSlots(row: row))
      .make(id: "list", host: host, options: ())
    return { range in range.map { list.part(\.row, String($0)) } }
  }

  func testAMoveToARowThatIsNotRenderedLandsOnceItIs() {
    let host = UIRuntime()
    let items = (0..<10_000).map { RovingItem(String($0)) }
    var revealed: [String] = []
    let roving = RovingFocus(host: host, items: { items }, ref: { PartRef("list", "row", $0) }, reveal: { revealed.append($0) })
    let rows = rows(Slot(
      "row", focus: { roving.policy($0.key) }, onKey: { roving.key($1, on: $0.key) != nil },
      onFocus: { roving.focusChanged($0.key, $1) }, bind: { roving.bind($0.key) }), host: host)

    commit(host, rows(0...4))
    XCTAssertEqual(stops(host), ["0"])
    roving.focus("4")
    press(host, .down)
    XCTAssertEqual(revealed, ["5"])
    XCTAssertEqual(stops(host), ["4"], "the group keeps a stop while the row waits")
    // The row it left can go in the same render.
    commit(host, rows(5...9))
    XCTAssertEqual(host.focused?.key, "5")

    press(host, .end)
    XCTAssertEqual(revealed, ["5", "9999"])
    roving.focus("6")
    commit(host, rows(6...9) + rows(9999...9999))
    XCTAssertEqual(host.focused?.key, "6", "a newer move gives the waiting one up")
    // Scrolled away from its current row, the list can still be reached.
    commit(host, rows(20...24))
    XCTAssertEqual(stops(host), ["20"])
  }

  func testGridKeysAndACellThatIsNotRendered() {
    let host = UIRuntime()
    // 13 cells in 3 columns, with the first two and what's past the end disabled.
    var moves: [Bool] = []
    let grid = GridFocus(
      host: host, rows: { 5 }, columns: { 3 }, ref: { PartRef("list", "row", String($0.row * 3 + $0.column)) },
      pageSize: { 2 }, isDisabled: { !(2..<13).contains($0.row * 3 + $0.column) }, onMove: { moves.append($0.isExtending) })
    func cell(_ key: String) -> GridCell { GridCell(row: Int(key)! / 3, column: Int(key)! % 3) }
    let cells = rows(Slot(
      "row", focus: { grid.policy(cell($0.key)) }, onKey: { grid.key($1) },
      onFocus: { grid.focusChanged(cell($0.key), $1) }, bind: { grid.bind(cell($0.key)) }), host: host)
    func active() -> Int? { grid.active.map { $0.row * 3 + $0.column } }

    commit(host, cells(0...8))
    XCTAssertEqual(stops(host), ["2"])
    host.moveTab(backward: false)
    press(host, .down); XCTAssertEqual(active(), 5)
    press(host, .home); XCTAssertEqual(active(), 3)
    press(host, .up); XCTAssertEqual(active(), 3, "the cell above is disabled")
    host.key(KeyPress(.right, modifiers: .shift)); XCTAssertEqual(active(), 4)
    XCTAssertEqual(moves, [false, false, true])
    host.key(KeyPress(.end, modifiers: .command)); XCTAssertEqual(active(), 12, "the last row isn't full")
    XCTAssertEqual(host.focused?.key, "4")
    commit(host, cells(6...14))
    XCTAssertEqual(host.focused?.key, "12")
    press(host, .pageUp); XCTAssertEqual(active(), 6)
    host.key(KeyPress(.home, modifiers: .control)); XCTAssertEqual(active(), 2)
    host.focus(PartRef("list", "row", "7"))
    commit(host, cells(0...8))
    XCTAssertEqual(host.focused?.key, "7", "focus went elsewhere before the cell rendered")
  }

  func testNearestPrefersWhatIsStraightAhead() {
    func box(_ x: Double, _ y: Double) -> CGRect { CGRect(x: x, y: y, width: 10, height: 10) }
    let right = CGVector(dx: 1, dy: 0)
    XCTAssertEqual(SpatialMove.nearest(to: box(0, 0), in: [("aside", box(20, 30)), ("ahead", box(80, 0))], direction: right), "ahead")
    XCTAssertEqual(SpatialMove.nearest(to: box(0, 0), in: [("near", box(20, 20)), ("far", box(50, 0))], direction: right), "far")
    XCTAssertNil(SpatialMove.nearest(to: box(0, 0), in: [("behind", box(-20, 0))], direction: right))
  }

  func testFocusRecoversFromARemovedRow() {
    let host = UIRuntime()
    let recovery = FocusRecovery(host: host) { PartRef("list", "row", $0.ref.key == "2" ? "1" : "") }
    let rows = rows(Slot("row", focus: { _ in .tabStop }, bind: { recovery.bind($0.ref) }), host: host)
    commit(host, rows(0...2))
    host.focus(PartRef("list", "row", "2"))
    commit(host, rows(0...1))
    XCTAssertEqual(host.focused?.key, "1")
    commit(host, rows(0...0))
    XCTAssertNil(host.focused)
  }

  // MARK: Primitives

  func testTabsKeepOneStopAndSkipSelectingDisabledTabs() {
    let host = UIRuntime()
    var changes: [String] = []
    let items = [NavigationItem("a"), NavigationItem("b", isDisabled: true), NavigationItem("c")]
    let onChange: @MainActor (String?, ChangeDetails) -> Void = { changes.append("\($0 ?? "-") \($1.reason.rawValue)") }
    let tabs = Tabs.primitive.make(id: "t", host: host, options: .init(items: items, value: Control(initial: nil, onChange: onChange)))
    func render() { commit(host, items.map { tabs.part(\.tab, $0.key) } + [tabs.part(\.panel, "a", .init())].filter(\.isPresent)) }
    render()
    XCTAssertEqual(tabs.state.value, "a")
    XCTAssertEqual(host.tabStops(in: nil).map(\.description), ["t/tab:a", "t/panel:a"], "an empty panel is a stop")
    tabs.api.focus()
    press(host, .right)
    XCTAssertEqual(host.focused?.key, "b", "disabled tabs take focus")
    XCTAssertEqual(tabs.state.value, "a")
    XCTAssertEqual(host.tabStops(in: nil).first?.key, "b")
    press(host, .right, .right, .left)
    XCTAssertEqual(changes, ["c list-navigation", "a list-navigation", "c list-navigation"])
    XCTAssertEqual(tabs.state.direction, .right)
    host.layoutDirection = .rightToLeft
    press(host, .left)
    XCTAssertEqual(tabs.state.value, "a")
    tabs.setOptions(.init(items: Array(items.dropFirst()), value: Control(initial: nil, onChange: onChange)))
    XCTAssertEqual(changes.last, "c item-removed")
  }

  func testRadioKeysAlsoInAToolbar() {
    let host = UIRuntime()
    var submits = 0
    let items = [NavigationItem("a"), NavigationItem("b", isDisabled: true), NavigationItem("c")]
    let radios = RadioGroup.primitive.make(id: "r", host: host, options: .init(items: items, onSubmit: { submits += 1 }))
    commit(host, items.map { radios.part(\.item, $0.key) })
    host.moveTab(backward: false)
    press(host, .enter, .end)
    XCTAssertEqual(submits, 1)
    XCTAssertNil(radios.state.value)
    press(host, .space); XCTAssertEqual(radios.state.value, "a")
    press(host, .down); XCTAssertEqual(radios.state.value, "c")
    press(host, .right); XCTAssertEqual(radios.state.value, "a")

    let bar = Toolbar.primitive.make(id: "bar", host: host, options: .init())
    let segments = SegmentedControl.primitive.make(id: "s", host: host, options: .init(items: items, toolbar: bar.api.scope))
    commit(host, [bar.part(\.item, "undo", .init { _ in })] + items.map { segments.part(\.item, $0.key) }
      + [bar.part(\.item, "redo", .init(isDisabled: true) { _ in XCTFail("disabled") })])
    XCTAssertEqual(stops(host), ["undo"])
    bar.api.focus()
    press(host, .right, .right)
    XCTAssertNil(segments.state.value, "arrows only move focus")
    press(host, .enter)
    XCTAssertEqual(segments.state.value, "c")
    XCTAssertEqual(stops(host), ["c"])
    press(host, .right, .enter)
    XCTAssertEqual(host.focused?.key, "redo")
    press(host, .right)
    XCTAssertEqual(host.focused?.key, "undo")
  }

  func testToggleGroupAndAccordionValues() {
    let host = UIRuntime()
    let items = ["a", "b", "c"].map { NavigationItem($0) }
    let many = ToggleGroup.primitive.make(id: "m", host: host, options: .init(items: items, allowsMultiple: true))
    many.api.toggle("c")
    many.api.toggle("a")
    XCTAssertEqual(many.state.value, ["a", "c"], "in the items' order")
    let one = ToggleGroup.primitive.make(id: "o", host: host, options: .init(items: items, isDeselectable: false))
    one.api.toggle("a")
    one.api.toggle("b")
    XCTAssertFalse(one.api.toggle("b"))
    XCTAssertEqual(one.state.value, ["b"])

    let accordion = Accordion.primitive.make(id: "x", host: host, options: .init(
      items: [.init("a", onOpenChange: { if !$0 { $1.cancel() } }), .init("b"), .init("c", isDisabled: true)], isCollapsible: false))
    XCTAssertTrue(accordion.api.open("b"))
    XCTAssertFalse(accordion.api.close("b"))
    XCTAssertTrue(accordion.api.open("a"))
    XCTAssertFalse(accordion.api.open("b"), "an item that refuses to close keeps the others closed")
    let all = Accordion.primitive.make(id: "y", host: host, options: .init(items: [.init("a"), .init("c", isDisabled: true)], allowsMultiple: true))
    all.api.openAll()
    XCTAssertEqual(all.state.value, ["a"])
  }

  // MARK: Text

  func testFoldingMatchingAndScoring() {
    let en = TextFolder(locale: Locale(identifier: "en"))
    XCTAssertEqual(String(en.fold("Łódź Smørrebrød İstanbul")), "lodz smorrebrod istanbul")
    XCTAssertEqual(String(TextFolder(locale: Locale(identifier: "sv")).fold("Älmhult")), "älmhult")
    XCTAssertEqual(String(TextFolder(locale: Locale(identifier: "tr")).fold("ISPARTA")), "ısparta")

    func matched(_ text: String, _ query: String, _ mode: MatchMode) -> [String] {
      matchRanges(text, query, mode, folder: en).map { "\(text.distance(from: text.startIndex, to: $0.lowerBound)) \(text[$0])" }
    }
    XCTAssertEqual(matched("Crème brûlée", "brule", .contains), ["6 brûlé"])
    XCTAssertEqual(matched("\n  Apple", "ap", .startsWith), ["3 Ap"])
    XCTAssertEqual(matched("Pineapple", "ap", .startsWith), [])
    XCTAssertEqual(matched("Upush push", "pu", .fuzzy), ["6 pu"])
    XCTAssertEqual(matched("Git push", "gits", .fuzzy), ["0 Git", "6 s"])
    XCTAssertEqual(matchSegments("Git", matchRanges("Git", "i", .contains, folder: en)).map(\.isMatch), [false, true, false])

    func score(_ text: String, _ query: String) -> Double { fuzzyScore(text, query, folder: en) }
    XCTAssertEqual(score("Set", "set"), 1)
    XCTAssertEqual(score("Settings", "set"), 0.9 + 0.09 * 3 / 8, accuracy: 1e-9)
    XCTAssertEqual(score("Git push", "push"), 0.75 + 0.09 * 4 / 8, accuracy: 1e-9)
    XCTAssertEqual(score("Lava", "av"), 0.6 + 0.09 * 2 / 4, accuracy: 1e-9)
    XCTAssertEqual(score("Git push", "gp"), 0.1 + 0.4 * 2 / 4, accuracy: 1e-9)
    XCTAssertEqual(score("Calendar", "xyz"), 0)
  }

  func testTypeahead() {
    func type(_ labels: [String], _ keys: String, from start: Int? = nil, every gap: Double = 0.1) -> String? {
      var typeahead = Typeahead(folder: TextFolder(locale: Locale(identifier: "en")))
      var current = start
      for (index, key) in keys.enumerated() {
        current = typeahead.search(key, in: labels, from: current, at: Double(index) * gap) ?? current
      }
      return current.map { labels[$0] }
    }
    XCTAssertEqual(type(["Fichier", "Éditer"], "e"), "Éditer")
    XCTAssertEqual(type(["Lamp", "Lock", "Loop", "Note"], "lll"), "Loop")
    XCTAssertEqual(type(["Lamp", "llama", "Lock"], "ll"), "llama")
    XCTAssertEqual(type(["Date", "Delete"], "d", from: 0), "Delete")
    XCTAssertEqual(type(["Share", "Show sidebar"], "sha", from: 0), "Share")
    XCTAssertEqual(type(["Go", "One"], "go", every: 0.5), "One", "a pause starts over")
    XCTAssertNil(type(["Open file", " x"], " "))
  }

  // MARK: Shortcuts and history

  func testShortcutsMatchFormatAndWaitForLayers() {
    XCTAssertEqual(formatShortcut("cmd+shift+alt+ctrl+k mod+y"), "⌃⌥⇧⌘K")
    XCTAssertEqual(formatShortcut("mod+backspace"), "⌘⌫")
    XCTAssertTrue(matchesShortcut(KeyPress(.character("/"), characters: "?", modifiers: .shift), "?"))
    XCTAssertFalse(matchesShortcut(KeyPress(.character("/"), characters: "?", modifiers: .shift), "/"))
    XCTAssertTrue(matchesShortcut(KeyPress(.character("n"), characters: "˜", modifiers: .option), "alt+n"))
    XCTAssertFalse(matchesShortcut(KeyPress(.character("k"), modifiers: [.command, .shift]), "mod+k"))
    XCTAssertTrue(matchesShortcut(KeyPress(.character("y"), modifiers: .command), "mod+shift+z mod+y"))

    let host = UIRuntime()
    let shortcuts = ShortcutRegistry(host: host)
    var ran: [String] = []
    shortcuts.register("escape j mod+k") { _ in ran.append("page") }
    let popup = rows(Slot("row", role: { _ in .textField }, focus: { _ in .tabStop }), host: host)(0...0)[0]
    shortcuts.register("mod+k", options: .init(layer: popup.ref)) { _ in ran.append("popup") }
    func send(_ input: KeyPress) { if !host.key(input) { shortcuts.key(input) } }
    let commandK = KeyPress(.character("k"), modifiers: .command)
    send(commandK)
    commit(host, [popup])
    var close: Cleanup?
    close = host.layers.push(.init(content: popup.ref, isModal: true, onEscape: { _ in close?(); return true }))
    send(commandK)
    send(KeyPress(.character("j")))
    XCTAssertEqual(ran, ["page", "popup"], "a modal pauses the page's")
    send(KeyPress(.escape))
    XCTAssertEqual(ran, ["page", "popup"], "Escape closes the layer first")
    send(KeyPress(.escape))
    send(KeyPress(.escape, isRepeat: true))
    XCTAssertEqual(ran, ["page", "popup", "page"])
    host.focus(popup.ref)
    send(KeyPress(.character("j")))
    XCTAssertEqual(ran.count, 3, "typing in a field")
  }

  private final class Chat { var sent = ["one", "two"]; var field = "draft" }

  func testUndoGroupsAndInputHistory() {
    var stack = UndoStack("", limit: 2)
    stack.record("a", group: "insert", at: 0)
    stack.record("ab", group: "insert", at: 0.4)
    stack.record("abc", group: "insert", at: 0.9)
    stack.record("ab", group: "delete", at: 1)
    XCTAssertEqual([stack.undo(), stack.undo(), stack.undo()], ["abc", "ab", nil])
    stack.record("x", at: 2)
    XCTAssertFalse(stack.canRedo)

    let chat = Chat()
    let history = InputHistory(entries: { chat.sent }, read: { chat.field }, write: { value, _ in chat.field = value; return true }, id: { $0 })
    XCTAssertTrue(history.key(KeyPress(.up)))
    chat.field = "two!"
    XCTAssertTrue(history.key(KeyPress(.up)))
    XCTAssertFalse(history.key(KeyPress(.up)))
    chat.sent.append("three")
    XCTAssertTrue(history.key(KeyPress(.down)))
    XCTAssertEqual(chat.field, "two!")
    XCTAssertTrue(history.key(KeyPress(.down)))
    XCTAssertTrue(history.key(KeyPress(.down)))
    XCTAssertEqual(chat.field, "draft")
  }

  func testPreferenceSavesAndFollowsItsStorage() {
    let name = "zerokit-ui-focus-tests"
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    defaults.set("nonsense", forKey: "scheme")
    let scheme = ColorScheme(system: .dark, storage: DefaultsStorage("scheme", defaults: defaults))
    XCTAssertEqual(scheme.state.choice, .system)
    XCTAssertEqual(scheme.state.resolved, .dark)
    XCTAssertTrue(scheme.set(.light))
    XCTAssertEqual(defaults.string(forKey: "scheme"), "light")
    let changed = expectation(description: "hears another writer")
    let stop = scheme.subscribe { if $0.resolved == .dark { changed.fulfill() } }
    defaults.set("dark", forKey: "scheme")
    wait(for: [changed], timeout: 2)
    stop()
  }
}
