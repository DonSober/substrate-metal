// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/tree/tree-api.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. The shape always comes from data, and children load with an async function.

import CoreGraphics
import Foundation

@MainActor public final class TreeApi {
  private let context: PrimitiveContext<TreeOptions, TreeState>
  private let flags: Flags
  /// Highlights, steps and finds rows by typing. The highlighted option is the active item.
  private let list: Listbox
  private let selection: Selection
  private var items: [TreeItem]
  /// The tree's shape.
  public private(set) var collection: TreeCollection
  private var rowCache: (expanded: [String], rows: [TreeRow], index: [String: Int])?
  private var checkCache: [String: CheckedState]?
  private var stopCache: String??
  private var current: String?

  private var loads: [String: Task<Void, Never>] = [:]
  private var loaded: Set<String> = []
  /// The loading branch a key asked to step into, and the key.
  private var stepInto: (branch: String, input: KeyPress)?
  /// Branches opened with everything in them, so what loads inside them later opens too.
  private var deep: Set<String> = []
  private var isDeepEverywhere = false
  private var revealing: String?

  /// What the closures of the behaviors read before the api exists.
  private final class Flags {
    var isFocusInside = false
    var entries: @MainActor () -> [ListEntry] = { [] }
    var isDisabled: @MainActor (String) -> Bool = { _ in false }
    var onHighlight: @MainActor (String, InputEvent?) -> Void = { _, _ in }
  }
  private var entryCache: [ListEntry]?

  init(_ context: PrimitiveContext<TreeOptions, TreeState>) {
    self.context = context
    items = context.options.items
    collection = TreeCollection(context.options.items)
    current = context.options.current
    let flags = Flags()
    self.flags = flags
    let list = Listbox(host: context.host, .init(
      items: { flags.entries() }, filter: { .none }, highlight: StateLink(context.store, \.active),
      isActive: { flags.isFocusInside }, loops: { false }, skipsDisabled: { false },
      part: { [unowned context] in context.ref("item", $0) }, container: context.ref("root"),
      onHighlight: { key, details in if let key { flags.onHighlight(key, details.event) } }))
    self.list = list
    selection = Selection(
      keys: { [unowned context] in context.latest(\.selected) },
      set: { [unowned context] in context.change(\.selected, \.selection, to: $0, reason: $1, event: $2) },
      order: { list.visibleKeys }, allowsMultiple: { [unowned context] in context.options.mode == .multiple },
      isSelectable: { [unowned context] in context.options.mode != .none && !flags.isDisabled($0) })
    flags.entries = { [unowned self] in entries }
    flags.isDisabled = { [unowned self] in isDisabled($0) }
    flags.onHighlight = { [unowned self] key, event in
      options.onHighlight?(key, .init(index: rowIndex[key] ?? -1, event: event))
    }
    context.onDestroy(context.store.subscribe { [unowned self] old, new in changed(old, new) })
    context.onOptions { [unowned self] _ in optionsChanged() }
    context.onDestroy { [unowned self] in for load in loads.values { load.cancel() } }
  }

  var options: TreeOptions { context.options }
  private var state: TreeState { context.state }

  // MARK: What shows

  /// The rows that show, in order.
  public var rows: [TreeRow] { visible.rows }
  private var rowIndex: [String: Int] { visible.index }
  private var visible: (expanded: [String], rows: [TreeRow], index: [String: Int]) {
    if let rowCache { return rowCache }
    let rows = visibleTreeRows(items, expanded: Set(state.expanded))
    let new = (state.expanded, rows, Dictionary(rows.map { ($0.item.key, $0.index) }, uniquingKeysWith: { first, _ in first }))
    rowCache = new
    return new
  }
  /// The rows focus moves through.
  private var entries: [ListEntry] {
    if let entryCache { return entryCache }
    let entries = rows.filter { options.focusesDisabled || !(options.isDisabled || $0.item.isDisabled) }
      .map { ListEntry.item(ListItem($0.item.key, label: $0.item.label)) }
    entryCache = entries
    return entries
  }

