// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/drag-and-drop/transfer.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Lists are an array, whose order the arrows follow, and items that aren't rendered still count.

import CoreGraphics
import Foundation

/// Lets users move items between lists: cards across a board's columns, files between folders. Render
/// each list's items from `lists`, which is the draft while one moves; only the drop commits.
///
/// Space or Enter picks an item up; then Up and Down, Home and End move it in its list, Left and Right
/// to the next list that takes it, Space or Enter drops it, and Escape, Tab or focus leaving puts it
/// back. While a pointer drags, draw `preview`; the item itself shows where it would drop.
@MainActor public final class Transfer {
  public struct List: Equatable, Sendable {
    public var key: String
    public var items: [String]
    public init(_ key: String, _ items: [String]) {
      self.key = key
      self.items = items
    }
  }

  /// The item being moved and where every item is now.
  public struct Draft: Equatable, Sendable {
    public var key: String
    /// Every key moving together, in the order they show.
    public var keys: [String]
    /// The list the picked-up item started in.
    public var from: String
    public var lists: [List]
    /// A pointer is dragging it, rather than the keyboard moving it.
    public var isPointer: Bool
  }

  public struct Change {
    /// `.drag`, `.moveKey` or `.imperative`.
    public var reason: ChangeReason
    public var event: InputEvent?
    /// The picked-up item, and where it went.
    public var key: String
    public var from: String
    public var to: String
    public var index: Int
    /// Every item that moved, with the list it came from.
    public var moved: [(key: String, from: String)]
  }

  public struct Message {
    public var step: MoveStep
    public var key: String
    public var label: String
    public var count: Int
    /// What the list it's in is called.
    public var list: String
    /// From 1.
    public var position: Int
    public var total: Int
  }

  public struct Options {
    /// Whether a list takes an item, like a column at its limit. One that doesn't take every item of a
    /// group is passed over.
    public var accepts: (_ key: String, _ list: String) -> Bool = { _, _ in true }
    /// The keys that move with the one picked up, like the selection when it holds it.
    public var group: (String) -> [String] = { [$0] }
    public var isDisabled: (String) -> Bool = { _ in false }
    /// Where an item rests, or nil when it isn't on screen. The part's frame by default.
    public var frame: ((String) -> CGRect?)?
    /// Scrolls when a drag nears an edge.
    public var autoScroll: AutoScroll.Options?
    /// A press on an item that didn't move.
    public var onTap: ((String, PointerInput) -> Void)?
    public var label: (String) -> String = { $0 }
    public var listLabel: (String) -> String = { $0 }
    public var message: (Message) -> String = Transfer.message
    public init() {}
  }

  public var options: Options
  /// The item a pointer is dragging, to draw above the lists.
  public private(set) var preview: DragPreview?
  private unowned let host: any UIHost
  private let ref: (String) -> PartRef
  private let listFrame: (String) -> CGRect?
  private let set: ([List], Change) -> Bool
  private let source: () -> [List]
  private let drag = Drag()
  private var scroll: AutoScroll?
  private var move: DraftMove<Draft, [List]>!

  /// - Parameters:
  ///   - ref: An item's part.
  ///   - listFrame: Where a list is on screen, which a drag finds it by.
  ///   - lists: Every list, in the order Left and Right go through them.
  ///   - set: Asks for new lists and returns whether they went through.
  public init(host: any UIHost, ref: @escaping (String) -> PartRef, listFrame: @escaping (String) -> CGRect?,
              lists: @escaping () -> [List], set: @escaping ([List], Change) -> Bool, options: Options = Options()) {
    self.host = host
    self.ref = ref
    self.listFrame = listFrame
    self.set = set
    self.options = options
    source = lists
    move = DraftMove(
      host: host, value: lists, shown: \.lists,
      rebase: { [unowned self] in rebase($0, $1, $2) },
      commit: { [unowned self] in commit($0, $1, $2) },
      say: { [unowned self] outcome, draft, lists in say(outcome == .drop ? .drop : .cancel, draft.key, lists, draft.keys.count) })
  }

  public nonisolated static func message(_ message: Message) -> String {
    let at = "\(message.list), position \(message.position) of \(message.total)"
    let label = message.count > 1 ? "\(message.count) items" : message.label
    return switch message.step {
    case .grab: "Picked up \(label), \(at)."
    case .move: "\(label), \(at)."
    case .drop: "Dropped \(label) in \(at)."
    case .cancel: "Moved \(label) back to \(at)."
    }
  }

  // MARK: Reading

