// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/lists/{listbox-behavior,listbox-engine,listbox-keyboard}.ts and foundation/text/typeahead.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Options always come from data; there are no options known only from being rendered.

import CoreGraphics
import Foundation

/// Options, filtered by a query, and a highlight that moves through them with the keys, the
/// pointer and typing. Listbox, Select, Combobox, Command and Tree are built on it.
///
/// It works on data alone, so a list that renders only the rows in view behaves like one that
/// renders them all. Nothing here chooses an option: see `Selection`, and `highlighted` for the
/// option Enter means.
///
/// **Focus on the options** (`.real`, for lists and menus): the highlighted option has focus.
/// Give options a `.programmatic` focus policy and send their keys to `key`, their focus to
/// `focused`, and their slot's `bind` to `bind`.
///
/// **Focus elsewhere** (`.virtual`, for a text field that filters the list): options have no focus
/// policy. The field sends its keys to `key` first, points its semantics at `activeDescendant`,
/// and calls `refresh` after its text changes. Home, End, Space and typing stay the field's.
/// ```
/// let listbox = Listbox(host: context.host, .init(
///   items: { context.options.items }, query: { context.state.text },
///   highlight: StateLink(context.store, \.highlighted), focus: { .virtual },
///   part: { context.ref("option", $0) }))
/// // The field: onKey: { part, key in part.api.listbox.key(key) }
/// // An option: onPointer: { part, input in part.api.listbox.hover(part.key, input); return false }
/// ```
/// After typing, `move(.first)` highlights the best match, and keeps doing so at each `refresh`.
@MainActor public final class Listbox {
  /// Whether the highlighted option has focus, or something else keeps it.
  public enum Focus: Sendable { case real, virtual }

  public enum Step: Hashable, Sendable {
    /// Down by this many options, or up when negative.
    case by(Int)
    case first, last
  }

  /// How far Page Up and Page Down move, in options.
  public nonisolated static let page = 10

  /// Closures are read each time they're needed. `items` is compared to know when to filter again,
  /// which costs nothing for an array that was kept, so return a stored one.
  @MainActor public struct Configuration {
    public var items: @MainActor () -> [ListEntry]
    /// Options around the data that are never filtered, counted, or found by typing, like "Select
    /// all" before it and "Create…" after it. The keys reach them.
    public var leading: @MainActor () -> [ListItem]
    public var trailing: @MainActor () -> [ListItem]
    /// The text options are filtered by. Blank shows them all.
    public var query: @MainActor () -> String
    public var filter: @MainActor () -> ListFilter
    /// How many options show at most, after filtering.
    public var limit: @MainActor () -> Int?
    /// Where the highlighted option's key is kept. Start it at nil.
    public var highlight: StateLink<String?>
    public var focus: @MainActor () -> Focus
    /// Whether highlighting may move focus now, like while a popup is open.
    public var isActive: @MainActor () -> Bool
    /// Whether arrows go around the ends. Pages always stop there.
    public var loops: @MainActor () -> Bool
    /// Whether the highlight passes over disabled options.
    public var skipsDisabled: @MainActor () -> Bool
    /// Whether an option can't be chosen for a reason beyond its own, like a full selection. It
    /// stays reachable.
    public var isBlocked: @MainActor (ListItem) -> Bool
    /// Whether the highlighted option scrolls into view. The pointer never scrolls it.
    public var keepsInView: @MainActor () -> Bool
    /// Names an option's part.
    public var part: @MainActor (String) -> PartRef
    /// The list. With `.real` focus it holds focus while the focused option is scrolled out of a
    /// list that renders only some, so give it a focus policy and send its keys to `key` too.
    public var container: PartRef?
    /// Runs when the highlight moves, so a virtualized list can scroll to it.
    public var onHighlight: (@MainActor (String?, HighlightDetails) -> Void)?
    /// Runs when the highlight reaches the last option, so more can load.
    public var onEnd: (@MainActor () -> Void)?

    public init(
      items: @escaping @MainActor () -> [ListEntry],
      leading: @escaping @MainActor () -> [ListItem] = { [] },
      trailing: @escaping @MainActor () -> [ListItem] = { [] },
      query: @escaping @MainActor () -> String = { "" },
      filter: @escaping @MainActor () -> ListFilter = { .contains },
      limit: @escaping @MainActor () -> Int? = { nil },
      highlight: StateLink<String?>,
      focus: @escaping @MainActor () -> Focus = { .real },
      isActive: @escaping @MainActor () -> Bool = { true },
      loops: @escaping @MainActor () -> Bool = { true },
      skipsDisabled: @escaping @MainActor () -> Bool = { true },
      isBlocked: @escaping @MainActor (ListItem) -> Bool = { _ in false },
      keepsInView: @escaping @MainActor () -> Bool = { true },
      part: @escaping @MainActor (String) -> PartRef,
      container: PartRef? = nil,
      onHighlight: (@MainActor (String?, HighlightDetails) -> Void)? = nil,
      onEnd: (@MainActor () -> Void)? = nil
    ) {
      self.items = items
      self.leading = leading
      self.trailing = trailing
      self.query = query
      self.filter = filter
      self.limit = limit
      self.highlight = highlight
      self.focus = focus
      self.isActive = isActive
      self.loops = loops
      self.skipsDisabled = skipsDisabled
      self.isBlocked = isBlocked
      self.keepsInView = keepsInView
      self.part = part
      self.container = container
      self.onHighlight = onHighlight
      self.onEnd = onEnd
    }
  }