  private let expandedKeys = KeyLookup(), selectedKeys = KeyLookup()
  public func isExpanded(_ key: String) -> Bool { expandedKeys.contains(key, in: state.expanded) }
  public func isSelected(_ key: String) -> Bool { selectedKeys.contains(key, in: state.selected) }
  public func isDisabled(_ key: String) -> Bool { options.isDisabled || item(key)?.isDisabled ?? false }
  public func checkedState(_ key: String) -> CheckedState {
    guard options.isCheckable else { return .off }
    if checkCache == nil {
      checkCache = treeCheckedStates(collection, state.checked, strategy: options.checkStrategy)
    }
    return checkCache?[key] ?? .off
  }

  /// An item of the data, showing or not.
  public func item(_ key: String) -> TreeItem? {
    if let index = rowIndex[key] { return rows[index].item }
    var level = items
    for step in collection.ancestors(of: key) { level = level.first { $0.key == step }?.children ?? [] }
    return level.first { $0.key == key }
  }

  public func itemState(_ key: String) -> TreeItemState {
    let isBranch = collection.isBranch(key)
    return TreeItemState(
      level: collection.level(of: key), isBranch: isBranch, isExpanded: isBranch && isExpanded(key),
      isSelected: isSelected(key), checked: checkedState(key), isDisabled: isDisabled(key),
      isCurrent: options.current == key, isLoading: state.loading.contains(key),
      hasFailed: state.failed.contains(key), isPending: options.pending.contains(key))
  }

  /// The item Tab lands on: the one focused last, the first current or selected, the first
  /// enabled, or the first. Nil for an empty tree.
  public var stop: String? {
    if let stopCache { return stopCache }
    let keys = list.visibleKeys
    let selected = Set(state.selected)
    let enabled = keys.filter { !isDisabled($0) }
    let stop = state.active.flatMap { list.isVisible($0) ? $0 : nil }
      ?? enabled.first { $0 == options.current || selected.contains($0) } ?? enabled.first ?? keys.first
    stopCache = .some(stop)
    return stop
  }

  func semantics(for key: String) -> Semantics {
    let item = itemState(key)
    let position = collection.position(of: key)
    return Semantics {
      $0.label = self.item(key)?.label
      $0.level = item.level
      $0.position = position.index
      $0.setSize = position.count
      if item.isBranch { $0.isExpanded = item.isExpanded }
      if options.mode != .none { $0.isSelected = item.isSelected }
      if options.isCheckable { $0.checked = item.checked }
      $0.isDisabled = item.isDisabled
      $0.isBusy = item.isLoading || item.isPending
    }
  }

  // MARK: Changing it

  /// Opens exactly these branches. Returns false when nothing changed or the change was canceled.
  @discardableResult public func setExpanded(_ keys: [String], reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    var seen: Set<String> = []
    return context.change(\.expanded, \.expanded, to: keys.filter { seen.insert($0).inserted }, reason: reason, event: event)
  }
  /// Opens a branch, loading its children first when it has none and they can load.
  @discardableResult public func expand(_ key: String, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    if context.latest(\.expanded).contains(key), loads[key] == nil { return false }
    guard collection.isBranch(key) || !collection.has(key) else { return false }
    if needsLoad(key) { return load(key, reason, event) }
    let changed = setExpanded(context.latest(\.expanded) + [key], reason: reason, event: event)
    if changed { sayIfFocused(.expanded, key) }
    return changed
  }
  /// Closes a branch. Focus inside it moves to the branch.
  @discardableResult public func collapse(_ key: String, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    deep.remove(key)
    cancelLoad(key)
    if stepInto?.branch == key { stepInto = nil }
    guard context.latest(\.expanded).contains(key) else { return false }
    let changed = setExpanded(context.latest(\.expanded).filter { $0 != key }, reason: reason, event: event)
    if changed { sayIfFocused(.collapsed, key) }
    return changed
  }
  @discardableResult public func toggle(_ key: String, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    context.latest(\.expanded).contains(key) ? collapse(key, reason: reason, event: event) : expand(key, reason: reason, event: event)
  }
  /// Opens a branch and everything in it, now and as it loads.
  @discardableResult public func expandDeep(_ key: String, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    deep.insert(key)
    let branches = ([key] + collection.descendants(of: key)).filter { collection.isBranch($0) && !needsLoad($0) }
    let changed = setExpanded(context.latest(\.expanded) + branches, reason: reason, event: event)
    if needsLoad(key) { load(key, reason, event) }
    return changed
  }
  @discardableResult public func collapseDeep(_ key: String, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    let below = Set([key] + collection.descendants(of: key))
    deep.subtract(below)
    return setExpanded(context.latest(\.expanded).filter { !below.contains($0) }, reason: reason, event: event)
  }
  /// Opens every branch, now and as they load.
  @discardableResult public func expandAll(reason: ChangeReason = .imperative) -> Bool {
    isDeepEverywhere = true
    return setExpanded(context.latest(\.expanded) + collection.keys.filter { collection.isBranch($0) && !needsLoad($0) }, reason: reason)
  }
  @discardableResult public func collapseAll(reason: ChangeReason = .imperative) -> Bool {
    isDeepEverywhere = false
    deep = []
    return setExpanded([], reason: reason)
  }

