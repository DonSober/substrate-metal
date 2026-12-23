import CoreGraphics
import XCTest
@testable import ZeroKitUI

/// UI SDK's rules for menus and pickers that would go wrong without anyone noticing at first.
/// Expected values come from its own source and tests at 8485a13.
@MainActor final class MenuTests: XCTestCase {
  /// Commits what `nodes` returns after anything that could change it, as an adapter would.
  @MainActor private final class Screen {
    let host = UIRuntime(viewport: CGRect(x: 0, y: 0, width: 1000, height: 800))
    var nodes: () -> [ComponentNode] = { [] }
    func render() {
      for _ in 0..<3 {
        host.commit(nodes())
        host.advance(by: 0)
      }
    }
    func advance(_ seconds: Double) {
      host.advance(by: seconds)
      render()
    }
    func pointer(_ phase: PointerInput.Phase, _ point: CGPoint, button: Int = 0) {
      host.pointer(PointerInput(phase, at: point, button: button, time: host.now))
      render()
    }
    func move(_ ref: PartRef) { pointer(.move, center(ref)) }
    func click(_ ref: PartRef) {
      pointer(.down, center(ref))
      pointer(.up, center(ref))
    }
    func center(_ ref: PartRef) -> CGPoint {
      guard let frame = host.frame(of: ref) else {
        XCTFail("\(ref) isn't on screen")
        return .zero
      }
      return CGPoint(x: frame.midX, y: frame.midY)
    }
    func keys(_ keys: Key..., modifiers: Modifiers = []) {
      for key in keys {
        host.key(KeyPress(key, modifiers: modifiers, time: host.now))
        render()
      }
    }
    func wait(until done: () -> Bool) async {
      for _ in 0..<1000 where !done() { await Task.yield() }
      render()
    }
  }

  private func node(_ part: AnyPart, _ frame: CGRect, z: Int = 0, _ children: [ComponentNode] = []) -> ComponentNode {
    ComponentNode(part: part, frame: frame, z: z, children: children.filter(\.part.isPresent))
  }

  /// Every mounted menu, 120 wide, with its items 20 high and 4 above the first. Submenus are
  /// siblings of the menu they opened from, as the adapter draws them.
  private func menus<Options, Api: MenuTreeApi, Slots>(
    _ instance: PrimitiveInstance<Options, MenuState, Api, Slots>, _ content: KeyPath<Slots, Slot<MenuState, Api, Void>>,
    _ item: KeyPath<Slots, Slot<MenuState, Api, Void>>
  ) -> [ComponentNode] {
    instance.api.mounted.enumerated().map { depth, menu in
      let keys = instance.api.tree.itemKeys(in: menu)
      let size = CGSize(width: 120, height: CGFloat(keys.count) * 20 + 8)
      let frame = instance.api.position(of: menu, for: size, inset: 4)?.frame ?? .zero
      return node(instance.part(content, menu), frame, z: depth + 1, keys.enumerated().map { index, key in
        node(instance.part(item, key), CGRect(x: frame.minX, y: frame.minY + 4 + CGFloat(index) * 20, width: 120, height: 20), z: depth + 1)
      })
    }
  }

  private let fileEntries: [MenuEntry] = [
    .item(MenuItem("new", label: "New")),
    .submenu(MenuSubmenu("share", label: "Share", [
      .item(MenuItem("email", label: "Email")),
      .submenu(MenuSubmenu("social", label: "Social", [.item(MenuItem("mastodon", label: "Mastodon"))])),
      .item(MenuItem("copy", label: "Copy link")),
    ])),
    .item(MenuItem("export", label: "Export", isDisabled: true)),
    .separator,
    .item(MenuItem("quit", label: "Quit")),
  ]

  private func file(_ screen: Screen, _ configure: (inout MenuOptions) -> Void = { _ in }) -> PrimitiveInstance<MenuOptions, MenuState, MenuApi, MenuSlots> {
    let instance = menu.make(id: "m", host: screen.host, options: MenuOptions(fileEntries, configure))
    screen.nodes = { [self] in
      [node(instance.part(\.trigger, "", PopupTriggerProps(label: "File")), CGRect(x: 400, y: 0, width: 80, height: 30))]
        + menus(instance, \.content, \.item)
    }
    screen.render()
    return instance
  }
  private func item(_ key: String) -> PartRef { PartRef("m", "item", key) }
  private let trigger = PartRef("m", "trigger")

  // MARK: Submenus

