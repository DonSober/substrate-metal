// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/drag-and-drop/tree-reorder.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Rows count from data, and ones inside collapsed items are named rather than left without an element.

import CoreGraphics
import Foundation

/// Lets users reorder and nest a tree's rows by dragging and with the keyboard. The tree is a flat list
/// in reading order, so an item and everything under it are one block. Render `rows`, each indented by
/// its depth; only the drop commits.
///
/// Space or Enter picks a row up; then Up and Down move it between the rows on screen, Left and Right
/// take it out a level and in one, Space or Enter drops it, and Escape, Tab or focus leaving puts it
/// back. A drag goes in a level for every `indent` it goes sideways. An item never takes another's
/// children: where the row below is deeper, the item goes in as deep.
@MainActor public final class TreeReorder {
  public struct Row: Hashable, Sendable {
    public var key: String
    /// From 0.
    public var depth: Int
    public init(_ key: String, depth: Int) {
      self.key = key
      self.depth = depth
    }
  }

  /// The item being moved and the rows as they show now.
  public struct Draft: Equatable, Sendable {
    public var key: String
    /// The item and every row under it.
    public var keys: [String]
    public var rows: [Row]
    /// A pointer is dragging it, rather than the keyboard moving it.
    public var isPointer: Bool
  }

  public struct Change {
    /// `.drag`, `.moveKey` or `.imperative`.
    public var reason: ChangeReason
    public var event: InputEvent?
    public var key: String
    /// Where it went: its parent, or nil at the top, and its place among the parent's children.
    public var parent: String?
    public var index: Int
  }

  public struct Message {
    public var step: MoveStep
    public var key: String
    public var label: String
    /// What its parent is called.
    public var parent: String?
    /// From 1, like `position`, its place among its siblings.
    public var level: Int
    public var position: Int
    public var total: Int
  }

  public struct Options {
    /// How far a drag goes sideways for each level.
    public var indent: CGFloat = 24
    /// The deepest an item and the rows under it can go, from 0.
    public var maxDepth: Int?
    /// Whether a row is inside a collapsed item, so moves pass over it. One that's only scrolled out of
    /// view isn't hidden.
    public var isHidden: (String) -> Bool = { _ in false }
    /// Whether an item can't be picked up. It still moves aside for others.
    public var isDisabled: (String) -> Bool = { _ in false }
    /// Where a row rests, or nil when it isn't on screen. The part's frame by default.
    public var frame: ((String) -> CGRect?)?
    /// Scrolls when a drag nears an edge.
    public var autoScroll: AutoScroll.Options?
    /// A press on a row that didn't move.
    public var onTap: ((String, PointerInput) -> Void)?
    public var label: (String) -> String = { $0 }
    public var message: (Message) -> String = TreeReorder.message
    public init() {}
  }

  public var options: Options
  /// The row a pointer is dragging, to draw above the tree.
  public private(set) var preview: DragPreview?
  private unowned let host: any UIHost
  private let ref: (String) -> PartRef
  private let set: ([Row], Change) -> Bool
  private let drag = Drag()
  private var scroll: AutoScroll?
  private var move: DraftMove<Draft, [Row]>!
  /// The depth the keyboard aims for: where the item started, or where Left and Right last put it, so
  /// moving through a deeper branch doesn't keep it there.
  private var aim = 0

  /// `set` asks for new rows and returns whether they went through.
  public init(host: any UIHost, ref: @escaping (String) -> PartRef, rows: @escaping () -> [Row],
              set: @escaping ([Row], Change) -> Bool, options: Options = Options()) {
    self.host = host
    self.ref = ref
    self.set = set
    self.options = options
    move = DraftMove(
      host: host, value: rows, shown: \.rows,
      rebase: { [unowned self] in rebase($0, $1, $2) },
      commit: { [unowned self] in commit($0.rows, $0.key, $1, $2) },
      say: { [unowned self] outcome, draft, rows in say(outcome == .drop ? .drop : .cancel, draft.key, rows) })
  }

