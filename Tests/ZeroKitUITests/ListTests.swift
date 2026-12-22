import CoreGraphics
import XCTest
@testable import ZeroKitUI

/// Parity with upstream's lists where a mistake would be silent. Expected values are from its tests.
@MainActor final class ListTests: XCTestCase {
  private let host = UIRuntime()
  /// Data a test changes after handing it to a closure.
  private final class Box<Value> {
    var value: Value
    init(_ value: Value) { self.value = value }
  }
  private func item(_ key: String, _ disabled: Bool = false) -> ListEntry { .item(ListItem(key, isDisabled: disabled)) }
  /// Renders a list's parts as 20-point rows.
  private func render(_ root: AnyPart, _ rows: [AnyPart]) {
    let nodes = rows.enumerated().map { ComponentNode(part: $1, frame: CGRect(x: 0, y: $0 * 20, width: 100, height: 20)) }
    host.commit([ComponentNode(part: root, frame: CGRect(x: 0, y: 0, width: 100, height: 400), children: nodes)])
  }

  func testRangesReplaceTheRangeAndNotTheBase() {
    var keys: [String] = []
    let selection = Selection(
      keys: { keys }, set: { next, _, _ in keys = next; return true }, order: { ["a", "b", "c", "d", "e", "f"] },
      allowsMultiple: { true }, isSelectable: { $0 != "c" })
    selection.toggle("f", reason: .itemPress)
    selection.toggle("b", reason: .itemPress)
    selection.extend(to: "e", reason: .itemPress)
    XCTAssertEqual(keys, ["f", "b", "d", "e"])
    selection.extend(to: "a", reason: .itemPress)
    XCTAssertEqual(keys, ["f", "b", "a"])
    selection.toggleAll(reason: .itemPress)
    XCTAssertEqual(keys, ["f", "b", "a", "d", "e"])
    selection.toggleAll(reason: .itemPress)
    XCTAssertEqual(keys, [])
    selection.choose("b", reason: .itemPress)
    keys = ["d"]
    XCTAssertNil(selection.anchor)
    selection.setAnchor("e")
    selection.extend(to: "f", reason: .itemPress)
    XCTAssertEqual(keys, ["d", "e", "f"])
  }

  func testCellRanges() {
    XCTAssertEqual(cellsToText([["00", "01"], ["10", "a \"b\"\tc"]]), "00\t01\n10\t\"a \"\"b\"\"\tc\"")
    XCTAssertEqual(textToCells("00\t01\n10\t\"a \"\"b\"\"\tc\""), [["00", "01"], ["10", "a \"b\"\tc"]])
    XCTAssertEqual(textToCells("1\t2\r\n3\t4\r\n"), [["1", "2"], ["3", "4"]])

    var active = CellRange.Cell(row: 1, column: 1)
    var range: CellRange?
    var heard: [String] = []
    host.onAnnounce = { text, _ in heard.append(text) }
    let cells = CellSelection(host: host, grid: .init(
      rows: { 5 }, columns: { 4 }, active: { active }, focus: { cell, _ in active = cell },
      move: { _ in false }, cell: { .init(row: Int($0.y / 20), column: Int($0.x / 50)) }),
      range: { range }, set: { next, _, _ in range = next; return true })
    XCTAssertTrue(cells.key(KeyPress(.down, modifiers: .shift)))
    XCTAssertTrue(cells.key(KeyPress(.space, modifiers: .shift)))
    XCTAssertEqual([range?.rows, range?.columns], [1...2, 0...3])
    _ = cells.key(KeyPress(.escape))
    _ = cells.key(KeyPress(.space, modifiers: .control))
    XCTAssertEqual([range?.rows, range?.columns], [0...4, 1...1])
    _ = cells.key(KeyPress(.character("a"), modifiers: .command))
    XCTAssertEqual(heard.last, "5 rows by 4 columns selected")
    cells.select(CellRange(anchor: .init(row: -2, column: 1), end: .init(row: 9, column: 9)))
    XCTAssertEqual(range?.edges(of: .init(row: 0, column: 1)), [.top, .left])
    XCTAssertEqual([range?.rows, range?.columns], [0...4, 1...3])

    // Only cells that joined, left or changed edges.
    let small = CellRange(anchor: .init(row: 0, column: 0), end: .init(row: 2, column: 2))
    let large = CellRange(anchor: .init(row: 0, column: 0), end: .init(row: 3, column: 2))
    XCTAssertEqual(CellRange.changed(from: small, to: large).map(\.row).sorted(), [2, 2, 2, 3, 3, 3])
  }