  func testArrowsGoThroughSubmenusBothWays() {
    for direction in [LayoutDirection.leftToRight, .rightToLeft] {
      let screen = Screen()
      screen.host.layoutDirection = direction
      let (into, out): (Key, Key) = direction == .leftToRight ? (.right, .left) : (.left, .right)
      let menu = file(screen)
      screen.host.focus(trigger)
      screen.keys(.down)
      XCTAssertEqual(screen.host.focused, item("new"))
      // The way out does nothing at the root, nor the way in on an item without a submenu.
      screen.keys(out, into)
      XCTAssertEqual(menu.api.mounted, [""])
      screen.keys(.down, into, .down, into)
      XCTAssertEqual(screen.host.focused, item("mastodon"))
      XCTAssertEqual(menu.api.mounted, ["", "share", "social"])
      // Its first item lines up with the item it opened from, on the side the reading goes to.
      let (share, email) = (screen.host.frame(of: item("share"))!, screen.host.frame(of: item("email"))!)
      XCTAssertEqual(email.minY, share.minY)
      XCTAssertEqual(email.minX, direction == .leftToRight ? share.maxX : share.minX - 120)
      screen.keys(out)
      XCTAssertEqual(screen.host.focused, item("social"))
      XCTAssertEqual(menu.api.mounted, ["", "share"])
      screen.keys(.escape)
      XCTAssertEqual(screen.host.focused, item("share"))
      XCTAssertTrue(menu.api.isOpen)
      screen.keys(.escape)
      XCTAssertEqual(screen.host.focused, trigger)
      XCTAssertFalse(menu.api.isOpen)
    }
  }

  func testChoosingInASubmenuClosesTheWholeChain() {
    let screen = Screen()
    var reasons: [ChangeReason] = []
    var ran: [String] = []
    let menu = file(screen) {
      $0.popup.open = Control(initial: false, onChange: { _, details in reasons.append(details.reason) })
      $0.onAction = { key, _ in ran.append(key) }
    }
    screen.host.focus(trigger)
    screen.keys(.enter, .down, .enter, .down, .right, .enter)
    XCTAssertEqual(ran, ["mastodon"])
    XCTAssertEqual(menu.api.mounted, [])
    XCTAssertEqual(menu.state.highlighted, [:])
    XCTAssertEqual(reasons, [.triggerPress, .itemPress])
    XCTAssertEqual(screen.host.focused, trigger)

    // Tab from a submenu closes it all too, and goes on from the trigger. A disabled item stays put.
    screen.keys(.up)
    XCTAssertEqual(screen.host.focused, item("quit"))
    screen.keys(.up, .enter)
    XCTAssertEqual(screen.host.focused, item("export"))
    XCTAssertEqual(ran, ["mastodon"])
    screen.keys(.up, .right, .tab)
    XCTAssertEqual(menu.api.mounted, [])
    XCTAssertEqual(reasons.last, .focusOut)
    XCTAssertEqual(screen.host.focused, trigger)
  }

  func testThePointerCrossesItemsOnItsWayToASubmenu() {
    let screen = Screen()
    let menu = file(screen)
    screen.click(trigger)
    XCTAssertEqual(screen.host.focused, PartRef("m", "content"))
    screen.move(item("share"))
    screen.advance(0.09)
    XCTAssertEqual(menu.api.mounted, [""])
    screen.advance(0.02)
    XCTAssertEqual(menu.api.mounted, ["", "share"])
    // Hover leaves focus on the item it opened from.
    XCTAssertEqual(screen.host.focused, item("share"))

    // Down and across, over Export, toward the submenu's last item.
    let share = screen.host.frame(of: item("share"))!
    screen.pointer(.move, CGPoint(x: share.minX + 100, y: share.maxY - 1))
    screen.pointer(.move, CGPoint(x: share.minX + 106, y: share.maxY + 3))
    XCTAssertTrue(menu.api.isHighlighted("share"))
    screen.move(item("copy"))
    XCTAssertEqual(menu.api.mounted, ["", "share"])
    XCTAssertTrue(menu.api.isHighlighted("share"))
    XCTAssertEqual(screen.host.focused, item("copy"))

    // Straight down isn't on the way there.
    screen.move(item("share"))
    screen.pointer(.move, CGPoint(x: share.midX, y: share.maxY + 1))
    screen.move(item("quit"))
    XCTAssertEqual(menu.api.mounted, [""])
    XCTAssertEqual(screen.host.focused, item("quit"))

    // Resting on the way counts as arriving.
    screen.move(item("share"))
    screen.advance(0.2)
    screen.pointer(.move, CGPoint(x: share.minX + 100, y: share.maxY - 1))
    screen.pointer(.move, CGPoint(x: share.minX + 106, y: share.maxY + 3))
    XCTAssertEqual(menu.api.mounted, ["", "share"])
    screen.advance(0.1)
    XCTAssertEqual(menu.api.mounted, [""])
    XCTAssertTrue(menu.api.isHighlighted("export"))

    // Escape with focus still on the item hover opened a submenu from closes only that.
    screen.move(item("share"))
    screen.advance(0.2)
    screen.keys(.escape)
    XCTAssertEqual(menu.api.mounted, [""])
    XCTAssertEqual(screen.host.focused, item("share"))
    // Leaving clears the highlight, and the menu itself keeps the keyboard.
    screen.pointer(.move, CGPoint(x: 10, y: 700))
    XCTAssertNil(menu.api.tree.highlighted())
    XCTAssertEqual(screen.host.focused, PartRef("m", "content"))
  }

