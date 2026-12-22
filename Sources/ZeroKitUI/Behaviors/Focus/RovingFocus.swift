// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/focus/{roving-focus,move-wait,collection}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Items come from data, so one that
// is not rendered yet can be moved to, and the stop is worked out when asked rather than stored.

import CoreGraphics
import Foundation

/// An item of a roving group, as its owner's data has it.
public struct RovingItem: Hashable, Sendable {
  public var key: String
  /// Can't be activated. Enabled items take the stop first; disabled ones still take focus.
  public var isDisabled: Bool
  /// Whether it can take focus. Arrows skip an item that can't.
  public var isFocusable: Bool
  public init(_ key: String, isDisabled: Bool = false, isFocusable: Bool = true) {
    self.key = key
    self.isDisabled = isDisabled
    self.isFocusable = isFocusable
  }
}

/// A move to a part that isn't rendered yet. It holds only while the person stays put.
@MainActor struct WaitingMove {
  private let from: PartRef?
  private let input: ChangeSource
  init(_ host: any UIHost) {
    from = host.focused
    input = host.lastInput
  }
  /// Focus is where the move left it, or was dropped because that part left the tree.
  func holds(in host: any UIHost) -> Bool {
    guard host.lastInput == input else { return false }
    if host.focused == from { return true }
    return host.focused == nil && from.flatMap(host.part) == nil
  }
}

/// One Tab stop for many items, and keys that move between them, as toolbars, tabs, listboxes,
/// menus and trees need.
///
/// Make one in a primitive's api, or anywhere with a host, and wire each item's part to it: its
/// `focus` to `policy`, `onKey` to `key`, `onFocus` to `focusChanged` and `bind` to `bind`.
///
/// The stop is on the item focused last when the group remembers, or on the one that has focus,
/// else on the first preferred enabled item, the first enabled one, or the first that can take
/// focus. Only rendered items hold it, so a list scrolled away from its current item stays
/// reachable.
@MainActor public final class RovingFocus {
  /// What a key press did. At an end without looping, `to` is `from`.
  public struct Move: Hashable, Sendable {
    public var from: String
    public var to: String
    /// Shift was held, so a list can extend its selection.
    public var isExtending: Bool
    public var didMove: Bool { from != to }
  }
  /// What a custom `move` gets besides the key.
  public struct MoveContext {
    public var from: RovingItem
    /// The items that can take focus, in order, rendered or not.
    public var items: [RovingItem]
    public var direction: LayoutDirection
    /// Where an item is on screen. Nil when it isn't rendered.
    public var frame: @MainActor (String) -> CGRect?
  }
  /// The key to move to, or nil to leave the press alone. It may name an item that isn't
  /// rendered, or isn't in `items` until it is, like next month's first day.
  public typealias CustomMove = @MainActor (KeyPress, MoveContext) -> String?

  private unowned let host: any UIHost
  private let items: @MainActor () -> [RovingItem]
  private let ref: @MainActor (String) -> PartRef
  private let arrows: @MainActor () -> RovingStep.Arrows
  private let loops: @MainActor () -> Bool
  private let remembers: Bool
  private let preferred: @MainActor () -> Set<String>
  private let move: CustomMove?
  private let reveal: (@MainActor (String) -> Void)?

  private var bound: Set<String> = []
  private var remembered: String?
  private var waiting: (key: String, move: WaitingMove)?
  /// Asked for by every rendered item, so it's worked out again only when what it's from changes.
  private var cache: (items: [RovingItem], index: [String: Int])?
  private var found: (held: String?, preferred: Set<String>, stop: String?)?

  /// - Parameters:
  ///   - items: Every item in order, rendered or not.
  ///   - ref: The part an item is drawn as.
  ///   - arrows: Which arrows move, when there's no `move`.
  ///   - remembers: Whether the item focused last keeps the stop, like a toolbar, rather than the
  ///     preferred one, like tabs.
  ///   - preferred: Items that take the stop before focus has been in the group, like the
  ///     selected tab.
  ///   - move: Replaces the arrows, Home and End, for any other shape, like `SpatialMove`.
  ///   - reveal: Scrolls to an item that isn't rendered. It takes focus once it is, unless the
  ///     person goes elsewhere first.
  public init(
    host: any UIHost, items: @escaping @MainActor () -> [RovingItem], ref: @escaping @MainActor (String) -> PartRef,
    arrows: @escaping @MainActor () -> RovingStep.Arrows = { .vertical }, loops: @escaping @MainActor () -> Bool = { false },
    remembers: Bool = true, preferred: @escaping @MainActor () -> Set<String> = { [] }, move: CustomMove? = nil,
    reveal: (@MainActor (String) -> Void)? = nil
  ) {
    self.host = host
    self.items = items
    self.ref = ref
    self.arrows = arrows
    self.loops = loops
    self.remembers = remembers
    self.preferred = preferred
    self.move = move
    self.reveal = reveal
  }