  func testFilteringRanksAndDropsStraySeparators() {
    let data: [ListEntry] = [item("Apple"), .separator, .group(ListGroup("b", label: "Berries", items: [ListItem("Blueberry"), ListItem("Raspberry")]))]
    let ranked = ListFilter(id: "prefix first") { item, query in
      item.label.lowercased().hasPrefix(query) ? 2 : item.label.lowercased().contains(query) ? 1 : 0
    }
    XCTAssertEqual(data.filtered(by: "r", ranked), [.group(ListGroup("b", label: "Berries", items: [ListItem("Raspberry"), ListItem("Blueberry")]))])
    XCTAssertEqual(data.filtered(by: "a", .contains), [item("Apple"), .separator, .group(ListGroup("b", label: "Berries", items: [ListItem("Raspberry")]))])
    XCTAssertEqual([item("Éditer"), item("Fichier")].filtered(by: "ED", .contains), [item("Éditer")])
    XCTAssertEqual(data.capped(at: 1), [item("Apple")])
  }

  func testAFieldDrivesAListThatTakesNoFocus() {
    let query = Box("")
    var ended = 0
    let items = [item("apple"), item("banana"), item("cherry", true), item("date")]
    let list = Listbox(host: host, .init(
      items: { items }, trailing: { query.value.isEmpty ? [] : [ListItem("create")] }, query: { query.value }, highlight: StateLink(nil),
      focus: { .virtual }, part: { PartRef("p", "option", $0) }, onEnd: { ended += 1 }))
    func press(_ key: Key, _ modifiers: Modifiers = []) -> String? { _ = list.key(KeyPress(key, modifiers: modifiers)); return list.highlighted }
    XCTAssertEqual(press(.up), "date")
    XCTAssertEqual(ended, 1)
    XCTAssertEqual(press(.down), "apple")
    XCTAssertEqual(press(.down, .command), "date")
    XCTAssertEqual(press(.character("p"), .control), "banana")
    XCTAssertEqual(press(.pageDown), "date")
    XCTAssertFalse(list.key(KeyPress(.home)))
    XCTAssertFalse(list.key(KeyPress(.character("a"))))

    query.value = "an"
    XCTAssertNil(list.activeDescendant)
    list.move(.first)
    XCTAssertEqual(list.highlighted, "banana")
    XCTAssertEqual([list.count, list.visibleKeys.count], [1, 2])
    query.value = "zz"
    list.refresh()
    XCTAssertEqual(list.highlighted, "create")
    query.value = ""
    list.refresh()
    XCTAssertEqual(list.activeDescendant?.key, "apple")
  }

  func testTypeahead() {
    func type(_ labels: [String], _ text: String, from current: String? = nil) -> String? {
      let entries = [ListEntry](labels: labels)
      let link = StateLink<String?>(current)
      let list = Listbox(host: host, .init(items: { entries }, highlight: link, part: { PartRef("p", "option", $0) }))
      for character in text { _ = list.key(KeyPress(character == " " ? .space : .character(String(character)))) }
      return link.get()
    }
    XCTAssertEqual(type(["Fichier", "Éditer"], "e"), "Éditer")
    XCTAssertEqual(type(["Lamp", "Lock", "Note"], "ll"), "Lock")
    XCTAssertEqual(type(["Lamp", "llama", "Lock"], "ll"), "llama")
    XCTAssertEqual(type(["Lamp", "Lock", "Loop", "Note"], "lll"), "Loop")
    XCTAssertEqual(type(["Date", "Delete"], "d", from: "Date"), "Delete")
    XCTAssertEqual(type(["Share", "Show sidebar"], "sha", from: "Share"), "Share")
    XCTAssertEqual(type(["Open", "New tab", "New file"], "new f"), "New file")
    XCTAssertNil(type(["Open file"], " "))
  }