  func testAnOutsidePressClosesTheChainAndGivesFocusBack() {
    let screen = Screen()
    let menu = file(screen)
    screen.host.focus(trigger)
    screen.keys(.down, .down, .right)
    // Back in the parent isn't outside.
    screen.click(item("new"))
    XCTAssertFalse(menu.api.isOpen)
    XCTAssertEqual(screen.host.focused, trigger)
    screen.keys(.down, .down, .right)
    XCTAssertEqual(screen.host.focused, item("email"))
    screen.pointer(.down, CGPoint(x: 10, y: 700))
    XCTAssertEqual(menu.api.mounted, [])
    XCTAssertEqual(screen.host.focused, trigger)
  }

  func testAPressHeldFromTheTriggerChoosesWhereItEnds() {
    let screen = Screen()
    var ran: [String] = []
    let menu = file(screen) { $0.onAction = { key, _ in ran.append(key) } }
    // Too quick to be a drag.
    screen.pointer(.down, screen.center(trigger))
    XCTAssertTrue(menu.api.isOpen)
    screen.pointer(.move, screen.center(item("quit")))
    screen.pointer(.up, screen.center(item("quit")))
    XCTAssertEqual(ran, [])
    XCTAssertTrue(menu.api.isOpen)
    screen.click(trigger)
    XCTAssertFalse(menu.api.isOpen)

    screen.pointer(.down, screen.center(trigger))
    screen.move(item("share"))
    screen.advance(0.2)
    XCTAssertEqual(menu.api.mounted, ["", "share"])
    screen.pointer(.move, CGPoint(x: screen.host.frame(of: item("email"))!.minX + 5, y: screen.center(item("email")).y))
    XCTAssertTrue(menu.api.isHighlighted("email"))
    screen.pointer(.up, screen.center(item("email")))
    XCTAssertEqual(ran, ["email"])
    XCTAssertEqual(menu.api.mounted, [])

    screen.pointer(.down, screen.center(trigger))
    screen.advance(0.3)
    screen.pointer(.up, CGPoint(x: 10, y: 700))
    XCTAssertFalse(menu.api.isOpen)
    XCTAssertEqual(screen.host.focused, trigger)
  }

  // MARK: Items

  func testItemsKeepTheirStateAndAnActionKeepsTheMenuOpen() async {
    struct Offline: Error {}
    let screen = Screen()
    var heard: [String] = []
    var fails = true
    let theme = MenuRadioGroup("theme", value: Control(initial: "light"), items: [ListItem("light"), ListItem("dark")])
    let view = menu.make(id: "m", host: screen.host, options: MenuOptions([
      .checkbox(MenuCheckbox("ruler", label: "Ruler", checked: Control(initial: true))),
      .radioGroup(theme),
      .item(MenuItem("sync", label: "Sync") { selection in
        selection.run { if fails { throw Offline() } }
      }),
      .item(MenuItem("stay", label: "Stay") { $0.cancel() }),
    ]) {
      $0.onCheckedChange = { key, isOn, details in
        heard.append("\(key) \(isOn)")
        if heard.count == 2 { details.cancel() }
      }
      $0.onValueChange = { group, value, _ in heard.append("\(group) \(value)") }
      $0.onAction = { key, _ in heard.append(key) }
    })
    screen.nodes = { [self] in
      [node(view.part(\.trigger, "", PopupTriggerProps()), CGRect(x: 0, y: 0, width: 80, height: 30))] + menus(view, \.content, \.item)
    }
    screen.render()
    screen.click(trigger)
    screen.click(item("ruler"))
    XCTAssertFalse(view.api.isChecked("ruler"))
    screen.click(item("ruler"))
    XCTAssertFalse(view.api.isChecked("ruler"))
    screen.click(item(theme.itemKey("dark")))
    screen.click(item(theme.itemKey("dark")))
    XCTAssertEqual(screen.host.part(item("theme.dark"))?.semantics.checked, .on)
    XCTAssertEqual(screen.host.part(item("theme.light"))?.semantics.checked, .off)
    screen.click(item("stay"))
    XCTAssertEqual(heard, ["ruler false", "ruler true", "theme dark"])
    XCTAssertTrue(view.api.isOpen)

    screen.click(item("sync"))
    screen.click(item("sync"))
    XCTAssertTrue(view.api.isPending("sync"))
    await screen.wait { !view.api.isPending("sync") }
    XCTAssertNotNil(view.api.failure("sync"))
    XCTAssertTrue(view.api.isOpen)
    fails = false
    screen.click(item("sync"))
    XCTAssertNil(view.api.failure("sync"))
    // One that ends after the menu closed leaves it open once it's open again.
    screen.click(trigger)
    screen.click(trigger)
    await screen.wait { !view.api.isPending("sync") }
    XCTAssertTrue(view.api.isOpen)
    screen.click(item("sync"))
    await screen.wait { !view.api.isOpen }
    XCTAssertFalse(view.api.isOpen)
    XCTAssertEqual(heard.filter { $0 == "sync" }.count, 3)
  }

  // MARK: Context menu and menubar

