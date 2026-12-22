// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/drag-and-drop/reorder.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Works from data, so items that aren't rendered still count; a drag preview is a frame to draw.

import CoreGraphics
import Foundation

/// Lets users reorder a list or a grid by dragging and with the keyboard. The moving item goes through
/// a draft order, so render the items in `order`; only the drop commits, through `set`, and screen
/// readers hear each step. A group, like the selection, moves as one block.
///
/// Send it the item slot's `onPointer`, `onKey` and `onFocus`. Space or Enter picks an item up; then
/// arrows, Home and End move it, Space or Enter drops it, and Escape, Tab or focus leaving puts it back.
/// While a pointer drags, draw `preview`.
@MainActor public final class Reorder {
  /// How the items run, which picks the arrows and how a drag finds its place.
  public enum Layout: Sendable { case vertical, horizontal, grid }

  /// The item being moved and the order it's in now.
  public struct Draft: Equatable, Sendable {
    public var key: String
    /// Every key moving together, in list order, the picked-up one included.
    public var keys: [String]
    public var order: [String]
    /// A pointer is dragging it, rather than the keyboard moving it.
    public var isPointer: Bool
  }

  public struct Change {
    /// `.drag`, `.moveKey` or `.imperative`.
    public var reason: ChangeReason
    public var event: InputEvent?
  }

  public struct Message {
    public var step: MoveStep
    public var key: String
    public var label: String
    /// How many items move together.
    public var count: Int
    /// From 1.
    public var position: Int
    public var total: Int
  }

  public struct Options {
    public var layout: () -> Layout = { .vertical }
    /// The keys that move with the one picked up, like the selection when it holds it.
    public var group: (String) -> [String] = { [$0] }
    /// Whether an item can't be picked up. It still moves aside for others.
    public var isDisabled: (String) -> Bool = { _ in false }
    /// Where an item rests, or nil when it isn't on screen. The part's frame by default; pass the
    /// layout's own when the renderer animates it.
    public var frame: ((String) -> CGRect?)?
    /// Scrolls when a drag nears an edge.
    public var autoScroll: AutoScroll.Options?
    /// A press on an item that didn't move.
    public var onTap: ((String, PointerInput) -> Void)?
    public var label: (String) -> String = { $0 }
    public var message: (Message) -> String = Reorder.message
    public init() {}
  }

  public var options: Options
  /// The item a pointer is dragging, to draw above the list.
  public private(set) var preview: DragPreview?
  private unowned let host: any UIHost
  private let ref: (String) -> PartRef
  private let set: ([String], Change) -> Bool
  private let drag = Drag()
  private var scroll: AutoScroll?
  private var move: DraftMove<Draft, [String]>!

  /// - Parameters:
  ///   - ref: An item's part.
  ///   - value: The order, as every item's key.
  ///   - set: Asks for a new order and returns whether it went through.
  public init(host: any UIHost, ref: @escaping (String) -> PartRef, value: @escaping () -> [String],
              set: @escaping ([String], Change) -> Bool, options: Options = Options()) {
    self.host = host
    self.ref = ref
    self.set = set
    self.options = options
    move = DraftMove(
      host: host, value: value, shown: \.order,
      rebase: { Self.rebase($0, $1, $2) },
      commit: { set($0.order, Change(reason: $1, event: $2)) },
      say: { [unowned self] outcome, draft, order in say(outcome == .drop ? .drop : .cancel, draft.key, order, draft.keys.count) })
  }

  public nonisolated static func message(_ message: Message) -> String {
    let at = "position \(message.position) of \(message.total)"
    let label = message.count > 1 ? "\(message.count) items" : message.label
    return switch message.step {
    case .grab: "Picked up \(label), \(at)."
    case .move: "\(label), \(at)."
    case .drop: "Dropped \(label) at \(at)."
    case .cancel: "Moved \(label) back to \(at)."
    }
  }

  // MARK: Reading

  /// The move under way.
  public var draft: Draft? { move.draft }
  /// The order to render.
  public var order: [String] { move.value }
  /// Whether an item is picked up, by itself or with its group.
  public func isMoving(_ key: String) -> Bool { draft?.keys.contains(key) ?? false }
  public func isDragging(_ key: String) -> Bool { draft.map { $0.isPointer && $0.keys.contains(key) } ?? false }

  // MARK: Input

  /// Returns whether it handled a key pressed on an item. Every key but Tab is taken while an item is
  /// up, so pass keys on to list navigation only when this returns false.
  public func key(_ input: KeyPress, on key: String) -> Bool {
    guard let current = draft else {
      guard PickUpKey.isGrab(input), !input.isShortcut, !input.isRepeat else { return false }
      return grab(key, isPointer: false)
    }
    guard !current.isPointer else { return true }
    switch input.key {
    case .tab:
      cancel()
      return false
    case .space, .enter: if !input.isRepeat { move.drop(.moveKey, .key(input)) }
    case .escape: cancel()
    case _ where input.isShortcut: break
    default:
      // The block's place among the other items, and how many places there are.
      let index = current.order.firstIndex(of: current.keys[0]) ?? 0
      let count = current.order.count - current.keys.count + 1
      if input.key == .home { moveTo(0) }
      else if input.key == .end { moveTo(count - 1) }
      else if let step = step(input) {
        // A row up or down from the first or last row stays put.
        if abs(step) > 1, !(0..<count).contains(index + step) { break }
        moveTo(min(count - 1, max(0, index + step)))
      }
    }
    return true
  }

