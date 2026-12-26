// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/listbox.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. The value is always a list of keys; forms, item icons and object values are left out.

import CoreGraphics
import Foundation

/// Whether the selection follows the highlight, or waits for Space, Enter or a press.
public enum ListActivation: Sendable, Hashable { case automatic, manual }

public struct ListboxOptions {
  /// Keep the array rather than building it on each render, since it's compared to know what changed.
  public var items: [ListEntry]
  /// The selected keys. At most one without `isMultiple`.
  public var selection: Control<[String]>
  /// Several options can be selected: Shift selects ranges, and Command-A everything.
  public var isMultiple = false
  /// Nil for the ARIA practices' choice: automatic for a single list, manual for several. With
  /// several and automatic, a press replaces the selection and Command adds to it, as in Finder.
  public var activation: ListActivation?
  /// Whether pressing the selected option of a single list clears it.
  public var isDeselectable = false
  /// Which arrows move. Left and Right swap in right-to-left text.
  public var orientation = Axis.vertical
  /// Whether arrows go around the ends. With Shift they never do.
  public var loops = true
  /// Focus stays on the list, which names the highlighted option, and not on the options.
  public var usesVirtualFocus = false
  /// Whether the highlighted option scrolls into view.
  public var keepsInView = true
  /// Whether Page Up and Page Down move the highlight. Turn it off beside a `ScrollPicker`.
  public var handlesPages = true
  /// Whether indicators stay while their option isn't selected, to animate both ways.
  public var keepsIndicators = false
  public var isDisabled = false
  /// Focusable, but nothing changes.
  public var isReadOnly = false
  public var isRequired = false
  public var label: String?
  public var labelledBy: PartRef?
  /// Runs when a key or code moves the highlight, with the option's index, so a virtualized list
  /// can scroll to it.
  public var onHighlight: (@MainActor (String?, Listbox.HighlightDetails) -> Void)?
  public init(items: [ListEntry], selection: Control<[String]> = Control(initial: [])) {
    self.items = items
    self.selection = selection
  }
}

public struct ListboxState: Equatable {
  public var selected: [String]
  /// The option that has focus, or the one named by the list with virtual focus.
  public var highlighted: String?
}

@MainActor public final class ListboxApi {
  private typealias Context = PrimitiveContext<ListboxOptions, ListboxState>
  private let context: Context
  /// The options: what to render, which match, and their semantics.
  public let listbox: Listbox
  private let selection: Selection
  private let focus: FocusFlag
  /// The option highlighted last, which keeps the tab stop while it's in the list.
  private var remembered: String?
  private var requested: Set<String>?
  private var hasRevealedSelection = false
  private var stopCache: String??

  /// Whether focus is in the list.
  fileprivate final class FocusFlag { var isInside = false }

  init(_ context: PrimitiveContext<ListboxOptions, ListboxState>) {
    self.context = context
    let focus = FocusFlag()
    self.focus = focus
    let ask = Asker()
    let listbox = Listbox(host: context.host, .init(
      items: { [unowned context] in context.options.items }, filter: { .none },
      highlight: StateLink(context.store, \.highlighted),
      focus: { [unowned context] in context.options.usesVirtualFocus ? .virtual : .real },
      isActive: { focus.isInside }, loops: { [unowned context] in context.options.loops },
      keepsInView: { [unowned context] in context.options.keepsInView },
      part: { [unowned context] in context.ref("item", $0) }, container: context.ref("root"),
      onHighlight: { [unowned context] in context.options.onHighlight?($0, $1) }))
    self.listbox = listbox
    selection = Selection(
      keys: { [unowned context] in context.latest(\.selected) }, set: { ask.body($0, $1, $2) },
      order: { listbox.visibleKeys }, allowsMultiple: { [unowned context] in context.options.isMultiple },
      isSelectable: { listbox.canChoose($0) })
    ask.body = { [unowned self] in set($0, $1, $2) }
    context.onDestroy(context.store.subscribe { [unowned self] old, new in changed(old, new) })
    context.onOptions { [unowned self] _ in
      stopCache = nil
      self.listbox.refresh()
    }
  }

  // MARK: For callers

  private let selectedKeys = KeyLookup()
  public func isSelected(_ key: String) -> Bool { selectedKeys.contains(key, in: context.state.selected) }
  /// Selects exactly these. Returns false when nothing changed or the change was refused.
  @discardableResult public func select(_ keys: [String], reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    set(keys, reason, event)
  }
  @discardableResult public func clear(reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    set([], reason, event)
  }
  /// Adds every enabled option, in a list that selects several.
  @discardableResult public func selectAll(reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    let missing = listbox.selectableKeys().filter { !isSelected($0) }
    return context.options.isMultiple && !missing.isEmpty && set(context.latest(\.selected) + missing, reason, event)
  }
  /// Highlights an option. While focus is elsewhere the option takes the tab stop instead, so
  /// focus lands on it next. Returns false when it can't be highlighted.
  @discardableResult public func highlight(_ key: String?) -> Bool {
    if let key, !listbox.canHighlight(key) { return false }
    if focus.isInside {
      guard key != context.state.highlighted else { return false }
      listbox.highlight(key)
    } else {
      guard let key else { return false }
      remembered = key
      stopCache = nil
      context.host.invalidate()
    }
    return true
  }
  /// Moves focus into the list, to the option with the tab stop.
  public func focusList() { context.host.focus(context.ref("root")) }