  func testAContextMenuOpensAtThePointerAndMoves() {
    let screen = Screen()
    let options = MenuOptions(entries: { row in [.item(MenuItem("delete", label: "Delete \(row.map { "\($0)" } ?? "")"))] })
    let context = contextMenu.make(id: "m", host: screen.host, options: options)
    let buttons = ["one", "two"].map { button.make(id: $0, host: screen.host, options: ButtonOptions(.run { _ in })) }
    screen.nodes = { [self] in
      buttons.enumerated().map { index, button in
        let frame = CGRect(x: 0, y: CGFloat(index) * 100, width: 300, height: 100)
        return node(context.part(\.area, button.id, ContextMenuAreaProps(payload: button.id)), frame, [
          node(button.part(\.root), frame.insetBy(dx: 20, dy: 20)),
        ])
      } + menus(context, \.content, \.item)
    }
    screen.render()
    screen.pointer(.down, CGPoint(x: 100, y: 50), button: 1)
    screen.pointer(.up, CGPoint(x: 100, y: 50), button: 1)
    XCTAssertEqual(screen.host.frame(of: PartRef("m", "content"))?.origin, CGPoint(x: 100, y: 50))
    XCTAssertEqual(screen.host.part(item("delete"))?.semantics.label, "Delete one")
    // Another secondary press moves it. A primary one only closes it, and focus goes back.
    screen.pointer(.down, CGPoint(x: 250, y: 150), button: 1)
    screen.pointer(.up, CGPoint(x: 250, y: 150), button: 1)
    XCTAssertEqual(screen.host.frame(of: PartRef("m", "content"))?.origin, CGPoint(x: 250, y: 150))
    XCTAssertEqual(screen.host.part(item("delete"))?.semantics.label, "Delete two")
    XCTAssertEqual(screen.host.focused, PartRef("m", "content"))
    screen.pointer(.down, CGPoint(x: 100, y: 50))
    XCTAssertFalse(context.api.isOpen)
    XCTAssertEqual(screen.host.focused, PartRef("two", "root"))

    screen.host.accessibility(.showMenu, on: PartRef("m", "area", "two"))
    screen.render()
    XCTAssertEqual(screen.host.focused, item("delete"))
    screen.keys(.escape)
    XCTAssertEqual(screen.host.focused, PartRef("two", "root"))
  }

  func testAMenubarSwitchesWhileOpen() {
    let screen = Screen()
    var ran: [String] = []
    var opens: [Bool] = []
    let bar = menubar.make(id: "m", host: screen.host, options: MenubarOptions([
      MenubarMenu("file", label: "File", fileEntries),
      MenubarMenu("edit", label: "Edit", [.item(MenuItem("undo")), .item(MenuItem("redo"))]),
      MenubarMenu("view", label: "View", isDisabled: true, []),
      MenubarMenu("help", label: "Help", [.item(MenuItem("about"))]),
    ], popup: PopupOptions(open: Control(initial: false, onChange: { isOpen, _ in opens.append(isOpen) }))) {
      $0.onAction = { key, _ in ran.append(key) }
    })
    func trigger(_ key: String) -> PartRef { PartRef("m", "trigger", key) }
    screen.nodes = { [self] in
      [node(bar.part(\.root), CGRect(x: 0, y: 0, width: 400, height: 30), bar.options.menus.enumerated().map { index, menu in
        node(bar.part(\.trigger, menu.key), CGRect(x: CGFloat(index) * 80, y: 0, width: 80, height: 30))
      })] + menus(bar, \.content, \.item)
    }
    screen.render()
    XCTAssertEqual(screen.host.tabStops(in: nil), [trigger("file")])
    // Pointing opens nothing until a menu is open.
    screen.move(trigger("edit"))
    XCTAssertNil(bar.api.openMenu)

    screen.host.focus(trigger("file"))
    screen.keys(.right)
    XCTAssertEqual(screen.host.focused, trigger("edit"))
    screen.keys(.left, .down, .right)
    XCTAssertEqual(bar.api.openMenu, "edit")
    XCTAssertEqual(screen.host.focused, item("undo"))
    XCTAssertEqual(screen.host.frame(of: PartRef("m", "content"))?.minX, 80)
    // Back, into the submenu, and on from there. An item with a submenu takes Right itself.
    screen.keys(.left, .down, .right, .right)
    XCTAssertEqual(screen.host.focused, item("undo"))
    XCTAssertEqual(bar.api.mounted, [""])
    // A disabled menu's trigger takes focus, and the menus close.
    screen.keys(.right)
    XCTAssertNil(bar.api.openMenu)
    XCTAssertEqual(screen.host.focused, trigger("view"))
    XCTAssertEqual(opens, [true, false])

    screen.click(trigger("file"))
    // Sideways, so not on the way into the open one.
    screen.pointer(.move, CGPoint(x: 81, y: 15))
    XCTAssertEqual(bar.api.openMenu, "file")
    screen.pointer(.move, CGPoint(x: 90, y: 15))
    XCTAssertEqual(bar.api.openMenu, "edit")
    // The press that follows hover keeps it open.
    screen.click(trigger("edit"))
    XCTAssertEqual(bar.api.openMenu, "edit")
    screen.keys(.escape)
    XCTAssertEqual(screen.host.focused, trigger("edit"))

    // Held down across the bar and into the last menu.
    screen.pointer(.down, screen.center(trigger("file")))
    screen.pointer(.move, CGPoint(x: 290, y: 15))
    screen.pointer(.move, CGPoint(x: 300, y: 15))
    XCTAssertEqual(bar.api.openMenu, "help")
    screen.pointer(.move, CGPoint(x: 300, y: 28))
    screen.advance(0.2)
    screen.move(item("about"))
    screen.pointer(.up, screen.center(item("about")))
    XCTAssertEqual(ran, ["about"])
    XCTAssertNil(bar.api.openMenu)
    XCTAssertEqual(screen.host.focused, trigger("help"))
  }