  func testListboxKeysAndPresses() {
    let items = [item("basil"), item("cheese"), item("olive", true), item("onion")]
    func make(_ id: String, _ change: (inout ListboxOptions) -> Void) -> PrimitiveInstance<ListboxOptions, ListboxState, ListboxApi, ListboxSlots> {
      var options = ListboxOptions(items: items)
      change(&options)
      let instance = listbox.make(id: id, host: host, options: options)
      render(instance.part(\.root), items.allItems.map { instance.part(\.item, $0.key) })
      return instance
    }
    let single = make("single") { _ in }
    XCTAssertEqual(host.tabStops(in: nil).map(\.key), ["basil"])
    host.moveTab(backward: false)
    host.key(KeyPress(.down))
    host.key(KeyPress(.down))
    XCTAssertEqual(host.focused?.key, "onion")
    XCTAssertEqual(single.state.selected, ["onion"])
    host.key(KeyPress(.down))
    XCTAssertEqual(single.state.selected, ["basil"])

    let multiple = make("multiple") { $0.isMultiple = true }
    host.moveTab(backward: false)
    host.key(KeyPress(.space))
    host.key(KeyPress(.down, modifiers: .shift))
    host.key(KeyPress(.down, modifiers: .shift))
    host.key(KeyPress(.down, modifiers: .shift))
    XCTAssertEqual(multiple.state.selected, ["basil", "cheese", "onion"])
    host.key(KeyPress(.up, modifiers: .shift))
    XCTAssertEqual(multiple.state.selected, ["basil", "cheese"])
    host.accessibility(.press, on: multiple.part(\.item, "cheese").ref)
    XCTAssertEqual(multiple.state.selected, ["basil"])

    let finder = make("finder") { $0.isMultiple = true; $0.activation = .automatic }
    func click(_ row: Int, _ modifiers: Modifiers = []) {
      let point = CGPoint(x: 5, y: row * 20 + 5)
      host.pointer(PointerInput(.down, at: point, modifiers: modifiers))
      host.pointer(PointerInput(.up, at: point, modifiers: modifiers))
    }
    click(0)
    click(3, .command)
    XCTAssertEqual(finder.state.selected, ["basil", "onion"])
    click(0, .shift)
    XCTAssertEqual(finder.state.selected, ["basil", "cheese", "onion"])
    click(1)
    XCTAssertEqual(finder.state.selected, ["cheese"])
  }

  func testVirtualRowsMeasureWithoutMovingWhatsInView() {
    var offset: CGFloat = 0
    let rows = Virtualizer(host: host, .init(count: { 1000 }, estimate: { _ in 64 }, scroll: { to, _ in offset = to }))
    func scroll(_ to: CGFloat) {
      offset = to
      rows.scrolled(to: to, viewport: 720)
      measure()
    }
    func measure() {
      var seen: Set<Int> = []
      while let next = rows.items.first(where: { !seen.contains($0.index) }) {
        seen.insert(next.index)
        rows.measured(next.index, 100)
      }
    }
    // After a jump the scroller stays where it was put.
    scroll(2500)
    XCTAssertEqual(offset, 2500)
    // Going back up, rows first measured above the fold push it down.
    let shown = rows.items.first { $0.start >= offset }!
    let before = shown.start - offset
    scroll(offset - 200)
    XCTAssertGreaterThan(offset, 2300)
    XCTAssertEqual(rows.frame(of: shown.index)!.start - offset, before + 200)
    // A row scrolled to stays at the top while those above it measure.
    rows.scroll(to: 500, align: .start)
    measure()
    XCTAssertEqual(rows.frame(of: 500)?.start, offset)
    rows.scroll(to: 520, align: .auto)
    XCTAssertEqual(rows.frame(of: 520)!.start + rows.frame(of: 520)!.size, offset + 720)
  }