  /// The option Tab lands on: the one highlighted last, the first selected, the first enabled, or
  /// the first. Nil for an empty list.
  public var stop: String? {
    if let stopCache { return stopCache }
    let items = listbox.matches
    let enabled = items.filter { !$0.isDisabled }
    let selected = Set(context.state.selected)
    let stop = remembered.flatMap { listbox.isVisible($0) ? $0 : nil }
      ?? (enabled.first { selected.contains($0.key) } ?? enabled.first ?? items.first)?.key
    stopCache = .some(stop)
    return stop
  }

  // MARK: For the slots

  fileprivate var options: ListboxOptions { context.options }
  private var activation: ListActivation { options.activation ?? (options.isMultiple ? .manual : .automatic) }

  private func set(_ keys: [String], _ reason: ChangeReason, _ event: InputEvent?) -> Bool {
    guard !options.isDisabled, !options.isReadOnly else { return false }
    requested = Set(keys)
    let done = context.change(\.selected, \.selection, to: keys, reason: reason, event: event)
    if !done { requested = nil }
    return done
  }

  private func changed(_ old: ListboxState, _ new: ListboxState) {
    stopCache = nil
    // A selection from outside starts the tab stop over.
    if old.selected != new.selected {
      if requested != Set(new.selected), !focus.isInside { remembered = nil }
      requested = nil
    }
    if options.usesVirtualFocus, let highlighted = new.highlighted { remembered = highlighted }
  }

  fileprivate func focusedItem(_ key: String) {
    focus.isInside = true
    remembered = key
    stopCache = nil
    context.store.update { $0.highlighted = key }
  }

  /// The list itself got focus: it hands it to the option with the tab stop, or keeps it with
  /// virtual focus. An option that isn't rendered takes it once it is.
  fileprivate func focusedRoot() {
    focus.isInside = true
    guard let stop else { return }
    if options.usesVirtualFocus {
      if context.state.highlighted == nil { context.store.update { $0.highlighted = stop } }
    } else {
      context.host.focus(context.ref("item", stop))
    }
  }

  fileprivate func blurred(to other: PartRef?) {
    guard other?.instance != context.id else { return }
    focus.isInside = false
    listbox.resetTyping()
    context.store.update { $0.highlighted = nil }
  }

  fileprivate func hover(_ key: String, _ input: PointerInput) {
    if options.usesVirtualFocus, !options.isDisabled, context.state.highlighted != nil { listbox.hover(key, input) }
  }

  fileprivate func bindItem(_ key: String) -> Cleanup {
    if !hasRevealedSelection, key == stop {
      hasRevealedSelection = true
      if !context.state.selected.isEmpty, options.keepsInView { context.host.reveal(context.ref("item", key)) }
    }
    return listbox.bind(key)
  }

  fileprivate func press(_ key: String, _ event: InputEvent?) {
    guard !options.isDisabled else { return }
    if options.usesVirtualFocus {
      context.host.focus(context.ref("root"))
      listbox.highlight(key, event: event)
    }
    guard options.isMultiple else { return chooseOne(key, event) }
    selection.press(key, togglesPlainPress: activation == .manual, event: event)
  }

  private func chooseOne(_ key: String, _ event: InputEvent?) {
    if options.isDeselectable, isSelected(key) {
      if listbox.canChoose(key) { selection.toggle(key, reason: .itemPress, event: event) }
    } else {
      selection.choose(key, reason: .itemPress, event: event)
    }
  }

  fileprivate func key(_ input: KeyPress) -> Bool {
    guard !options.isDisabled, !input.modifiers.contains(.option) else { return false }
    let current = context.state.highlighted ?? stop
    let event = InputEvent.key(input)
    if input.key == .character("a"), input.modifiers == .command {
      guard options.isMultiple else { return false }
      selection.toggleAll(reason: .listNavigation, event: event)
      return true
    }
    if let step = step(for: input.key) { return navigate(step, input, from: current) }
    if let found = listbox.search(input, from: current) {
      listbox.highlight(found, event: event)
      if activation == .automatic { selection.choose(found, reason: .listNavigation, event: event) }
      return true
    }
    // Space continues a name only while it still matches.
    if input.key == .space { listbox.resetTyping() }
    guard input.key == .space || input.key == .enter, let current else { return false }
    activate(current, input)
    return true
  }