  public struct HighlightDetails: Hashable, Sendable {
    /// The option's index among those that match, for a virtualizer. -1 for none, or for one
    /// around the data.
    public var index: Int
    public var event: InputEvent?
    public init(index: Int, event: InputEvent? = nil) {
      self.index = index
      self.event = event
    }
  }

  private struct Source {
    var items: [ListEntry]
    var byKey: [String: ListItem]
  }
  private struct Visible {
    var items: [ListEntry]
    var query: String
    var filter: String
    var limit: Int?
    var entries: [ListEntry]
    var flat: [ListItem]
    var index: [String: Int]
  }

  private unowned let host: any UIHost
  private let config: Configuration
  private var source: Source?
  private var visible: Visible?
  /// Counts changes of what's visible, to tell a list about to render anew from one in place.
  private var generation = 0
  private var revealedGeneration: Int?
  private var remembered: [String: ListItem] = [:]
  private var typeahead = TypeBuffer()
  private var typeaheadTimer: Cleanup?
  private var revealFrame: Cleanup?
  /// The end `move` put the highlight at, which `refresh` keeps it at until something else moves it.
  private var placed: Step?
  /// The highlight last scrolled into view, so one that renders again isn't scrolled to again.
  private var shown: String?

  public init(host: any UIHost, _ configuration: Configuration) {
    self.host = host
    config = configuration
  }

  // MARK: Options

  /// The data to render: `items`, narrowed by the query.
  public var entries: [ListEntry] { current.entries }
  /// The options that match, in order, without headings, separators or those around the data.
  public var matches: [ListItem] { current.flat }
  /// How many options match.
  public var count: Int { current.flat.count }
  /// The keys the highlight moves through, in order.
  public var visibleKeys: [String] { navigable.map(\.key) }

  /// An option's index among those that match.
  public func index(of key: String) -> Int? { current.index[key] }
  public func isVisible(_ key: String) -> Bool { index(of: key) != nil || around.contains { $0.key == key } }

  /// An option by key, whether or not it matches now, or as it was when it was last `remember`ed.
  public func item(_ key: String) -> ListItem? {
    data.byKey[key] ?? around.first { $0.key == key } ?? remembered[key]
  }
  /// Keeps an option findable after the data drops it, so a chosen one keeps its label once a
  /// search returns others. Call it as an option is chosen.
  public func remember(_ item: ListItem) { remembered[item.key] = item }

  /// Whether an option is there and may be chosen.
  public func canChoose(_ key: String) -> Bool { canHighlight(key) && item(key).map { !config.isBlocked($0) } ?? false }
  /// Whether the highlight can go to an option: it's visible and isn't disabled.
  public func canHighlight(_ key: String) -> Bool { isVisible(key) && item(key)?.isDisabled == false }

  /// The keys that match and aren't disabled, in one group or all, for selecting everything.
  public func selectableKeys(inGroup group: String? = nil) -> [String] {
    let items = group.map { key in
      entries.first { if case .group(let group) = $0 { group.key == key } else { false } }?.items ?? []
    } ?? matches
    return items.filter { !$0.isDisabled }.map(\.key)
  }

  /// An option's label, disabled state and place in the list. Add whether it's selected.
  public func semantics(for key: String) -> Semantics {
    let item = item(key)
    return Semantics {
      $0.label = item?.label
      $0.isDisabled = item?.isDisabled ?? true
      if let index = index(of: key) {
        $0.position = index + config.leading().count + 1
        $0.setSize = count + around.count
      }
    }
  }

  // MARK: Highlight

  /// The highlighted option while it's visible, so never one the query hid. It's what Enter means.
  public var highlighted: String? { config.highlight.get().flatMap { isVisible($0) ? $0 : nil } }
  /// The highlighted option's part, for the semantics of what keeps focus.
  public var activeDescendant: PartRef? { highlighted.map(config.part) }

  /// Highlights an option, or none. It takes focus when options do, now or once it renders, and
  /// scrolls into view unless the pointer is behind it.
  public func highlight(_ key: String?, event: InputEvent? = nil) {
    placed = nil
    apply(key, event)
  }