  public var draft: Draft? { move.draft }
  /// The lists to render.
  public var lists: [List] { move.value }
  /// Whether an item is being moved, by itself or with its group.
  public func isMoving(_ key: String) -> Bool { draft?.keys.contains(key) ?? false }
  public func isDragging(_ key: String) -> Bool { draft.map { $0.isPointer && $0.keys.contains(key) } ?? false }

  // MARK: Input

  /// Returns whether it handled a key pressed on an item. Every key but Tab is taken while an item is up.
  public func key(_ input: KeyPress, on key: String) -> Bool {
    guard let current = draft else {
      guard PickUpKey.isGrab(input), !input.isShortcut, !input.isRepeat else { return false }
      return grab(key, isPointer: false)
    }
    guard !current.isPointer else { return true }
    guard let at = Self.list(with: current.key, in: current.lists) else { return true }
    let list = current.lists[at]
    // The block's place among the other items in its list.
    let index = list.items.firstIndex(of: current.keys[0]) ?? 0
    switch input.key {
    case .tab:
      cancel()
      return false
    case .space, .enter: if !input.isRepeat { move.drop(.moveKey, .key(input)) }
    case .escape: cancel()
    case .up: moveTo(list.key, index - 1)
    case .down: moveTo(list.key, index + 1)
    case .home: moveTo(list.key, 0)
    case .end: moveTo(list.key, list.items.count)
    default:
      guard !input.isShortcut, let across = input.step(along: .horizontal, host.layoutDirection) else { break }
      // The next list that takes it, at about the same height.
      var next = at + across
      while current.lists.indices.contains(next), !moveTo(current.lists[next].key, index) { next += across }
    }
    return true
  }

  public func pointer(_ input: PointerInput, on key: String) -> Bool {
    drag.pointer(input) {
      guard draft == nil, !options.isDisabled(key) else { return nil }
      return DragGesture(
        threshold: Drag.threshold,
        onStart: { [unowned self] _ in
          let origin = frame(key)
          guard grab(key, isPointer: true) else { return false }
          preview = origin.map { DragPreview(key: key, count: draft?.keys.count ?? 1, origin: $0, offset: .zero) }
          scroll = options.autoScroll.map { AutoScroll(host: host, options: $0) }
          return true
        },
        onMove: { [unowned self] sample in
          let location = sample.location
          preview?.offset = sample.translation
          scroll?.onScroll = { [unowned self] _ in follow(location) }
          scroll?.update(location)
          follow(location)
          host.invalidate()
        },
        onEnd: { [unowned self] sample, isCanceled in
          scroll?.stop()
          scroll = nil
          preview = nil
          isCanceled ? move.cancel() : move.drop(.drag, sample.event)
        },
        onTap: { [unowned self] in options.onTap?(key, $0) })
    }
  }

  /// Focus leaving an item the keyboard picked up puts it back, as Tab does.
  public func focus(_ input: FocusInput, on key: String) {
    guard !input.isFocused, let draft, !draft.isPointer, draft.key == key else { return }
    if let other = input.other, host.isInside(other, ref(key)) { return }
    move.cancel()
  }

  // MARK: From code

  /// Picks an item up, as Space does. Returns whether it did.
  @discardableResult public func grab(_ key: String) -> Bool { grab(key, isPointer: false) }

  /// Moves the picked-up item to `index` in `list`, in the draft. Returns whether it moved.
  @discardableResult public func moveTo(_ list: String, _ index: Int) -> Bool {
    guard var current = draft, takes(current.lists, list, current.keys) else { return false }
    let next = Self.moved(current.lists, current.keys, to: list, index)
    guard next != current.lists else { return false }
    current.lists = next
    move.change(current)
    say(.move, current.key, next, current.keys.count)
    if !current.isPointer { host.reveal(ref(current.key)) }
    return true
  }

  public func drop(_ event: InputEvent? = nil) { move.drop(.moveKey, event) }

  /// Puts the picked-up item back.
  public func cancel() { drag.isDragging ? drag.cancel() : move.cancel() }

  /// Moves an item to `index` in `list` at once, like a "Move to Done" menu item. Returns whether it went through.
  @discardableResult public func move(_ key: String, to list: String, _ index: Int) -> Bool {
    let lists = move.latest
    guard let at = Self.list(with: key, in: lists), takes(lists, list, [key]) else { return false }
    let next = Self.moved(lists, [key], to: list, index), from = lists[at].key
    guard next != lists,
          set(next, Change(reason: .imperative, key: key, from: from, to: list, index: index, moved: [(key, from)]))
    else { return false }
    say(.drop, key, next, 1)
    return true
  }

