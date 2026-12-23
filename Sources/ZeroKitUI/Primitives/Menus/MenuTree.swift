// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/menu/{menu-api,menu-parts}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. One tree runs the menu and all its submenus, which open and close by its rules alone, so they can't be controlled or refuse to close. A release outside gives focus back.

import CoreGraphics
import Foundation

/// What `menu`, `contextMenu` and `menubar` share: a menu and its submenus, the highlight in each,
/// and choosing an item. Reached as `api.tree`.
@MainActor public final class MenuTree {
  /// Where focus goes in a menu that opens.
  public enum Focus: Sendable { case first, last, content }

  /// One menu of the tree: the menu itself, with an empty key, or a submenu.
  @MainActor final class Level {
    let key: String
    let popup: Popup
    let safeArea: SafeArea
    var typeahead = Typeahead()
    /// Where the pointer last was in it, since content that moves under a still pointer isn't hovered.
    var pointer: CGPoint?
    var opening: Cleanup?
    var pendingFocus = Focus.first
    /// The renderer's space above its first item, to line that up with the item it opens from.
    var inset: CGFloat = 0
    init(key: String, popup: Popup, host: any UIHost) {
      self.key = key
      self.popup = popup
      safeArea = SafeArea(host: host)
    }
    func reset() {
      opening?()
      opening = nil
      safeArea.stop()
      typeahead.reset()
      pointer = nil
      pendingFocus = .first
    }
  }

  /// An item, whatever its kind.
  struct Row {
    enum Kind {
      case item(MenuItem), checkbox(MenuCheckbox), radio(MenuRadioGroup, ListItem), submenu(MenuSubmenu)
    }
    var key: String
    var kind: Kind
    /// The menu it's in.
    var level: String
    /// Its place among that menu's items.
    var index = 0
    var label: String
    var isDisabled: Bool
    var submenu: MenuSubmenu? { if case .submenu(let submenu) = kind { submenu } else { nil } }
  }
  private struct Index {
    var entries: [String: [MenuEntry]] = [:]
    var rows: [String: Row] = [:]
    var keys: [String: [String]] = [:]
    var labels: [String: String] = [:]
  }

  /// The menus that open here by their triggers, or the one there is.
  struct Source {
    var key: String?
    var entries: [MenuEntry]
  }

  public let popup: Popup
  let host: any UIHost
  let root: Level
  private let id: String
  private let store: Store<MenuState>
  private let readOptions: () -> MenuOptions
  private let sources: () -> [Source]
  private var submenus: [String: Level] = [:]
  private var cached: Index?
  private var announcer: PopupPendingAnnouncer?
  private var isAttached = true
  /// Counts closes, so an action that ends after one doesn't close the menu once it's open again.
  private var session = 0
  /// An item to focus once it's rendered.
  private var waiting: String?
  var press: Press?
  /// Opened by hover in a menubar, so the press that often follows keeps it open.
  var openedByHover = false

  // What a menubar adds.
  /// Left and Right that no submenu takes.
  var onSideways: (_ distance: Int, KeyPress) -> Bool = { _, _ in false }
  /// The pointer moved while it's held down from a trigger.
  var onDrag: (PointerInput) -> Void = { _ in }
  var onEnterMenu: () -> Void = {}
  var onChange: (Bool) -> Void = { _ in }