  @discardableResult public func select(_ keys: [String], reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    context.change(\.selected, \.selection, to: keys, reason: reason, event: event)
  }
  @discardableResult public func setChecked(_ keys: [String], reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    context.change(\.checked, \.checked, to: keys, reason: reason, event: event)
  }
  /// Presses an item's checkbox.
  @discardableResult public func toggleChecked(_ key: String, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    guard options.isCheckable, !isDisabled(key) else { return false }
    let next = toggleTreeChecked(collection, context.latest(\.checked), key, strategy: options.checkStrategy) { !isDisabled($0) }
    return setChecked(next, reason: reason, event: event)
  }

  /// Focuses an item that shows, or the one with the tab stop.
  public func focus(_ key: String? = nil) {
    guard let key = key ?? stop, list.isVisible(key) else { return }
    flags.isFocusInside = true
    list.highlight(key)
    // One that isn't rendered takes focus from the tree once it is.
    if context.host.focused != context.ref("item", key) { context.host.focus(context.ref("root")) }
  }
  /// Opens what's around an item, scrolls it into view and focuses it. A controlled tree does so
  /// once its `expanded` comes back.
  public func reveal(_ key: String) {
    guard collection.has(key) else { return }
    let hidden = collection.ancestors(of: key).filter { !isExpanded($0) }
    revealing = key
    if !hidden.isEmpty, !setExpanded(context.latest(\.expanded) + hidden) { revealing = nil }
    landReveal()
  }
  private func landReveal() {
    guard let key = revealing, list.isVisible(key) else { return }
    revealing = nil
    focus(key)
  }

  // MARK: Following changes

  private func changed(_ old: TreeState, _ new: TreeState) {
    stopCache = nil
    if old.checked != new.checked { checkCache = nil }
    guard old.expanded != new.expanded else { return }
    rowCache = nil
    entryCache = nil
    settle()
  }

  private func optionsChanged() {
    stopCache = nil
    checkCache = nil
    entryCache = nil
    let old = collection
    if items != options.items {
      items = options.items
      collection = TreeCollection(items)
      rowCache = nil
      let added = collection.keys.filter { key in
        !old.has(key) && collection.isBranch(key) && !needsLoad(key)
          && (isDeepEverywhere || collection.ancestors(of: key).contains(where: deep.contains))
      }
      if !added.isEmpty { setExpanded(context.latest(\.expanded) + added) }
    }
    // A new current item, or data arriving for one, opens what's around it.
    if let key = options.current, key != current || (!old.has(key) && collection.has(key)) {
      let hidden = collection.ancestors(of: key).filter { !isExpanded($0) }
      if !hidden.isEmpty { setExpanded(context.latest(\.expanded) + hidden) }
    }
    current = options.current
    settle()
  }

  /// Moves focus off an item that no longer shows: to the outermost closed branch around it, else
  /// the branch it was in, else the first item.
  private func settle() {
    landReveal()
    landStep()
    guard let active = state.active, !list.isVisible(active) else { return }
    guard flags.isFocusInside else {
      context.store.update { $0.active = nil }
      return
    }
    let path = collection.ancestors(of: active)
    let target = path.first { !isExpanded($0) } ?? path.last
    list.highlight(target.flatMap { list.isVisible($0) ? $0 : nil } ?? list.visibleKeys.first)
  }