  /// Starts a drag once the pointer moves a few points. Wire it on a handle part instead, with the
  /// item's key, to drag by a handle.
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
          scroll?.onScroll = { [unowned self] _ in place(at: location) }
          scroll?.update(location)
          place(at: location)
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

  /// Moves the picked-up item to `index` among the others, in the draft.
  public func moveTo(_ index: Int) {
    guard var current = draft else { return }
    let order = Self.moved(current.order, current.keys, to: index)
    guard order != current.order else { return }
    current.order = order
    move.change(current)
    say(.move, current.key, order, current.keys.count)
    if !current.isPointer { host.reveal(ref(current.key)) }
  }

  public func drop(_ event: InputEvent? = nil) { move.drop(.moveKey, event) }

  /// Puts the picked-up item back.
  public func cancel() { drag.isDragging ? drag.cancel() : move.cancel() }

  /// Moves an item to `index` at once, like a "Move to top" menu item. Returns whether it went through.
  @discardableResult public func move(_ key: String, to index: Int) -> Bool {
    let order = move.latest
    guard order.contains(key) else { return false }
    let next = Self.moved(order, [key], to: index)
    guard next != order, set(next, Change(reason: .imperative)) else { return false }
    say(.drop, key, next, 1)
    return true
  }

  // MARK: Order

  /// The order with `keys` moved to `index` among the rest, as one block in list order.
  nonisolated static func moved(_ order: [String], _ keys: [String], to index: Int) -> [String] {
    let set = Set(keys)
    var rest = order.filter { !set.contains($0) }
    rest.insert(contentsOf: order.filter(set.contains), at: max(0, min(rest.count, index)))
    return rest
  }

  /// The order with `keys` gathered into one block where `key` is.
  nonisolated static func gathered(_ order: [String], _ key: String, _ keys: [String]) -> [String] {
    guard keys.count > 1 else { return order }
    return moved(order, keys, to: order.prefix { $0 != key }.count { !keys.contains($0) })
  }

  private nonisolated static func rebase(_ draft: Draft, _ now: [String], _ moved: Bool) -> Draft? {
    guard now.contains(draft.key) else { return nil }
    var next = draft
    next.keys = now.filter(draft.keys.contains)
    next.order = gathered(now, draft.key, next.keys)
    if moved {
      let present = Set(now)
      next.order = self.moved(next.order, next.keys, to: draft.order.prefix { $0 != draft.keys[0] }.count(where: present.contains))
    }
    return next
  }

  // MARK: Private

  private func grab(_ key: String, isPointer: Bool) -> Bool {
    let current = move.latest
    guard draft == nil, current.contains(key), !options.isDisabled(key) else { return false }
    let group = Set(options.group(key))
    let keys = current.filter { $0 == key || (group.contains($0) && !options.isDisabled($0)) }
    let order = Self.gathered(current, key, keys)
    move.pickUp(Draft(key: key, keys: keys, order: order, isPointer: isPointer))
    say(.grab, key, order, keys.count)
    return true
  }

  private func place(at point: CGPoint) {
    guard let current = draft else { return }
    let frames = current.order.filter { !current.keys.contains($0) }.map(frame)
    let layout = options.layout(), reversed = host.layoutDirection == .rightToLeft
    let index = layout == .grid
      ? DropPlace.gridIndex(frames, at: point, reversed: reversed)
      : DropPlace.index(frames, at: point, vertical: layout == .vertical, reversed: reversed)
    if let index { moveTo(index) }
  }

  /// How far an arrow moves the block: along the line, or in a grid, up and down by a row.
  private func step(_ input: KeyPress) -> Int? {
    let layout = options.layout()
    guard layout == .grid, let arrow = input.arrow, arrow.dy != 0 else {
      return input.step(along: layout == .vertical ? .vertical : .horizontal, host.layoutDirection)
    }
    return Int(arrow.dy) * DropPlace.columns(order.compactMap { frame($0)?.minY })
  }

  private func frame(_ key: String) -> CGRect? { options.frame.map { $0(key) } ?? host.frame(of: ref(key)) }

  private func say(_ step: MoveStep, _ key: String, _ order: [String], _ count: Int) {
    let message = Message(step: step, key: key, label: options.label(key), count: count,
                          position: (order.firstIndex(of: key) ?? -1) + 1, total: order.count)
    host.announce(options.message(message), priority: .assertive)
  }
}