  func testALogFollowsItsEndUntilScrolledUp() {
    var offset: CGFloat = 0
    let tops = Box(Dictionary(uniqueKeysWithValues: (0..<10).map { ("\($0)", CGFloat($0) * 50) }))
    let log = StickToBottom(rows: .init(
      first: { at in tops.value.filter { $0.value + 50 > at }.min { $0.value < $1.value }?.key }, top: { tops.value[$0] }),
      scroll: { to, _ in offset = to })
    log.laidOut(content: 500, viewport: 100)
    XCTAssertEqual(offset, 400)
    log.wheel(ScrollInput(delta: CGVector(dx: 0, dy: -50), at: .zero))
    log.scrolled(to: 220)
    XCTAssertEqual(log.status, .init(isFollowing: false, isAtBottom: false))
    // Two rows go above and one arrives below: the rows in view stay still.
    tops.value = Dictionary(uniqueKeysWithValues: (2..<11).map { ("\($0)", CGFloat($0 - 2) * 50) })
    log.laidOut(content: 450, viewport: 100)
    XCTAssertEqual(offset, 120)
    XCTAssertTrue(log.status.hasUnseen)
    log.scrollToBottom()
    XCTAssertEqual(offset, 350)
    log.scrolled(to: offset)
    XCTAssertEqual(log.status, .init(isFollowing: true))
  }

  func testAPickerSettlesOnTheNearestEnabledOption() {
    XCTAssertEqual(ScrollPicker.position(among: [20, 60, 100, 140], at: 70), 1.25)
    XCTAssertEqual(ScrollPicker.position(among: [20, 60, 100, 140], at: 160), 3.5)
    XCTAssertEqual(ScrollPicker.nearestEnabled(to: 2.2, count: 5) { $0 == 2 }, 3)
    XCTAssertEqual(ScrollPicker.nearestEnabled(to: 1.8, count: 5) { $0 == 2 }, 1)

    var picked: [Int] = []
    var offset: CGFloat = 0
    let picker = ScrollPicker(host: host, selected: 1, .init(scroll: { to, _ in offset = to }, onSelect: { index, _ in picked.append(index) }))
    picker.laidOut(centers: [90, 126, 162], viewport: 180, content: 252)
    XCTAssertEqual(offset, 36)
    XCTAssertEqual(picked, [])
    picker.scrolled(to: 60)
    XCTAssertEqual(picked, [2])
    host.advance(by: 0.12)
    XCTAssertEqual(offset, 72)
    // A quick flick back coasts to the first option.
    let list = CGRect(x: 0, y: 0, width: 50, height: 180)
    picker.scrolled(to: 72)
    _ = picker.pointer(PointerInput(.down, at: CGPoint(x: 5, y: 50)), list: list)
    for step in 1...5 { _ = picker.pointer(PointerInput(.move, at: CGPoint(x: 5, y: 50 + step * 4), time: Double(step) * 0.008), list: list) }
    _ = picker.pointer(PointerInput(.up, at: CGPoint(x: 5, y: 70), time: 0.045), list: list)
    XCTAssertEqual(picked.last, 0)
    XCTAssertEqual(offset, 0)
  }

  func testTreeData() {
    XCTAssertEqual(treeFromPaths(["README.md", "src/index.ts", "src/lib/util.ts", "docs/", "src/app.ts", "README.md"]), [
      TreeItem("src", children: [
        TreeItem("src/lib", label: "lib", children: [TreeItem("src/lib/util.ts", label: "util.ts")]),
        TreeItem("src/index.ts", label: "index.ts"), TreeItem("src/app.ts", label: "app.ts"),
      ]),
      TreeItem("docs", children: []), TreeItem("README.md"),
    ])
    let tree = TreeCollection([
      TreeItem("fruit", children: [
        TreeItem("apple"), TreeItem("berries", children: [TreeItem("straw"), TreeItem("blue")]), TreeItem("lemon"),
      ]),
      TreeItem("veg", children: [TreeItem("carrot")]), TreeItem("nuts", children: []),
    ])
    XCTAssertEqual(tree.visible(expanded: ["berries", "veg"]), ["fruit", "veg", "carrot", "nuts"])
    XCTAssertEqual(tree.position(of: "lemon").index, 3)
    let states = treeCheckedStates(tree, ["straw", "blue", "apple"])
    XCTAssertEqual([states["berries"], states["fruit"], states["lemon"]], [.on, .mixed, nil])
    XCTAssertEqual(toggleTreeChecked(tree, [], "berries", strategy: .branch), ["berries", "straw", "blue"])
    XCTAssertEqual(toggleTreeChecked(tree, ["apple", "berries"], "lemon", strategy: .trunk), ["fruit"])
    XCTAssertEqual(toggleTreeChecked(tree, ["apple", "carrot"], "fruit"), ["apple", "straw", "blue", "lemon", "carrot"])
    XCTAssertEqual(toggleTreeChecked(tree, ["lemon"], "fruit") { $0 != "berries" && $0 != "lemon" }, ["apple", "lemon"])
    XCTAssertEqual(toggleTreeChecked(tree, ["apple", "straw", "blue"], "fruit") { $0 != "lemon" }, [])
  }