  private func step(for key: Key) -> Listbox.Step? {
    let isVertical = options.orientation == .vertical
    let isReversed = context.host.layoutDirection == .rightToLeft
    switch key {
    case .down where isVertical: return .by(1)
    case .up where isVertical: return .by(-1)
    case .right where !isVertical: return .by(isReversed ? -1 : 1)
    case .left where !isVertical: return .by(isReversed ? 1 : -1)
    case .home: return .first
    case .end: return .last
    case .pageDown where options.handlesPages: return .by(Listbox.page)
    case .pageUp where options.handlesPages: return .by(-Listbox.page)
    default: return nil
    }
  }

  private func navigate(_ step: Listbox.Step, _ input: KeyPress, from current: String?) -> Bool {
    let isExtending = options.isMultiple && input.modifiers.contains(.shift)
    guard let next = listbox.target(of: step, loops: isExtending ? false : nil) else { return false }
    if next != current || context.state.highlighted == nil { listbox.highlight(next, event: .key(input)) }
    if isExtending {
      selection.extend(to: next, from: current, additive: isAdditive(input), reason: .listNavigation, event: .key(input))
    } else if activation == .automatic, !input.modifiers.contains(.command) {
      selection.choose(next, reason: .listNavigation, event: .key(input))
    }
    return true
  }

  /// Whether choosing adds to the selection: always when it waits for Space, else with Command.
  private func isAdditive(_ input: KeyPress) -> Bool { activation == .manual || input.modifiers.contains(.command) }

  private func activate(_ key: String, _ input: KeyPress) {
    let event = InputEvent.key(input)
    if !options.isMultiple {
      chooseOne(key, event)
    } else if input.modifiers.contains(.shift) {
      selection.extend(to: key, additive: isAdditive(input), reason: .itemPress, event: event)
    } else if isAdditive(input) {
      selection.toggle(key, reason: .itemPress, event: event)
    } else {
      selection.choose(key, reason: .itemPress, event: event)
    }
  }
}

/// Lets a behavior made in `init` call back into the api being made.
@MainActor private final class Asker { var body: ([String], ChangeReason, InputEvent?) -> Bool = { _, _, _ in false } }

@MainActor public struct ListboxSlots {
  public typealias Part = Slot<ListboxState, ListboxApi, Void>

  /// The list. Render the options, groups and separators inside it.
  public let root = Part(
    "root", role: { _ in .listbox },
    focus: { part in
      let options = part.api.options
      return options.isDisabled ? .none : options.usesVirtualFocus ? .tabStop : .programmatic
    },
    semantics: { part in
      let options = part.api.options
      return Semantics {
        $0.label = options.label
        $0.labelledBy = options.labelledBy
        $0.isMultiselectable = options.isMultiple
        $0.orientation = options.orientation
        $0.isDisabled = options.isDisabled
        $0.isReadOnly = options.isReadOnly
        $0.isRequired = options.isRequired
        if options.usesVirtualFocus { $0.activeDescendant = part.api.listbox.activeDescendant }
      }
    },
    // An option passes on what it doesn't take, which mustn't be typed twice.
    onKey: { part, input in part.host.focused == part.ref && part.api.key(input) },
    onFocus: { part, input in input.isFocused ? part.api.focusedRoot() : part.api.blurred(to: input.other) })

  /// An option, by its key.
  public let item = Part(
    "item", role: { _ in .option },
    focus: { part in
      let options = part.api.options
      return options.isDisabled || options.usesVirtualFocus ? .none : part.key == part.api.stop ? .tabStop : .programmatic
    },
    semantics: { part in
      var semantics = part.api.listbox.semantics(for: part.key)
      semantics.isSelected = part.api.isSelected(part.key)
      if part.api.options.isDisabled { semantics.isDisabled = true }
      return semantics
    },
    press: { part, event in part.api.press(part.key, event) },
    onKey: { part, input in part.host.focused == part.ref && part.api.key(input) },
    onPointer: { part, input in
      part.api.hover(part.key, input)
      return false
    },
    onFocus: { part, input in input.isFocused ? part.api.focusedItem(part.key) : part.api.blurred(to: input.other) },
    bind: { part in part.api.bindItem(part.key) })

  /// The check in an option, by the option's key.
  public let indicator = Part(
    "indicator", present: { $0.api.options.keepsIndicators || $0.api.isSelected($0.key) },
    semantics: { _ in Semantics { $0.isHidden = true } })

  /// A group, by its key, named by its label's part.
  public let group = Part(
    "group", role: { _ in .group }, semantics: { part in Semantics { $0.labelledBy = part.ref("groupLabel", part.key) } })

  public let groupLabel = Part(
    "groupLabel", role: { _ in .text },
    semantics: { part in
      Semantics {
        for case .group(let group) in part.api.options.items where group.key == part.key { $0.label = group.label }
      }
    })

  public let separator = Part("separator", semantics: { _ in Semantics { $0.isHidden = true } })
}

/// A list of options to choose one or several from, always in view.
@MainActor public let listbox = definePrimitive(
  name: "listbox",
  state: { (options: ListboxOptions) in ListboxState(selected: options.selection.start) },
  sync: { options, state in options.selection.sync(&state.selected) },
  api: ListboxApi.init, slots: ListboxSlots())