  // MARK: Select

  private let fruit: [ListEntry] = [
    .item(ListItem("apple", label: "Apple")), .item(ListItem("banana", label: "Banana", isDisabled: true)),
    .item(ListItem("blueberry", label: "Blueberry")), .item(ListItem("cherry", label: "Cherry")),
  ]

  /// A list of options 20 high, under what it's opened from.
  private func list<Options, State: PopupStateProviding, Api: PickerPopupApi, Slots>(
    _ instance: PrimitiveInstance<Options, State, Api, Slots>, _ content: KeyPath<Slots, Slot<State, Api, Void>>,
    _ item: KeyPath<Slots, Slot<State, Api, Void>>, top: [ComponentNode] = [], z: Int = 5
  ) -> ComponentNode {
    let keys = instance.api.listbox.visibleKeys
    let frame = instance.api.position(for: CGSize(width: 200, height: CGFloat(keys.count) * 20 + 30))?.frame ?? .zero
    return node(instance.part(content), frame, z: z, top + keys.enumerated().map { index, key in
      node(instance.part(item, key), CGRect(x: frame.minX, y: frame.minY + 30 + CGFloat(index) * 20, width: 200, height: 20), z: z)
    })
  }

  func testSelectInAModalDialog() {
    let screen = Screen()
    var reasons: [ChangeReason] = []
    let box = dialog.make(id: "d", host: screen.host, options: DialogOptions(popup: PopupOptions(open: Control(initial: true))))
    let select = select.make(id: "s", host: screen.host, options: SelectOptions(fruit, value: Control(initial: ["blueberry"])) {
      $0.popup.open.onChange = { reasons.append($1.reason) }
    })
    let (trigger, content) = (PartRef("s", "trigger"), PartRef("d", "content"))
    screen.nodes = { [self] in
      // The list is drawn beside the dialog, not in it.
      [node(box.part(\.content), CGRect(x: 100, y: 100, width: 400, height: 300), z: 1, [
        node(select.part(\.trigger, "", PopupTriggerProps(label: "Fruit")), CGRect(x: 120, y: 120, width: 200, height: 30), z: 1),
        node(box.part(\.close, "", DialogCloseProps()), CGRect(x: 120, y: 360, width: 80, height: 30), z: 1),
      ]), list(select, \.content, \.item)].filter { $0.part.isPresent }
    }
    screen.render()
    XCTAssertEqual(screen.host.focused, trigger)

    // Focus stays on the trigger, which names the option that's current: the chosen one at first.
    screen.keys(.down)
    XCTAssertTrue(select.api.isOpen)
    XCTAssertEqual(screen.host.focused, trigger)
    XCTAssertEqual(screen.host.part(trigger)?.semantics.activeDescendant, PartRef("s", "item", "blueberry"))
    // Escape closes the list and leaves the dialog.
    screen.keys(.escape)
    XCTAssertFalse(select.api.isOpen)
    XCTAssertTrue(box.api.isOpen)
    XCTAssertEqual(screen.host.focused, trigger)

    // Up steps over the disabled one.
    screen.keys(.enter, .up, .enter)
    XCTAssertEqual(select.api.value, ["apple"])
    XCTAssertFalse(select.api.isOpen)

    // The list is outside the dialog's content, and still takes presses. A press beside both only closes the list.
    screen.click(trigger)
    XCTAssertTrue(select.api.isOpen)
    screen.click(PartRef("s", "item", "cherry"))
    XCTAssertEqual(select.api.value, ["cherry"])
    XCTAssertEqual(screen.host.focused, trigger)
    screen.click(trigger)
    screen.pointer(.down, CGPoint(x: 900, y: 700))
    screen.pointer(.up, CGPoint(x: 900, y: 700))
    XCTAssertFalse(select.api.isOpen)
    XCTAssertTrue(box.api.isOpen)

    // Tab closes it and moves on inside the dialog.
    screen.keys(.space, .tab)
    XCTAssertEqual(screen.host.focused, PartRef("d", "close"))
    XCTAssertTrue(screen.host.isInside(PartRef("d", "close"), content))
    screen.keys(.escape)
    XCTAssertFalse(box.api.isOpen)
    XCTAssertEqual(reasons, [
      .triggerPress, .escapeKey, .triggerPress, .itemPress, .triggerPress, .itemPress, .triggerPress, .outsidePress,
      .triggerPress, .focusOut,
    ])
  }