  init<Options: PopupOptionsProviding>(
    _ context: PrimitiveContext<Options, MenuState>, kind: PopupKind, options: @escaping (Options) -> MenuOptions,
    sources: ((Options) -> [Source])? = nil
  ) {
    id = context.id
    host = context.host
    store = context.store
    popup = Popup(context, kind: kind)
    root = Level(key: "", popup: popup, host: context.host)
    readOptions = { options(context.options) }
    self.sources = {
      sources?(context.options) ?? [Source(entries: options(context.options).entries(context.state.popup.payload))]
    }
    announcer = PopupPendingAnnouncer(host: host) { [weak self] in self?.options.pendingAnnouncement ?? "" }
    popup.rules.preferredFocus = { [weak self] in self.flatMap { $0.preferredFocus(in: $0.root) } }
    popup.rules.onChange = { [weak self] isOpen in if let self { changed(root, isOpen) } }
    context.onOptions { [weak self] _ in
      self?.cached = nil
      self?.submenus.values.forEach { $0.popup.sync() }
    }
    context.onDestroy(store.subscribe { [weak self] old, new in
      if old.popup.payload != new.popup.payload || old.popup.trigger != new.popup.trigger { self?.cached = nil }
      if old.pending.isEmpty != new.pending.isEmpty { self?.announcer?.set(!new.pending.isEmpty) }
      if old.highlighted[""] != new.highlighted[""] { self?.options.onHighlight?(new.highlighted[""]) }
    })
    registerShortcuts(options(context.options).shortcuts, context.onDestroy)
    context.onDestroy { [weak self] in self?.destroy() }
  }

  private func destroy() {
    isAttached = false
    announcer?.set(false)
    root.reset()
    for level in submenus.values {
      level.reset()
      level.popup.destroy()
    }
  }

  var options: MenuOptions { readOptions() }
  var state: MenuState { store.state }

  // MARK: Data

  /// The entries to render in a menu: its own with an empty key, or a submenu's.
  public func entries(in menu: String = "") -> [MenuEntry] { index.entries[menu] ?? [] }
  /// The menus to render, outermost first: those that are open or still animating out.
  public var mounted: [String] {
    ([""] + state.submenus.keys.sorted { depth($0) < depth($1) }).filter { state.menu($0)?.isMounted ?? false }
  }
  /// The keys the highlight moves through, in order.
  public func itemKeys(in menu: String = "") -> [String] { index.keys[menu] ?? [] }

  func row(_ key: String) -> Row? { index.rows[key] }
  func label(ofGroup key: String) -> String? { index.labels[key] }
  func item(_ key: String) -> PartRef { PartRef(id, "item", key) }
  func content(_ key: String) -> PartRef { PartRef(id, "content", key) }
  private func depth(_ key: String) -> Int { row(key).map { depth($0.level) + 1 } ?? 0 }

  private var index: Index {
    if let cached { return cached }
    var index = Index()
    func add(_ entries: [MenuEntry], to level: String) {
      func add(_ key: String, _ label: String, _ isDisabled: Bool, _ kind: Row.Kind) {
        index.rows[key] = Row(
          key: key, kind: kind, level: level, index: index.keys[level, default: []].count, label: label, isDisabled: isDisabled)
        index.keys[level, default: []].append(key)
      }
      for entry in entries {
        switch entry {
        case .item(let item): add(item.key, item.label, item.isDisabled, .item(item))
        case .checkbox(let box): add(box.key, box.label, box.isDisabled, .checkbox(box))
        case .radioGroup(let group):
          index.labels[group.key] = group.label
          for item in group.items { add(group.itemKey(item.key), item.label, item.isDisabled, .radio(group, item)) }
        case .group(let group):
          index.labels[group.key] = group.label
          addAll(group.entries, to: level)
        case .submenu(let submenu):
          add(submenu.key, submenu.label, submenu.isDisabled, .submenu(submenu))
          index.entries[submenu.key] = submenu.entries
          addAll(submenu.entries, to: submenu.key)
        case .separator: break
        }
      }
    }
    func addAll(_ entries: [MenuEntry], to level: String) { add(entries, to: level) }
    let sources = sources()
    let current = sources.first { $0.key == nil || $0.key == state.popup.trigger }
    if let current {
      index.entries[""] = current.entries
      add(current.entries, to: "")
    }
    cached = index
    return index
  }

  // MARK: Opening and closing