  // MARK: Loading

  private func needsLoad(_ key: String) -> Bool {
    options.loadChildren != nil && !loaded.contains(key) && collection.isBranch(key) && collection.children(of: key).isEmpty
  }

  @discardableResult private func load(_ key: String, _ reason: ChangeReason, _ event: InputEvent?) -> Bool {
    guard let loadChildren = options.loadChildren, !cancelLoad(key) else { return false }
    context.store.update {
      $0.loading.insert(key)
      $0.failed.remove(key)
    }
    say(.loading, key)
    loads[key] = Task { [weak self] in
      var isLoaded = true
      do { try await loadChildren(key) } catch { isLoaded = false }
      guard !Task.isCancelled, let self else { return }
      loads[key] = nil
      context.store.update {
        $0.loading.remove(key)
        if !isLoaded { $0.failed.insert(key) }
      }
      guard isLoaded else { return say(.loadFailed, key) }
      loaded.insert(key)
      setExpanded(context.latest(\.expanded) + [key], reason: reason, event: event)
      landStep()
    }
    return false
  }

  @discardableResult private func cancelLoad(_ key: String) -> Bool {
    guard let load = loads.removeValue(forKey: key) else { return false }
    load.cancel()
    context.store.update { $0.loading.remove(key) }
    return true
  }

  /// Focus that waited for a loading branch's first child goes there, unless it moved on.
  private func landStep() {
    guard let (branch, input) = stepInto, loads[branch] == nil, let child = firstChild(of: branch) else { return }
    stepInto = nil
    guard flags.isFocusInside, state.active == branch else { return }
    move(to: child, input)
  }

  private func firstChild(of key: String) -> String? {
    guard isExpanded(key) else { return nil }
    return collection.children(of: key).first(where: list.isVisible)
  }

  private func say(_ change: TreeAnnouncement, _ key: String) {
    if let message = options.announcement(change, item(key)?.label ?? key) { context.host.announce(message) }
  }
  private func sayIfFocused(_ change: TreeAnnouncement, _ key: String) {
    if context.host.focused == context.ref("item", key) { say(change, key) }
  }

  // MARK: For the slots

  func focusedItem(_ key: String) {
    flags.isFocusInside = true
    context.store.update { $0.active = key }
  }
  /// The tree itself got focus and hands it to the item with the tab stop, once it's rendered.
  func focusedRoot() {
    flags.isFocusInside = true
    guard let stop else { return }
    if state.active != stop { context.store.update { $0.active = stop } }
    context.host.focus(context.ref("item", stop))
  }
  func blurred(to other: PartRef?) {
    guard other?.instance != context.id else { return }
    flags.isFocusInside = false
    stepInto = nil
    list.resetTyping()
  }
  func bindItem(_ key: String) -> Cleanup { list.bind(key) }

  func press(_ key: String, _ event: InputEvent?) {
    let modifiers: Modifiers = switch event {
    case .pointer(let input): input.modifiers
    case .key(let input): input.modifiers
    default: []
    }
    let from = state.active
    context.store.update { $0.active = key }
    guard !isDisabled(key), !options.pending.contains(key) else { return }
    if options.mode == .multiple, modifiers.contains(.shift) {
      selection.extend(to: key, from: from, reason: .itemPress, event: event)
    } else if options.mode == .multiple || modifiers.contains(.command) {
      selection.toggle(key, reason: .itemPress, event: event)
    } else {
      selection.choose(key, reason: .itemPress, event: event)
    }
    if options.expandsOnPress, collection.isBranch(key) { toggle(key, reason: .itemPress, event: event) }
    options.onAction?(key, event)
  }

  func pressIndicator(_ key: String, _ event: InputEvent?) {
    context.store.update { $0.active = key }
    if case .pointer(let input) = event, input.modifiers.contains(.option) {
      _ = isExpanded(key) ? collapseDeep(key, reason: .triggerPress, event: event) : expandDeep(key, reason: .triggerPress, event: event)
    } else {
      toggle(key, reason: .triggerPress, event: event)
    }
  }