  func testSelectTypingDraggingAndSearching() {
    let screen = Screen()
    var changes: [String] = []
    let select = select.make(id: "s", host: screen.host, options: SelectOptions(fruit, value: Control(initial: [], onChange: {
      changes.append("\($0.joined()) \($1.reason.rawValue)")
    })))
    var isSearchable = false
    let trigger = PartRef("s", "trigger")
    screen.nodes = { [self] in
      let field = isSearchable ? [node(select.part(\.input), CGRect(x: 100, y: 45, width: 200, height: 20), z: 5)] : []
      return [node(select.part(\.trigger, "", PopupTriggerProps()), CGRect(x: 100, y: 0, width: 200, height: 30)),
              list(select, \.content, \.item, top: field)].filter { $0.part.isPresent }
    }
    screen.render()
    // Typing on the closed one chooses, past the disabled Banana.
    screen.host.focus(trigger)
    screen.keys(.character("b"))
    XCTAssertFalse(select.api.isOpen)
    // Held from the trigger to an option and let go there.
    screen.advance(1)
    screen.pointer(.down, screen.center(trigger))
    XCTAssertTrue(select.api.isOpen)
    screen.pointer(.move, screen.center(PartRef("s", "item", "cherry")))
    XCTAssertEqual(select.state.highlighted, "cherry")
    screen.pointer(.up, screen.center(PartRef("s", "item", "cherry")))
    XCTAssertFalse(select.api.isOpen)
    XCTAssertEqual(changes, ["blueberry list-navigation", "cherry item-press"])

    // With a search field focus goes there, and what matches first is current.
    isSearchable = true
    screen.keys(.down)
    XCTAssertEqual(screen.host.focused, PartRef("s", "input"))
    select.api.setText("BLÜ")
    screen.render()
    XCTAssertEqual(select.api.listbox.visibleKeys, ["blueberry"])
    XCTAssertEqual(select.api.segments(for: "blueberry"), [MatchSegment("Blu", isMatch: true), MatchSegment("eberry", isMatch: false)])
    screen.keys(.enter)
    XCTAssertEqual(select.api.value, ["blueberry"])
    XCTAssertEqual(screen.host.focused, trigger)
    XCTAssertEqual(select.api.query, "")
  }

  // MARK: Combobox

  private let field = PartRef("c", "input")

  private func box(_ screen: Screen, chips: Bool = false, _ options: ComboboxOptions) -> PrimitiveInstance<ComboboxOptions, ComboboxState, ComboboxApi, ComboboxSlots> {
    let instance = combobox.make(id: "c", host: screen.host, options: options)
    screen.nodes = { [self] in
      let input = node(instance.part(\.input), CGRect(x: 600, y: 0, width: 200, height: 30))
      let chosen = instance.api.value.enumerated().map { index, key in
        let x = 100 + CGFloat(index) * 100
        return node(instance.part(\.chip, key), CGRect(x: x, y: 0, width: 90, height: 30), [
          node(instance.part(\.chipRemove, key), CGRect(x: x + 70, y: 5, width: 20, height: 20)),
        ])
      }
      let control = chips ? node(instance.part(\.chips), CGRect(x: 100, y: 0, width: 700, height: 30), chosen + [input]) : input
      return [control, list(instance, \.content, \.item)].filter { $0.part.isPresent }
    }
    screen.render()
    return instance
  }

  func testComboboxFiltersAndPutsItsTextBack() {
    let screen = Screen()
    var changes: [String] = []
    let box = box(screen, ComboboxOptions(fruit, value: Control(initial: ["cherry"], onChange: {
      changes.append("\($0.joined()) \($1.reason.rawValue)")
    })) { $0.autoHighlight = .typing })
    // The value's label shows, and filters nothing.
    XCTAssertEqual(box.api.text, "Cherry")
    screen.host.focus(field)
    screen.keys(.down)
    XCTAssertEqual(box.api.listbox.visibleKeys.count, 4)
    XCTAssertEqual(screen.host.part(field)?.semantics.activeDescendant, PartRef("c", "item", "apple"))
    XCTAssertEqual(screen.host.focused, field)
    screen.keys(.escape)

    // Deleting the text empties the value, and Escape brings both back.
    box.api.setText("")
    screen.render()
    XCTAssertTrue(box.api.isOpen)
    XCTAssertEqual(box.api.value, [])
    screen.keys(.escape)
    XCTAssertEqual(box.api.value, ["cherry"])
    XCTAssertEqual(box.api.text, "Cherry")

    // Typing highlights the best match, which Enter chooses.
    box.api.setText("bl")
    screen.render()
    XCTAssertEqual(box.api.listbox.visibleKeys, ["blueberry"])
    screen.keys(.enter)
    XCTAssertEqual(box.api.text, "Blueberry")
    XCTAssertFalse(box.api.isOpen)
    // A press on an option leaves focus in the field.
    screen.click(field)
    screen.click(PartRef("c", "item", "apple"))
    XCTAssertEqual(screen.host.focused, field)
    XCTAssertEqual(box.api.text, "Apple")
    // Text nobody chose goes as focus does.
    box.api.setText("zzz")
    screen.render()
    XCTAssertTrue(box.api.isEmpty)
    screen.host.focus(nil)
    screen.render()
    XCTAssertFalse(box.api.isOpen)
    XCTAssertEqual(box.api.text, "Apple")
    // A value from outside shows its label.
    box.api.setValue(["cherry"])
    XCTAssertEqual(box.api.text, "Cherry")
    XCTAssertEqual(changes, [" input-change", "cherry escape-key", "blueberry item-press", "apple item-press", "cherry imperative"])
  }