  /// Moves the highlight, or clears it when there's nothing to highlight. `.first` and `.last`
  /// stay there at each `refresh` until something else moves the highlight.
  public func move(_ step: Step, event: InputEvent? = nil) {
    if case .by = step { placed = nil } else { placed = step }
    let key = target(of: step)
    if key != config.highlight.get() { apply(key, event) }
  }

  /// Call it after the items or the query changed. Keeps the highlight at the end it was put at,
  /// and drops one whose option is gone.
  public func refresh() {
    if let placed {
      move(placed)
    } else if config.highlight.get() != nil, highlighted == nil {
      clear()
    }
  }

  /// The pointer moved over an option. Highlights it unless it's disabled.
  public func hover(_ key: String, _ input: PointerInput) {
    guard input.phase == .move, input.kind != .touch, key != config.highlight.get(), canHighlight(key) else { return }
    highlight(key, event: .pointer(input))
  }

  /// An option got focus some other way, like from Tab or a press, so the highlight goes there.
  public func focused(_ key: String) {
    guard key != config.highlight.get() else { return }
    placed = nil
    apply(key, nil, takesFocus: false)
  }

  /// The key a step from the highlight lands on, without moving there. Nil when nothing can be
  /// highlighted. From no highlight, a step down lands on the first option and one up on the last.
  public func target(of step: Step, loops: Bool? = nil) -> String? {
    let all = navigable
    let skips = config.skipsDisabled()
    let stops = all.indices.filter { !skips || !all[$0].isDisabled }
    guard let first = stops.first, let last = stops.last else { return nil }
    let key = config.highlight.get()
    let from = key.flatMap { key in all.firstIndex { $0.key == key } }
    switch step {
    case .first: return all[first].key
    case .last: return all[last].key
    case .by(let distance):
      guard let from else { return all[distance > 0 ? first : last].key }
      let loops = loops ?? (config.loops() && abs(distance) == 1)
      var at = stops.firstIndex(of: from) ?? -1
      if at == -1 {
        // From an option that's skipped, like a disabled one that was pressed, count from its place.
        let before = stops.count { $0 < from }
        if !loops, before == (distance > 0 ? stops.count : 0) { return key }
        at = distance > 0 ? before - 1 : before
      }
      let to = at + distance
      let count = stops.count
      return all[stops[loops ? (to % count + count) % count : min(max(to, 0), count - 1)]].key
    }
  }

  // MARK: Input

  /// Moves the highlight for the arrows and pages, and with `.real` focus also for Home, End and
  /// typing an option's name. Returns false for a key it leaves alone, like Enter.
  public func key(_ input: KeyPress) -> Bool {
    var step = Self.step(for: input)
    if config.focus() == .real {
      switch input.key {
      case .home: step = .first
      case .end: step = .last
      default: break
      }
      if let found = search(input) {
        highlight(found, event: .key(input))
        return true
      }
    }
    guard let step else { return false }
    highlight(target(of: step), event: .key(input))
    return true
  }

  /// The step a key takes through any vertical list: the arrows, with Command to the ends;
  /// Control-N and Control-P, as in Mac text fields; and Page Up and Page Down. Home and End are
  /// left out, since a text field keeps them for its caret. Option with an arrow opens and closes
  /// popups, so check for that first.
  public nonisolated static func step(for input: KeyPress) -> Step? {
    switch input.key {
    case .down: input.modifiers.contains(.command) ? .last : .by(1)
    case .up: input.modifiers.contains(.command) ? .first : .by(-1)
    case .pageDown: .by(page)
    case .pageUp: .by(-page)
    case .character("n") where input.modifiers == .control: .by(1)
    case .character("p") where input.modifiers == .control: .by(-1)
    default: nil
    }
  }

  /// Whether a name is being typed, so Space continues it and doesn't activate.
  public var isTyping: Bool { typeahead.isActive }
  public func resetTyping() {
    typeahead = TypeBuffer()
    typeaheadTimer?()
    typeaheadTimer = nil
  }

  /// Adds a key to the name being typed, and returns the enabled option it finds after `from`, or
  /// after the highlighted one. Nil when none matches, or the key types nothing. Typing starts
  /// over after half a second.
  public func search(_ input: KeyPress, from: String? = nil) -> String? {
    switch input.key {
    case .character: break
    case .space where isTyping: break
    default: return nil
    }
    guard input.modifiers.subtracting(.shift).isEmpty, input.characters.count == 1 else { return nil }
    let items = matches
    let start = (from ?? config.highlight.get()).flatMap(index(of:))
    let found = typeahead.type(input.characters, in: items, from: start) {
      !$0.isDisabled && !config.isBlocked($0)
    }
    typeaheadTimer?()
    typeaheadTimer = host.after(0.5) { [weak self] in self?.resetTyping() }
    return found.map { items[$0].key }
  }