  // MARK: Lists

  /// The lists with `keys` taken out and put in `list` at `index`, as one block.
  nonisolated static func moved(_ lists: [List], _ keys: [String], to list: String, _ index: Int) -> [List] {
    lists.map { old in
      var next = List(old.key, old.items.filter { !keys.contains($0) })
      if old.key == list { next.items.insert(contentsOf: keys, at: max(0, min(next.items.count, index))) }
      return next
    }
  }

  private nonisolated static func list(with key: String, in lists: [List]) -> Int? { lists.firstIndex { $0.items.contains(key) } }

  /// The lists with `keys` gathered into one block where `key` is in the list at `at`.
  private nonisolated static func gathered(_ lists: [List], _ at: Int, _ key: String, _ keys: [String]) -> [List] {
    guard keys.count > 1 else { return lists }
    return moved(lists, keys, to: lists[at].key, lists[at].items.prefix { $0 != key }.count { !keys.contains($0) })
  }

  // MARK: Private

  private func takes(_ lists: [List], _ list: String, _ keys: [String]) -> Bool {
    guard let items = lists.first(where: { $0.key == list })?.items else { return false }
    return keys.allSatisfy { items.contains($0) || options.accepts($0, list) }
  }

  private func rebase(_ draft: Draft, _ now: [List], _ moved: Bool) -> Draft? {
    guard let from = Self.list(with: draft.key, in: now) else { return nil }
    var next = draft
    next.keys = now.flatMap(\.items).filter(draft.keys.contains)
    next.from = now[from].key
    next.lists = Self.gathered(now, from, draft.key, next.keys)
    guard moved else { return next }
    guard let at = Self.list(with: draft.key, in: draft.lists), takes(now, draft.lists[at].key, next.keys),
          let present = now.first(where: { $0.key == draft.lists[at].key })?.items else { return nil }
    let index = draft.lists[at].items.prefix { $0 != draft.keys[0] }.count(where: present.contains)
    next.lists = Self.moved(now, next.keys, to: draft.lists[at].key, index)
    return next
  }

  private func commit(_ draft: Draft, _ reason: ChangeReason, _ event: InputEvent?) -> Bool {
    guard let to = Self.list(with: draft.key, in: draft.lists) else { return false }
    let moved = source().flatMap { list in list.items.filter(draft.keys.contains).map { (key: $0, from: list.key) } }
    return set(draft.lists, Change(
      reason: reason, event: event, key: draft.key, from: draft.from, to: draft.lists[to].key,
      index: draft.lists[to].items.firstIndex(of: draft.key) ?? 0, moved: moved))
  }

  private func grab(_ key: String, isPointer: Bool) -> Bool {
    let current = move.latest
    guard draft == nil, let at = Self.list(with: key, in: current), !options.isDisabled(key) else { return false }
    let from = current[at].key, group = Set(options.group(key))
    // Keys that are disabled or that its list doesn't take stay behind.
    let keys = current.flatMap(\.items).filter {
      $0 == key || (group.contains($0) && !options.isDisabled($0) && takes(current, from, [$0]))
    }
    let lists = Self.gathered(current, at, key, keys)
    move.pickUp(Draft(key: key, keys: keys, from: from, lists: lists, isPointer: isPointer))
    say(.grab, key, lists, keys.count)
    return true
  }

  private func follow(_ point: CGPoint) {
    guard let current = draft else { return }
    // The list containing the point, else the nearest.
    let near = current.lists.compactMap { list in listFrame(list.key).map { (list: list, distance: $0.manipulationDistance(to: point)) } }
      .min { $0.distance < $1.distance }
    guard let list = near?.list else { return }
    let frames = list.items.filter { !current.keys.contains($0) }.map(frame)
    // A list with none of its items on screen takes it first when it's empty; else it waits for one.
    if let index = frames.isEmpty ? 0 : DropPlace.index(frames, at: point, vertical: true) { moveTo(list.key, index) }
  }

  private func frame(_ key: String) -> CGRect? { options.frame.map { $0(key) } ?? host.frame(of: ref(key)) }

  private func say(_ step: MoveStep, _ key: String, _ lists: [List], _ count: Int) {
    guard let at = Self.list(with: key, in: lists) else { return }
    let message = Message(step: step, key: key, label: options.label(key), count: count, list: options.listLabel(lists[at].key),
                          position: (lists[at].items.firstIndex(of: key) ?? 0) + 1, total: lists[at].items.count)
    host.announce(options.message(message), priority: .assertive)
  }
}