  func testTreeKeys() async throws {
    var options = TreeOptions(items: [
      TreeItem("src", children: [TreeItem("index.ts"), TreeItem("lib", children: [TreeItem("util.ts")])]),
      TreeItem("docs", children: [TreeItem("guide.md")]), TreeItem("README.md"),
    ])
    options.mode = .multiple
    let instance = tree.make(id: "t", host: host, options: options)
    let api = instance.api
    func show(_ count: Int = .max) { render(instance.part(\.root), api.rows.prefix(count).map { instance.part(\.item, $0.id) }) }
    func press(_ key: Key, _ modifiers: Modifiers = []) { host.key(KeyPress(key, modifiers: modifiers)); show() }
    show()
    host.moveTab(backward: false)
    press(.character("*"))
    XCTAssertEqual(instance.state.expanded, ["src", "docs"])
    api.collapseAll()
    press(.right, .option)
    XCTAssertEqual(instance.state.expanded, ["src", "lib"])
    press(.right)
    XCTAssertEqual(host.focused?.key, "index.ts")
    press(.down, .shift)
    XCTAssertEqual(instance.state.selected, ["index.ts", "lib"])
    press(.character("u"))
    XCTAssertEqual(host.focused?.key, "util.ts")
    // Closing what's around the focused item moves focus to the outermost closed branch.
    api.collapseAll()
    show()
    XCTAssertEqual(host.focused?.key, "src")
    host.layoutDirection = .rightToLeft
    press(.left)
    XCTAssertEqual(instance.state.expanded, ["src"])
    host.layoutDirection = .leftToRight

    // A row that isn't rendered takes focus once it is, and the tree holds it until then.
    show(1)
    host.key(KeyPress(.end))
    host.commit([ComponentNode(part: instance.part(\.root), frame: .zero)])
    XCTAssertEqual(host.focused?.slot, "root")
    show()
    XCTAssertEqual(host.focused?.key, "README.md")

    // Children load as their branch first opens, and Right again steps into it.
    options.items.append(TreeItem("remote", children: []))
    options.loadChildren = { [options] key in
      await Task.yield()
      var loaded = options
      loaded.items[3].children = [TreeItem("child")]
      instance.setOptions(loaded)
    }
    instance.setOptions(options)
    show()
    press(.down)
    press(.right)
    XCTAssertEqual(instance.state.loading, ["remote"])
    press(.right)
    for _ in 0..<1000 where !instance.state.loading.isEmpty { await Task.yield() }
    show()
    XCTAssertEqual(instance.state.expanded, ["src", "remote"])
    XCTAssertEqual(host.focused?.key, "child")
  }

  func testEditingReturnsFocusToWhereItStarted() {
    let list = listbox.make(id: "l", host: host, options: ListboxOptions(items: [item("a"), item("b")]))
    render(list.part(\.root), [list.part(\.item, "a"), list.part(\.item, "b")])
    host.moveTab(backward: false)
    var saved: [String] = []
    let edit = InlineEdit(host: host, editing: StateLink(nil), value: { $0 }, commit: { _, text, _, _ in
      saved.append(text)
      return text != "bad"
    })
    XCTAssertTrue(edit.key(KeyPress(.character("x")), on: "a"))
    XCTAssertEqual([edit.text, edit.editing], ["x", "a"])
    // The second row stands in for the field.
    let cleanup = edit.bind(list.part(\.item, "b").ref)
    edit.text = "bad"
    XCTAssertTrue(edit.fieldKey(KeyPress(.enter)))
    XCTAssertEqual(edit.editing, "a")
    edit.text = "good"
    XCTAssertTrue(edit.fieldKey(KeyPress(.tab)))
    XCTAssertNil(edit.editing)
    XCTAssertEqual(saved, ["bad", "good"])
    XCTAssertEqual(host.focused?.key, "a")
    cleanup()
  }
}