  /// Opens the menu, or gives the open one another trigger or place. Then moves focus into it.
  @discardableResult func open(_ request: PopupOpenRequest, focus: Focus) -> Bool {
    if popup.isOpen {
      if request.anchor != nil || request.trigger != nil && request.trigger != state.popup.trigger {
        closeSubmenu(of: root, .submenuSwitch, request.event)
        // Their items go with the menu they were in, so they can't animate out.
        for level in submenus.values { level.popup.animationFinished() }
        popup.takeOver(request)
        root.reset()
      }
      moveFocus(focus, in: root)
      return false
    }
    root.pendingFocus = focus
    let isOpened = popup.open(request)
    if !popup.isOpen { root.pendingFocus = .first }
    return isOpened
  }

  /// Opens a submenu, in place of one open beside it.
  @discardableResult func open(_ submenu: String, focus: Focus, reason: ChangeReason, event: InputEvent?, opener: PopupOpener? = nil) -> Bool {
    guard let row = row(submenu), row.submenu != nil, !row.isDisabled, let parent = level(row.level), parent.popup.isOpen else { return false }
    parent.opening?()
    parent.opening = nil
    let level = makeLevel(submenu)
    if level.popup.isOpen {
      if opener != .hover { moveFocus(focus, in: level) }
      return true
    }
    closeSubmenu(of: parent, .submenuSwitch, event)
    level.pendingFocus = focus
    return level.popup.open(PopupOpenRequest(reason: reason, event: event, opener: opener))
  }

  func level(_ key: String) -> Level? { key.isEmpty ? root : submenus[key] }

  private func makeLevel(_ key: String) -> Level {
    if let found = submenus[key] { return found }
    func options(_ options: PopupOptions, inset: CGFloat) -> PopupOptions {
      let rest: PopupModality = options.modality ?? PopupKind.menu.modality
      return PopupOptions(
        // The menu itself keeps the rest out. A submenu that did would keep its parents out too.
        modality: rest.consumesOutsidePress ? .pointer : PopupModality.none,
        placement: PopupPlacement(side: .end, align: .start, sideOffset: 0, alignOffset: -inset),
        animation: options.animation)
    }
    let start = PopupState(options(self.options.popup, inset: 0), kind: .submenu)
    let popup = Popup(
      id: id, host: host, kind: .submenu, content: content(key), store: store,
      state: StateLink(
        get: { [store] in store.state.submenus[key] ?? start },
        set: { [store] next in store.update { $0.submenus[key] = next } }),
      options: { [weak self] in
        self.map { options($0.options.popup, inset: $0.submenus[key]?.inset ?? 0) } ?? PopupOptions()
      })
    let level = Level(key: key, popup: popup, host: host)
    popup.rules.trigger = { [weak self] in self?.item(key) }
    // A press in the menus it opened from isn't outside, and one outside them all closes from the
    // menu itself down, so focus finds its way back.
    popup.rules.usable = { [weak self] in self?.parents(of: key).map(\.popup.content) ?? [] }
    popup.rules.refusal = { $0 == .outsidePress ? .silent : nil }
    popup.rules.ignoresOutsidePress = { [weak self] in self?.popup.rules.ignoresOutsidePress($0) ?? false }
    popup.rules.preferredFocus = { [weak self, weak level] in level.flatMap { self?.preferredFocus(in: $0) } }
    popup.rules.onChange = { [weak self, weak level] isOpen in if let level { self?.changed(level, isOpen) } }
    submenus[key] = level
    return level
  }

  private func parents(of key: String) -> [Level] {
    guard let parent = row(key).flatMap({ level($0.level) }) else { return [root] }
    return [parent] + (parent === root ? [] : parents(of: parent.key))
  }
  func parent(of level: Level) -> Level? { level === root ? nil : row(level.key).flatMap { self.level($0.level) } }
  func openSubmenu(of level: Level) -> Level? {
    submenus.values.first { $0.popup.isOpen && row($0.key)?.level == level.key }
  }
  func closeSubmenu(of level: Level, _ reason: ChangeReason, _ event: InputEvent? = nil) {
    openSubmenu(of: level)?.popup.close(PopupCloseRequest(reason: reason, event: event, focus: .never))
  }