  // MARK: The stop

  /// The item that holds the Tab stop.
  public var stop: String? {
    let (items, index) = current()
    let held = remembers ? remembered : focusedKey(index)
    let preferred = preferred()
    if let found, found.held == held, found.preferred == preferred { return found.stop }
    let stop = Self.stop(in: items, index: index, bound: bound, held: held, preferred: preferred)
    found = (held, preferred, stop)
    return stop
  }

  /// An item part's focus policy.
  public func policy(_ key: String) -> FocusPolicy {
    guard item(key)?.isFocusable ?? false else { return .none }
    return stop == key ? .tabStop : .programmatic
  }

  /// The item focus is on now.
  public var focused: String? { focusedKey(current().index) }

  /// Moves the stop as if focus had landed on an item whose focus went elsewhere, like a menubar
  /// trigger whose menu took it. Does nothing in a group that doesn't remember.
  public func remember(_ key: String) { if remembers { remembered = key } }
  /// Starts over from the preferred item.
  public func forget() { remembered = nil }

  private static func stop(
    in items: [RovingItem], index: [String: Int], bound: Set<String>, held: String?, preferred: Set<String>
  ) -> String? {
    // Before anything renders, every item counts.
    func isCandidate(_ item: RovingItem) -> Bool { item.isFocusable && (bound.isEmpty || bound.contains(item.key)) }
    if let held, let at = index[held], isCandidate(items[at]) { return held }
    var firstEnabled: String?
    var firstFocusable: String?
    for item in items where isCandidate(item) {
      if firstFocusable == nil { firstFocusable = item.key }
      guard !item.isDisabled else { continue }
      if preferred.contains(item.key) { return item.key }
      if firstEnabled == nil { firstEnabled = item.key }
    }
    return firstEnabled ?? firstFocusable
  }

  private func current() -> (items: [RovingItem], index: [String: Int]) {
    let items = items()
    if let cache, cache.items == items { return cache }
    let next = (items, Dictionary(items.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { first, _ in first }))
    cache = next
    found = nil
    return next
  }
  private func item(_ key: String) -> RovingItem? {
    let (items, index) = current()
    return index[key].map { items[$0] }
  }
  private func focusedKey(_ index: [String: Int]) -> String? {
    guard let focused = host.focused, index[focused.key] != nil, ref(focused.key) == focused else { return nil }
    return focused.key
  }

  // MARK: Wiring

  /// An item's part was rendered. Call it from the slot's `bind` and return its cleanup.
  public func bind(_ key: String) -> Cleanup {
    bound.insert(key)
    found = nil
    if let waiting, waiting.key == key {
      if !waiting.move.holds(in: host) || focusRendered(key) { self.waiting = nil }
    }
    return { [weak self] in
      self?.bound.remove(key)
      self?.found = nil
    }
  }

  /// An item's part gained or lost focus.
  public func focusChanged(_ key: String, _ input: FocusInput) {
    guard input.isFocused else { return }
    waiting = nil
    remember(key)
  }

  /// Moves focus for a key pressed on an item. Nil when the key isn't the group's.
  @discardableResult public func key(_ input: KeyPress, on key: String) -> Move? {
    guard !input.modifiers.contains(.option), let from = item(key), from.isFocusable else { return nil }
    let to: String
    if let move {
      let context = MoveContext(from: from, items: current().items.filter(\.isFocusable), direction: host.layoutDirection) {
        [host, ref] in host.frame(of: ref($0))
      }
      guard let next = move(input, context) else { return nil }
      to = next
    } else {
      guard input.modifiers.isDisjoint(with: [.control, .command]),
            let step = RovingStep.of(input.key, arrows: arrows(), direction: host.layoutDirection) else { return nil }
      let items = current().items.filter(\.isFocusable)
      guard let at = items.firstIndex(where: { $0.key == key }),
            let next = step.index(from: at, count: items.count, loops: loops()) else { return nil }
      to = items[next].key
    }
    waiting = nil
    if to != key { go(to) }
    return Move(from: key, to: to, isExtending: input.modifiers.contains(.shift))
  }

  /// Focuses an item, or the one with the stop. One that isn't rendered is revealed, and takes
  /// focus once it is.
  public func focus(_ key: String? = nil) {
    waiting = nil
    if let key = key ?? stop { go(key) }
  }

  private func go(_ key: String) {
    if focusRendered(key) { return }
    waiting = (key, WaitingMove(host))
    reveal?(key)
  }
  private func focusRendered(_ key: String) -> Bool {
    let ref = ref(key)
    guard host.part(ref) != nil, host.focus(ref) else { return false }
    host.reveal(ref)
    return true
  }
}