  // MARK: Rendering

  /// Joins an option as it renders. Call it from the option slot's `bind` and return its cleanup.
  /// A highlighted option then takes the focus and scroll that waited for it, and one that leaves
  /// the data takes the highlight with it.
  public func bind(_ key: String) -> Cleanup {
    if revealedGeneration == nil {
      _ = current
      revealedGeneration = generation
    }
    if config.highlight.get() == key {
      if shown != key { reveal(key) }
      if config.focus() == .real, config.isActive(), hasFocus { host.focus(config.part(key)) }
    }
    return { [weak self] in self?.unbound(key) }
  }

  /// Whether focus is on the list or one of its options.
  private var hasFocus: Bool {
    guard let focused = host.focused else { return false }
    let option = config.part("")
    return focused == config.container || focused.instance == option.instance && focused.slot == option.slot
  }

  private func unbound(_ key: String) {
    if host.focused == config.part(key), config.isActive(), let container = config.container { host.focus(container) }
    if config.highlight.get() == key, !isVisible(key) { clear() }
  }

  private func clear() {
    config.highlight.set(nil)
    config.onHighlight?(nil, HighlightDetails(index: -1))
  }

  private func apply(_ key: String?, _ event: InputEvent?, takesFocus: Bool = true) {
    config.highlight.set(key)
    config.onHighlight?(key, HighlightDetails(index: key.flatMap(index(of:)) ?? -1, event: event))
    guard let key else { return }
    // Options skipped at the end can't be reached, so the last one left counts.
    if let onEnd = config.onEnd, key == target(of: .last) { onEnd() }
    if takesFocus, config.focus() == .real, config.isActive() { host.focus(config.part(key)) }
    // The pointer is already on the option, and scrolling would slide the next one under it.
    if case .pointer = event { return }
    _ = current
    if generation == revealedGeneration { return reveal(key) }
    // The list is about to render anew, so scroll from where the option sits then.
    revealedGeneration = generation
    revealFrame?()
    revealFrame = host.onFrame { [weak self] _ in
      if let self, let key = config.highlight.get() { reveal(key) }
      return false
    }
  }

  private func reveal(_ key: String) {
    let part = config.part(key)
    guard config.keepsInView(), host.part(part) != nil else { return }
    shown = key
    host.reveal(part)
  }

  // MARK: Data

  private var around: [ListItem] { config.leading() + config.trailing() }
  private var navigable: [ListItem] { config.leading() + current.flat + config.trailing() }

  private var data: Source {
    let items = config.items()
    if let source, source.items == items { return source }
    let new = Source(items: items, byKey: Dictionary(items.allItems.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first }))
    source = new
    return new
  }

  private var current: Visible {
    let (items, query, filter, limit) = (config.items(), config.query(), config.filter(), config.limit())
    if let visible, visible.query == query, visible.filter == filter.id, visible.limit == limit, visible.items == items {
      return visible
    }
    var entries = items.filtered(by: query, filter)
    if let limit { entries = entries.capped(at: max(0, limit)) }
    let flat = entries.allItems
    let new = Visible(
      items: items, query: query, filter: filter.id, limit: limit, entries: entries, flat: flat,
      index: Dictionary(flat.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { first, _ in first }))
    visible = new
    generation += 1
    return new
  }
}

/// A name being typed, as the ARIA practices describe for menus, listboxes and trees: characters
/// build a query, and the next option that starts with it matches. The same character again steps
/// through the options that start with it, unless one starts with the repeated characters, like
/// "Llama" for "ll".
private struct TypeBuffer {
  private var query = ""
  private var lastCharacter = ""
  private var isStepping = false
  var isActive: Bool { !query.isEmpty }

  mutating func type(_ text: String, in items: [ListItem], from current: Int?, where isMatch: (ListItem) -> Bool) -> Int? {
    let folded = foldedForMatching(text)
    let character = folded.isEmpty ? text : folded
    isStepping = character == lastCharacter && (isStepping || query.count == 1)
    lastCharacter = character
    query += character

    func scan(_ prefix: String, from start: Int) -> Int? {
      items.indices.lazy.map { (start + $0) % items.count }
        .first { isMatch(items[$0]) && foldedForMatching(items[$0].label).hasPrefix(prefix) }
    }
    // A new letter starts after the current option; a longer query can stay on it.
    let next = current.map { $0 + 1 } ?? 0
    if isStepping { return scan(query, from: current ?? 0) ?? scan(character, from: next) }
    return scan(query, from: query.count == 1 ? next : current ?? 0)
  }
}