  private func changed(_ level: Level, _ isOpen: Bool) {
    if !isOpen {
      level.reset()
      store.update { $0.highlighted[level.key] = nil }
      waiting = nil
    }
    guard level === root else { return }
    if !isOpen {
      session += 1
      openedByHover = false
    }
    onChange(isOpen)
  }

  /// Where a menu goes. `inset` is the space above its first item, which a submenu's lines up with
  /// the item it opens from.
  public func position(of menu: String = "", for size: CGSize, inset: CGFloat = 0, arrow: CGSize = .zero) -> PopupPosition? {
    let level = level(menu)
    level?.inset = inset
    return level?.popup.position(for: size, arrow: arrow)
  }

  // MARK: Highlight and focus

  /// The highlighted item of a menu.
  public func highlighted(in menu: String = "") -> String? { state.highlighted[menu] }

  func highlight(_ key: String?, in level: Level, scrolls: Bool = false) {
    if let key, let open = openSubmenu(of: level), open.key != key { closeSubmenu(of: level, .submenuSwitch) }
    store.update { $0.highlighted[level.key] = key }
    waiting = nil
    guard let key else {
      host.focus(level.popup.content)
      return
    }
    guard host.part(item(key)) != nil else {
      waiting = key
      host.focus(level.popup.content)
      return
    }
    host.focus(item(key))
    if scrolls { host.reveal(item(key)) }
  }

  /// An item got focus, however it did.
  func focused(_ key: String) {
    guard let row = row(key), let level = level(row.level), level.popup.isOpen, state.highlighted[level.key] != key else { return }
    store.update { $0.highlighted[level.key] = key }
  }
  func bound(_ key: String) {
    guard waiting == key else { return }
    waiting = nil
    host.focus(item(key))
    host.reveal(item(key))
  }

  private func target(_ focus: Focus, in level: Level) -> String? {
    switch focus {
    case .first: itemKeys(in: level.key).first
    case .last: itemKeys(in: level.key).last
    case .content: nil
    }
  }
  private func moveFocus(_ focus: Focus, in level: Level) { highlight(target(focus, in: level), in: level, scrolls: true) }
  private func preferredFocus(in level: Level) -> PartRef? {
    // Code can open a submenu before the menu has shown.
    let key = openSubmenu(of: level)?.key ?? target(level.pendingFocus, in: level)
    level.pendingFocus = .first
    if let key { host.reveal(item(key)) }
    return key.map(item) ?? level.popup.content
  }

  // MARK: Choosing

  /// Whether a checkbox is on, or a radio option is its group's value.
  public func isChecked(_ key: String) -> Bool {
    switch row(key)?.kind {
    case .checkbox(let box): isOn(box)
    case .radio(let group, let item): value(of: group) == item.key
    default: false
    }
  }
  private func isOn(_ box: MenuCheckbox) -> Bool { box.checked.value ?? state.checked[box.key] ?? box.checked.initial }
  func value(of group: MenuRadioGroup) -> String? {
    group.value.isControlled ? group.value.start : state.chosen[group.key] ?? group.value.initial
  }

