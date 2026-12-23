// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/direct-manipulation/move.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. The draft is the behavior's, which the renderer reads.

import CoreGraphics
import Foundation

/// A line a dragged item lines up with, drawn while the drag holds it.
public struct SnapGuide: Equatable, Sendable {
  public var from: CGPoint
  public var to: CGPoint
  public init(from: CGPoint, to: CGPoint) {
    self.from = from
    self.to = to
  }
}

/// Moves items in two dimensions: cards on a board, nodes on a canvas. A pointer drags one item, or
/// every selected item with it, through `draft`; the drop commits every position in one change, and
/// Escape puts them back. Option with an arrow nudges. Screen readers hear where each went.
@MainActor public final class Move {
  /// The items a pointer is dragging, and how far.
  public struct Draft: Equatable, Sendable {
    public var keys: [String]
    public var offset: CGVector
    /// The lines `snap` says the items line up with now.
    public var guides: [SnapGuide] = []
  }

  public struct Change {
    /// `.drag`, `.moveKey` or `.imperative`.
    public var reason: ChangeReason
    public var event: InputEvent?
    public init(reason: ChangeReason = .imperative, event: InputEvent? = nil) {
      self.reason = reason
      self.event = event
    }
  }

  public struct Message {
    public var keys: [String]
    /// What the first is called, and where it is now.
    public var label: String
    public var at: CGPoint
  }

  public struct Options {
    /// The keys that move with the one pressed, like the selection when it holds it.
    public var group: (String) -> [String] = { [$0] }
    /// The grid a dropped position lands on, and how far a nudge goes.
    public var step: CGFloat = 1
    /// How far a nudge with Shift goes. Ten steps by default.
    public var largeStep: CGFloat?
    /// Points on screen per unit of position, like a canvas's zoom.
    public var scale: () -> CGFloat = { 1 }
    /// Where an item's position may be: the board less the item's size.
    public var bounds: (String) -> CGRect? = { _ in nil }
    /// Changes a drag's offset on every step, to pull it onto something near. The drop still lands on
    /// `step` and inside `bounds`. The event says which keys are down, like Option to place freely.
    public var snap: ((_ offset: CGVector, _ keys: [String], _ input: PointerInput) -> (offset: CGVector, guides: [SnapGuide]))?
    /// Runs with each draft, and nil when a drag ends, before a drop commits.
    public var onDraftChange: (Draft?) -> Void = { _ in }
    /// A press on an item that didn't move.
    public var onTap: ((String, PointerInput) -> Void)?
    public var isDisabled: (String) -> Bool = { _ in false }
    public var label: (String) -> String = { $0 }
    public var message: (Message) -> String = Move.message
    public init() {}
  }

  public var options: Options
  public private(set) var draft: Draft?
  private unowned let host: any UIHost
  private let positions: () -> [String: CGPoint]
  private let set: ([String: CGPoint], Change) -> Bool
  private let drag = Drag()

  /// `set` asks for new positions and returns whether they went through.
  public init(host: any UIHost, positions: @escaping () -> [String: CGPoint],
              set: @escaping ([String: CGPoint], Change) -> Bool, options: Options = Options()) {
    self.host = host
    self.positions = positions
    self.set = set
    self.options = options
  }

  public nonisolated static func message(_ message: Message) -> String {
    let x = manipulationNumber(message.at.x), y = manipulationNumber(message.at.y)
    return "\(message.keys.count > 1 ? "\(message.keys.count) items" : message.label) moved to \(x), \(y)."
  }

  /// How far to draw an item from its position, or nil while no pointer drags it.
  public func offset(_ key: String) -> CGVector? { draft.flatMap { $0.keys.contains(key) ? $0.offset : nil } }

  /// Moves items by an offset, in one change. Returns whether it went through.
  @discardableResult public func move(_ keys: [String], by offset: CGVector, _ change: Change = Change()) -> Bool {
    let current = positions()
    var next = current
    let round = change.reason == .imperative ? 1 : options.step
    for key in keys {
      let at = current[key] ?? .zero
      var point = CGPoint(x: ManipulationGrid.round(at.x + offset.dx, to: round), y: ManipulationGrid.round(at.y + offset.dy, to: round))
      if let box = options.bounds(key) {
        point.x = min(box.maxX, max(box.minX, point.x))
        point.y = min(box.maxY, max(box.minY, point.y))
      }
      next[key] = point
    }
    guard keys.contains(where: { next[$0] != current[$0] }), set(next, change), let first = keys.first else { return false }
    host.announce(options.message(Message(keys: keys, label: options.label(first), at: next[first]!)), priority: .assertive)
    return true
  }

  @discardableResult public func move(_ key: String, to point: CGPoint, _ change: Change = Change()) -> Bool {
    let at = positions()[key] ?? .zero
    return move([key], by: CGVector(dx: point.x - at.x, dy: point.y - at.y), change)
  }

  /// Option with an arrow nudges the item's group.
  public func key(_ input: KeyPress, on key: String) -> Bool {
    guard let arrow = input.arrow, input.modifiers.contains(.option), !options.isDisabled(key) else { return false }
    let by = input.modifiers.contains(.shift) ? options.largeStep ?? options.step * 10 : options.step
    move(group(key), by: CGVector(dx: arrow.dx * by, dy: arrow.dy * by), Change(reason: .moveKey, event: .key(input)))
    return true
  }

  public func pointer(_ input: PointerInput, on key: String) -> Bool {
    drag.pointer(input) {
      guard !options.isDisabled(key) else { return nil }
      return DragGesture(
        threshold: Drag.threshold,
        onStart: { [unowned self] _ in
          setDraft(Draft(keys: group(key), offset: .zero))
          return true
        },
        onMove: { [unowned self] sample in
          guard let keys = draft?.keys else { return }
          let scale = options.scale()
          let offset = CGVector(dx: sample.translation.dx / scale, dy: sample.translation.dy / scale)
          let snapped = options.snap?(offset, keys, sample.input) ?? (offset: offset, guides: [])
          setDraft(Draft(keys: keys, offset: snapped.offset, guides: snapped.guides))
        },
        onEnd: { [unowned self] sample, isCanceled in
          guard let ended = draft else { return }
          setDraft(nil)
          if !isCanceled, ended.offset != .zero {
            move(ended.keys, by: ended.offset, Change(reason: .drag, event: sample.event))
          }
        },
        onTap: { [unowned self] in options.onTap?(key, $0) })
    }
  }

  /// Puts dragged items back.
  public func cancel() { drag.cancel() }

  private func group(_ key: String) -> [String] { options.group(key).filter { !options.isDisabled($0) } }
  private func setDraft(_ next: Draft?) {
    draft = next
    options.onDraftChange(next)
    host.invalidate()
  }
}

/// A coordinate as it's read aloud: 12, or 12.5.
func manipulationNumber(_ value: CGFloat) -> String {
  value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : "\((value * 100).rounded() / 100)"
}