  func pressCheckbox(_ key: String, _ event: InputEvent?) {
    context.host.focus(context.ref("item", key))
    toggleChecked(key, reason: .itemPress, event: event)
  }

  /// Focuses a row, or has it take focus once it renders, and selects it when selection follows.
  private func move(to key: String, _ input: KeyPress, selects: Bool = true) {
    list.highlight(key, event: .key(input))
    if selects, options.mode == .single, options.activation == .automatic {
      selection.choose(key, reason: .listNavigation, event: .key(input))
    }
  }

  func key(_ input: KeyPress, on key: String) -> Bool {
    let event = InputEvent.key(input)
    let hasShift = input.modifiers.contains(.shift), hasCommand = input.modifiers.contains(.command)
    let hasOption = input.modifiers.contains(.option)
    let step: Listbox.Step? = switch input.key {
    case .up: .by(-1)
    case .down: .by(1)
    case .home: .first
    case .end: .last
    default: nil
    }
    if let step {
      guard !hasOption, let target = list.target(of: step) else { return false }
      let isEnd = step == .first || step == .last
      if target == key, !isEnd { return false }
      move(to: target, input, selects: !hasShift)
      if options.mode == .multiple, hasShift, !isEnd || hasCommand {
        selection.extend(to: target, from: key, reason: .listNavigation, event: event)
      }
      return true
    }
    let isReversed = context.host.layoutDirection == .rightToLeft
    switch input.key {
    case isReversed ? .left : .right where !hasCommand: return stepIn(key, input, isDeep: hasOption)
    case isReversed ? .right : .left where !hasCommand: return stepOut(key, input, isDeep: hasOption)
    case .character("a") where input.modifiers == .command:
      guard options.mode == .multiple else { return false }
      selection.toggleAll(reason: .listNavigation, event: event)
      return true
    case .enter where !hasCommand && !hasOption:
      press(key, event)
      return true
    case .space where !list.isTyping:
      if options.isCheckable {
        toggleChecked(key, reason: .itemPress, event: event)
      } else if options.mode == .multiple, hasShift {
        selection.extend(to: key, from: key, reason: .itemPress, event: event)
      } else {
        selection.toggle(key, reason: .itemPress, event: event)
      }
      // Taken even when it did nothing, so it isn't a press: only Enter runs an item.
      return true
    default:
      break
    }
    if input.characters == "*" {
      let siblings = collection.children(of: collection.parent(of: key))
        .filter { collection.isBranch($0) && !isDisabled($0) && !needsLoad($0) }
      setExpanded(context.latest(\.expanded) + siblings, reason: .listNavigation, event: event)
      return true
    }
    guard let found = list.search(input, from: key) else { return input.key == .space }
    move(to: found, input)
    return true
  }

  /// Right: opens a branch, or steps to its first child when it's open.
  private func stepIn(_ key: String, _ input: KeyPress, isDeep: Bool) -> Bool {
    guard collection.isBranch(key) else { return false }
    let isDisabled = isDisabled(key)
    if isDeep {
      if !isDisabled { expandDeep(key, reason: .listNavigation, event: .key(input)) }
    } else if isExpanded(key) {
      if let child = firstChild(of: key) { move(to: child, input) }
    } else if isDisabled {
      return false
    } else if loads[key] != nil {
      stepInto = (key, input)
    } else {
      expand(key, reason: .listNavigation, event: .key(input))
    }
    return true
  }

  /// Left: closes an open branch, or steps to the branch the item is in.
  private func stepOut(_ key: String, _ input: KeyPress, isDeep: Bool) -> Bool {
    let isOpen = collection.isBranch(key) && !isDisabled(key)
    if isOpen, isDeep {
      collapseDeep(key, reason: .listNavigation, event: .key(input))
    } else if isOpen, isExpanded(key) {
      collapse(key, reason: .listNavigation, event: .key(input))
    } else if let parent = collection.parent(of: key), list.isVisible(parent) {
      move(to: parent, input)
    } else {
      return false
    }
    return true
  }
}