  /// Runs, toggles or chooses an item, or opens its submenu, as a press on it does. Works while the
  /// menu is closed too.
  public func activate(_ key: String, event: InputEvent? = nil) {
    guard let row = row(key), !row.isDisabled, !state.pending.contains(key) else { return }
    switch row.kind {
    case .item(let item): run(item, event)
    case .checkbox(let box):
      let next = !isOn(box)
      guard ask(box.checked, next, event, then: { options.onCheckedChange?(key, next, $0) }) else { return }
      if !box.checked.isControlled { store.update { $0.checked[key] = next } }
      if box.closesOnSelect { finish(event) }
    case .radio(let group, let item):
      // Choosing the chosen one changes nothing, and still closes a menu that closes.
      if value(of: group) != item.key {
        guard ask(group.value, item.key, event, then: { options.onValueChange?(group.key, item.key, $0) }) else { return }
        if !group.value.isControlled { store.update { $0.chosen[group.key] = item.key } }
      }
      if group.closesOnSelect { finish(event) }
    case .submenu:
      let isKeyboard = event?.source == .keyboard || event?.source == .virtual || event == nil
      open(key, focus: isKeyboard ? .first : .content, reason: .triggerPress, event: event, opener: isKeyboard ? nil : .hover)
    }
  }

  /// The item's own callback hears first, then the menu's. Either can cancel.
  private func ask<Value>(_ control: Control<Value>, _ value: Value, _ event: InputEvent?, then shared: (ChangeDetails) -> Void) -> Bool {
    let details = ChangeDetails(reason: .itemPress, event: event)
    control.onChange?(value, details)
    guard !details.isCanceled else { return false }
    shared(details)
    return !details.isCanceled
  }

  private func run(_ item: MenuItem, _ event: InputEvent?) {
    let key = item.key
    store.update { $0.failures[key] = nil }
    let selection = MenuSelection(event: event)
    item.onSelect?(selection)
    if !selection.isCanceled { options.onAction?(key, selection) }
    let closes = !selection.isCanceled && item.closesOnSelect
    guard !selection.actions.isEmpty else {
      if closes { finish(event) }
      return
    }
    store.update { $0.pending.insert(key) }
    let session = session
    var left = selection.actions.count
    var failure: PopupActionFailure?
    for action in selection.actions {
      runPopupAction(action) { [weak self] failed in
        left -= 1
        failure = failure ?? failed
        guard left == 0, let self, isAttached else { return }
        store.update {
          $0.pending.remove(key)
          $0.failures[key] = failure
        }
        if failure == nil, closes, session == self.session { finish(event) }
      }
    }
  }

  /// Closes the whole tree. Focus goes back to the trigger, unless the item opened something that
  /// takes it, like a dialog.
  private func finish(_ event: InputEvent?) {
    popup.close(PopupCloseRequest(reason: .itemPress, event: event, focus: .afterInput))
  }

  // MARK: Shortcuts

  /// One entry for all of them, read at each press, so it follows the data.
  private func registerShortcuts(_ registry: ShortcutRegistry?, _ onDestroy: (@escaping Cleanup) -> Void) {
    guard let registry else { return }
    onDestroy(registry.register({ [weak self] in self?.shortcuts.map(\.shortcut) ?? [] }) { [weak self] input in
      guard let self, let found = shortcuts.first(where: { $0.shortcut.matches(input) }) else { return }
      if row(found.key) != nil { activate(found.key, event: .key(input)) } else { runElsewhere(found.key, .key(input)) }
    })
  }
  private var shortcuts: [(key: String, shortcut: Shortcut)] {
    commands.filter { !$0.isDisabled }.flatMap { item in
      Shortcut.parse(item.shortcut ?? "").map { (item.key, $0) }
    }
  }
  /// Every command that can be reached, in a menubar those of its other menus too.
  private var commands: [MenuItem] {
    func items(_ entries: [MenuEntry]) -> [MenuItem] {
      entries.flatMap { entry -> [MenuItem] in
        switch entry {
        case .item(let item): [item]
        case .group(let group): items(group.entries)
        case .submenu(let submenu): submenu.isDisabled ? [] : items(submenu.entries)
        case .checkbox, .radioGroup, .separator: []
        }
      }
    }
    return items(sources().flatMap(\.entries))
  }
  private func runElsewhere(_ key: String, _ event: InputEvent) {
    guard !state.pending.contains(key), let item = commands.first(where: { $0.key == key }) else { return }
    run(item, event)
  }
}