  public nonisolated static func message(_ message: Message) -> String {
    let parent = message.parent.map { " in \($0)" } ?? ""
    let at = "level \(message.level)\(parent), position \(message.position) of \(message.total)"
    return switch message.step {
    case .grab: "Picked up \(message.label), \(at)."
    case .move: "\(message.label), \(at)."
    case .drop: "Dropped \(message.label) at \(at)."
    case .cancel: "Moved \(message.label) back to \(at)."
    }
  }

  // MARK: Reading

  public var draft: Draft? { move.draft }
  /// The rows to render.
  public var rows: [Row] { move.value }
  /// Whether a row is picked up, by itself or under the item that is.
  public func isMoving(_ key: String) -> Bool { draft?.keys.contains(key) ?? false }
  public func isDragging(_ key: String) -> Bool { draft.map { $0.isPointer && $0.keys.contains(key) } ?? false }

  // MARK: Input

  /// Returns whether it handled a key pressed on a row. Every key but Tab is taken while a row is up.
  public func key(_ input: KeyPress, on key: String) -> Bool {
    guard let current = draft else {
      guard PickUpKey.isGrab(input), !input.isShortcut, !input.isRepeat else { return false }
      return grab(key, isPointer: false)
    }
    guard !current.isPointer else { return true }
    let (others, slot, depth) = slots(current)
    switch input.key {
    case .tab:
      cancel()
      return false
    case .space, .enter: if !input.isRepeat { move.drop(.moveKey, .key(input)) }
    case .escape: cancel()
    case _ where input.isShortcut: break
    case .up, .down:
      let step = input.key == .up ? -1 : 1
      var to = slot + step
      while (0...others.count).contains(to), !place(at: to, depth: aim) { to += step }
    case .home: place(at: 0, depth: aim)
    case .end: place(at: others.count, depth: aim)
    default:
      if let inward = input.step(along: .horizontal, host.layoutDirection), place(at: slot, depth: depth + inward) {
        aim = draft.map { slots($0).depth } ?? aim
      }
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
          preview?.offset = sample.translation
          scroll?.onScroll = { [unowned self] _ in follow(sample) }
          scroll?.update(sample.location)
          follow(sample)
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

  /// Focus leaving a row the keyboard picked up puts it back, as Tab does.
  public func focus(_ input: FocusInput, on key: String) {
    guard !input.isFocused, let draft, !draft.isPointer, draft.key == key else { return }
    if let other = input.other, host.isInside(other, ref(key)) { return }
    move.cancel()
  }

  // MARK: From code

  /// Picks a row up, as Space does. Returns whether it did.
  @discardableResult public func grab(_ key: String) -> Bool { grab(key, isPointer: false) }

  /// Moves the picked-up row to `slot` among the other rows that aren't hidden, as near `depth` as fits
  /// there. Returns whether it moved.
  @discardableResult public func place(at slot: Int, depth: Int) -> Bool {
    guard var current = draft else { return false }
    let others = slots(current).others
    let to = max(0, min(others.count, slot))
    let deepest = Self.maxDepth(current.rows, Set(current.keys), options.maxDepth)
    let below = to < others.count ? others[to] : nil
    guard let range = Self.depths(above: to > 0 ? others[to - 1] : nil, below: below, maxDepth: deepest) else { return false }
    let rows = Self.moved(current.rows, current.key, before: below?.key, depth: min(range.upperBound, max(range.lowerBound, depth)))
    guard rows != current.rows else { return false }
    current.rows = rows
    move.change(current)
    say(.move, current.key, rows)
    if !current.isPointer { host.reveal(ref(current.key)) }
    return true
  }

  public func drop(_ event: InputEvent? = nil) { move.drop(.moveKey, event) }

  /// Puts the picked-up row back.
  public func cancel() { drag.isDragging ? drag.cancel() : move.cancel() }

  /// Moves an item and its children before the row `before`, or to the end, at `depth` as near as fits
  /// there, like an "Indent" menu item. Returns whether it went through.
  @discardableResult public func move(_ key: String, before: String?, depth: Int) -> Bool {
    let rows = move.latest
    let next = Self.placed(rows, key, before: before, depth: depth, maxDepth: options.maxDepth)
    guard next != rows, commit(next, key, .imperative, nil) else { return false }
    say(.drop, key, next)
    return true
  }

  // MARK: Rows

  /// The index past the last row under `rows[index]`.
  public nonisolated static func subtreeEnd(_ rows: [Row], _ index: Int) -> Int {
    rows[(index + 1)...].firstIndex { $0.depth <= rows[index].depth } ?? rows.count
  }

  /// The index of a row's parent, and the row's place among the parent's children.
  public nonisolated static func place(of index: Int, in rows: [Row]) -> (parent: Int?, position: Int) {
    var position = 0
    for i in rows[..<index].indices.reversed() {
      if rows[i].depth < rows[index].depth { return (i, position) }
      if rows[i].depth == rows[index].depth { position += 1 }
    }
    return (nil, position)
  }

  /// The depths a block can take between two rows without changing anyone else's parent: no deeper than
  /// the row above's child, and no shallower than the row below, which would adopt it. Nil when
  /// `maxDepth` leaves none.
  nonisolated static func depths(above: Row?, below: Row?, maxDepth: Int? = nil) -> ClosedRange<Int>? {
    let most = min(maxDepth ?? .max, above.map { $0.depth + 1 } ?? 0), least = below?.depth ?? 0
    return least <= most ? least...most : nil
  }

  /// The deepest an item can go so the deepest row under it stays within `limit`.
  private nonisolated static func maxDepth(_ rows: [Row], _ keys: Set<String>, _ limit: Int?) -> Int? {
    let depths = rows.filter { keys.contains($0.key) }.map(\.depth)
    guard let limit, let top = depths.first, let deepest = depths.max() else { return limit }
    return max(0, limit - (deepest - top))
  }

  /// The rows with the block at `key` before the row `before`, or at the end, its children keeping
  /// their depths under it.
  nonisolated static func moved(_ rows: [Row], _ key: String, before: String?, depth: Int) -> [Row] {
    guard let from = rows.firstIndex(where: { $0.key == key }) else { return rows }
    let end = subtreeEnd(rows, from), shift = depth - rows[from].depth
    var rest = Array(rows[..<from] + rows[end...])
    guard let at = before == nil ? rest.count : rest.firstIndex(where: { $0.key == before }) else { return rows }
    rest.insert(contentsOf: rows[from..<end].map { Row($0.key, depth: $0.depth + shift) }, at: at)
    return rest
  }

  /// `moved` with the depth held where the block fits between its new neighbors.
  private nonisolated static func placed(_ rows: [Row], _ key: String, before: String?, depth: Int, maxDepth limit: Int?) -> [Row] {
    guard let from = rows.firstIndex(where: { $0.key == key }) else { return rows }
    let block = Set(rows[from..<subtreeEnd(rows, from)].map(\.key))
    let rest = rows.filter { !block.contains($0.key) }
    guard let at = before == nil ? rest.count : rest.firstIndex(where: { $0.key == before }),
          let range = depths(above: at > 0 ? rest[at - 1] : nil, below: at < rest.count ? rest[at] : nil,
                             maxDepth: maxDepth(rows, block, limit))
    else { return rows }
    return moved(rows, key, before: before, depth: min(range.upperBound, max(range.lowerBound, depth)))
  }

  /// Where the item at `rows[index]` goes among `rest`, the owner's new rows without it: after the
  /// nearest sibling still under the same parent, else first under that parent. Nil when the parent is gone.
  private nonisolated static func anchor(_ rows: [Row], _ index: Int, in rest: [Row]) -> (before: String?, depth: Int)? {
    func key(_ parent: Int?, _ rows: [Row]) -> String? { parent.map { rows[$0].key } }
    func at(_ i: Int) -> String? { rest.indices.contains(i) ? rest[i].key : nil }
    let depth = rows[index].depth, parent = key(place(of: index, in: rows).parent, rows)
    func sibling(_ row: Row) -> Int? {
      guard row.depth == depth, let at = rest.firstIndex(where: { $0.key == row.key }),
            key(place(of: at, in: rest).parent, rest) == parent else { return nil }
      return at
    }
    for row in rows[..<index].reversed().prefix(while: { $0.depth >= depth }) {
      if let found = sibling(row) { return (at(subtreeEnd(rest, found)), rest[found].depth) }
    }
    for row in rows[(index + 1)...].prefix(while: { $0.depth >= depth }) {
      if let found = sibling(row) { return (rest[found].key, rest[found].depth) }
    }
    guard let parent else { return (at(0), 0) }
    return rest.firstIndex { $0.key == parent }.map { (at($0 + 1), rest[$0].depth + 1) }
  }

  // MARK: Private

  private func rebase(_ draft: Draft, _ now: [Row], _ moved: Bool) -> Draft? {
    guard let index = now.firstIndex(where: { $0.key == draft.key }) else { return nil }
    var next = draft
    next.keys = now[index..<Self.subtreeEnd(now, index)].map(\.key)
    next.rows = now
    guard moved, let at = draft.rows.firstIndex(where: { $0.key == draft.key }) else { return next }
    let present = Set(now.map(\.key)), block = Set(next.keys), held = Set(draft.keys)
    // Under the same parent, after the same sibling, wherever the owner moved them. The row that came
    // next is only the fallback.
    let anchor = Self.anchor(draft.rows, at, in: now.filter { !block.contains($0.key) }) ?? (
      draft.rows[at...].first { present.contains($0.key) && !held.contains($0.key) && !block.contains($0.key) }?.key,
      draft.rows[at].depth)
    next.rows = Self.placed(now, draft.key, before: anchor.before, depth: anchor.depth, maxDepth: options.maxDepth)
    return next
  }

  private func commit(_ rows: [Row], _ key: String, _ reason: ChangeReason, _ event: InputEvent?) -> Bool {
    guard let index = rows.firstIndex(where: { $0.key == key }) else { return false }
    let (parent, position) = Self.place(of: index, in: rows)
    return set(rows, Change(reason: reason, event: event, key: key, parent: parent.map { rows[$0].key }, index: position))
  }

  private func grab(_ key: String, isPointer: Bool) -> Bool {
    let rows = move.latest
    guard draft == nil, let index = rows.firstIndex(where: { $0.key == key }), !options.isDisabled(key) else { return false }
    aim = rows[index].depth
    let keys = rows[index..<Self.subtreeEnd(rows, index)].map(\.key)
    move.pickUp(Draft(key: key, keys: keys, rows: rows, isPointer: isPointer))
    say(.grab, key, rows)
    return true
  }

  /// The rows on screen other than the moving block, and the block's slot among them.
  private func slots(_ draft: Draft) -> (others: [Row], slot: Int, depth: Int) {
    let block = Set(draft.keys)
    var others: [Row] = [], slot = 0, depth = 0
    for row in draft.rows {
      if row.key == draft.key { (slot, depth) = (others.count, row.depth) }
      if !block.contains(row.key), !options.isHidden(row.key) { others.append(row) }
    }
    return (others, slot, depth)
  }

  private func follow(_ sample: Drag.Sample) {
    guard let current = draft else { return }
    let frames = slots(current).others.map { frame($0.key) }
    guard let slot = DropPlace.index(frames, at: sample.location, vertical: true) else { return }
    let inward = sample.translation.dx * (host.layoutDirection == .rightToLeft ? -1 : 1)
    place(at: slot, depth: aim + Int(ManipulationGrid.round(Double(inward / options.indent))))
  }

  private func frame(_ key: String) -> CGRect? { options.frame.map { $0(key) } ?? host.frame(of: ref(key)) }

  private func say(_ step: MoveStep, _ key: String, _ rows: [Row]) {
    guard let index = rows.firstIndex(where: { $0.key == key }) else { return }
    let (parent, position) = Self.place(of: index, in: rows), depth = rows[index].depth
    let siblings = rows[(parent.map { $0 + 1 } ?? 0)...].prefix { $0.depth >= depth }.count { $0.depth == depth }
    let message = Message(step: step, key: key, label: options.label(key), parent: parent.map { options.label(rows[$0].key) },
                          level: depth + 1, position: position + 1, total: siblings)
    host.announce(options.message(message), priority: .assertive)
  }
}