  func testComboboxWithChipsAndFreeText() async {
    let screen = Screen()
    var announced: [String] = []
    screen.host.onAnnounce = { message, _ in announced.append(message) }
    let box = box(screen, chips: true, ComboboxOptions(fruit, value: Control(initial: ["apple"])) {
      $0.isMultiple = true
      $0.maxSelected = 2
      $0.allowsCustomValue = true
    })
    func chip(_ key: String) -> PartRef { PartRef("c", "chip", key) }
    screen.host.focus(field)
    // The chosen one is found by its name, whatever its case, and the list stays open.
    box.api.setText("CHERRY")
    screen.render()
    screen.keys(.enter)
    XCTAssertEqual(box.api.value, ["apple", "cherry"])
    XCTAssertTrue(box.api.isOpen)
    XCTAssertEqual(box.api.text, "")
    // Full: the rest can be reached but not chosen, by name or as free text either.
    XCTAssertFalse(box.api.listbox.canChoose("blueberry"))
    XCTAssertTrue(box.api.listbox.canChoose("cherry"))
    box.api.setText("kiwi")
    screen.keys(.enter)
    XCTAssertEqual(box.api.value, ["apple", "cherry"])

    // Backspace in the empty field takes the last one, and the arrow goes to the chips.
    screen.keys(.backspace)
    XCTAssertEqual(box.api.value, ["apple"])
    box.api.setText("kiwi")
    screen.keys(.enter)
    XCTAssertEqual(box.api.value, ["apple", "kiwi"])
    screen.keys(.left)
    XCTAssertEqual(screen.host.focused, chip("kiwi"))
    screen.keys(.left, .delete)
    XCTAssertEqual(box.api.value, ["kiwi"])
    XCTAssertEqual(screen.host.focused, chip("kiwi"))
    screen.click(PartRef("c", "chipRemove", "kiwi"))
    XCTAssertEqual(box.api.value, [])
    XCTAssertEqual(screen.host.focused, field)
    XCTAssertEqual(announced, ["Cherry removed", "Apple removed", "kiwi removed"])
  }

  /// Everything around the field in a dialog takes focus from it when pressed, the dialog itself too.
  func testComboboxPressesInADialogKeepFocusInTheField() {
    let screen = Screen()
    var announced: [String] = []
    screen.host.onAnnounce = { message, _ in announced.append(message) }
    var reasons: [ChangeReason] = []
    let around = dialog.make(id: "d", host: screen.host, options: DialogOptions(popup: PopupOptions(open: Control(initial: true))))
    let box = combobox.make(id: "c", host: screen.host, options: ComboboxOptions(fruit) {
      $0.popup.open.onChange = { reasons.append($1.reason) }
    })
    screen.nodes = { [self] in
      [node(around.part(\.content), CGRect(x: 100, y: 100, width: 400, height: 400), z: 1, [
        node(box.part(\.input), CGRect(x: 120, y: 120, width: 200, height: 30), z: 1),
        node(box.part(\.trigger), CGRect(x: 320, y: 120, width: 30, height: 30), z: 1),
        node(box.part(\.clear), CGRect(x: 350, y: 120, width: 30, height: 30), z: 1),
        list(box, \.content, \.item, z: 2),
      ])].filter { $0.part.isPresent }
    }
    screen.render()
    let trigger = PartRef("c", "trigger")
    screen.click(trigger)
    XCTAssertTrue(box.api.isOpen)
    XCTAssertEqual(screen.host.focused, field)
    screen.click(trigger)
    XCTAssertFalse(box.api.isOpen)
    box.api.setText("e")
    screen.advance(0.4)
    box.api.setText("er")
    screen.advance(0.4)
    XCTAssertEqual(announced, [])
    screen.advance(0.2)
    XCTAssertEqual(announced, ["2 results"])
    screen.click(PartRef("c", "clear"))
    XCTAssertTrue(box.api.isOpen)
    screen.click(PartRef("c", "item", "cherry"))
    XCTAssertEqual(box.api.text, "Cherry")
    XCTAssertEqual(screen.host.focused, field)
    // Escape is the dialog's once the list is closed.
    screen.keys(.escape)
    XCTAssertFalse(around.api.isOpen)
    XCTAssertEqual(reasons, [.triggerPress, .triggerPress, .inputChange, .itemPress])
  }

  func testComboboxMakesOptions() async {
    let screen = Screen()
    var made: [String] = []
    var tries = 0
    var options = ComboboxOptions(fruit)
    options.onCreate = { text in
      tries += 1
      if tries == 1 { throw CancellationError() }
      made.append(text)
    }
    let box = box(screen, options)
    screen.host.focus(field)
    box.api.setText("apple")
    XCTAssertFalse(box.api.showsCreate)
    box.api.setText(" Kiwi ")
    XCTAssertEqual(box.api.listbox.visibleKeys, [PickerKey.create])
    XCTAssertEqual(box.api.listbox.item(PickerKey.create)?.label, "Create “Kiwi”")
    screen.render()
    screen.keys(.enter)
    XCTAssertTrue(box.state.isCreating)
    await screen.wait { !box.state.isCreating }
    XCTAssertNotNil(box.state.createFailure)
    XCTAssertTrue(box.api.isOpen)

    screen.keys(.down, .enter)
    options.items.append(.item(ListItem("kiwi", label: "Kiwi")))
    box.setOptions(options)
    box.api.setValue(["kiwi"])
    await screen.wait { !box.state.isCreating }
    XCTAssertEqual(made, ["Kiwi"])
    XCTAssertFalse(box.api.isOpen)
    XCTAssertEqual(box.api.text, "Kiwi")
  }

  // MARK: Command

  func testCommandInADialog() async {
    let screen = Screen()
    var highlights: [String] = []
    var ran: [String] = []
    var finish: CheckedContinuation<Void, Never>?
    let registry = ShortcutRegistry(host: screen.host)
    let commands: [CommandEntry] = [
      .group(CommandGroup("git", label: "Git", items: [
        CommandItem("pull", label: "Git pull"), CommandItem("stash", label: "Git stash", isDisabled: true),
        CommandItem("push", label: "Git push", shortcut: "mod+p"),
      ])),
      .item(CommandItem("theme", label: "Change theme", page: [
        .item(CommandItem("light", label: "Light")), .item(CommandItem("dark", label: "Dark", shortcut: "mod+d")),
      ])),
    ]
    let box = dialog.make(id: "d", host: screen.host, options: DialogOptions(popup: PopupOptions(open: Control(initial: true))))
    let palette = command.make(id: "p", host: screen.host, options: CommandOptions(commands) {
      $0.highlight = Control(initial: nil, onChange: { highlights.append("\($0 ?? "-") \($1.reason.rawValue)") })
      $0.shortcuts = registry
      $0.onAction = { key, selection in
        ran.append(key)
        if key == "push" { selection.run { await withCheckedContinuation { finish = $0 } } }
      }
    })
    screen.nodes = { [self] in
      let keys = palette.api.listbox.visibleKeys
      let list = CGRect(x: 100, y: 130, width: 400, height: 170)
      return [node(box.part(\.content), CGRect(x: 100, y: 100, width: 400, height: 200), z: 1, [
        node(palette.part(\.root), CGRect(x: 100, y: 100, width: 400, height: 200), z: 1, [
          node(palette.part(\.input), CGRect(x: 100, y: 100, width: 400, height: 30), z: 1),
          node(palette.part(\.list), list, z: 1, keys.enumerated().map { index, key in
            node(palette.part(\.item, key), CGRect(x: 100, y: 130 + CGFloat(index) * 20, width: 400, height: 20), z: 1)
          }),
        ]),
      ])].filter { $0.part.isPresent }
    }
    screen.render()
    let input = PartRef("p", "input")
    XCTAssertEqual(screen.host.focused, input)
    // The first is highlighted from the start, which is no change to report.
    XCTAssertEqual(screen.host.part(input)?.semantics.activeDescendant, PartRef("p", "item", "pull"))
    screen.keys(.down)
    // A word's start beats letters in order, and ranks first.
    palette.api.setText("the")
    screen.render()
    XCTAssertEqual(palette.state.highlighted, "theme")

    // It opens a page with an empty field, and the text is back on the way back.
    screen.keys(.enter)
    XCTAssertEqual(palette.api.listbox.visibleKeys, ["light", "dark"])
    XCTAssertEqual(palette.api.text, "")
    XCTAssertEqual(palette.api.page?.label, "Change theme")
    XCTAssertEqual(ran, [])
    screen.keys(.backspace)
    XCTAssertEqual(palette.api.text, "the")
    XCTAssertEqual(highlights, ["push list-navigation", "theme input-change", "light item-press", "theme back"])

    // Escape empties the text, then leaves a page, then closes the dialog.
    screen.keys(.enter)
    palette.api.setText("da")
    screen.render()
    screen.keys(.escape)
    XCTAssertEqual(palette.api.text, "")
    XCTAssertEqual(palette.state.page, "theme")
    screen.keys(.escape, .escape)
    XCTAssertNil(palette.state.page)
    XCTAssertEqual(palette.api.text, "")
    XCTAssertTrue(box.api.isOpen)

    // A press runs a command and leaves focus in the field. It's pending until it's done.
    screen.click(PartRef("p", "item", "push"))
    XCTAssertEqual(screen.host.focused, input)
    await screen.wait { finish != nil }
    XCTAssertEqual(palette.state.pending, ["push"])
    palette.api.run("push")
    XCTAssertEqual(ran, ["push"])
    finish?.resume()
    await screen.wait { palette.state.pending.isEmpty }
    // A shortcut runs its command wherever that is.
    XCTAssertTrue(registry.key(KeyPress(.character("d"), modifiers: .command)))
    XCTAssertEqual(ran, ["push", "dark"])
    screen.keys(.escape)
    XCTAssertFalse(box.api.isOpen)
  }
}
