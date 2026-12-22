// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/drag-and-drop/draft-move.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Focus needs no help: a part keeps it wherever it's rendered.

import CoreGraphics
import Foundation

/// What every move through a draft shares, in a list, a tree or between lists: the draft, which renders
/// as the item moves, a drop that commits it and says where it landed, and a cancel that puts it back.
@MainActor final class DraftMove<Draft, Value: Equatable> {
  enum Outcome { case drop, cancel }

  /// The value as the draft shows it.
  let shown: (Draft) -> Value
  /// The draft over a value the owner changed mid-move: picked up from it again, put where the user
  /// moved it if they did, or nil when the item is gone.
  let rebase: (Draft, _ now: Value, _ moved: Bool) -> Draft?
  /// Commits a moved draft. Returns false when the change was refused.
  let commit: (Draft, ChangeReason, InputEvent?) -> Bool
  let say: (Outcome, Draft, Value) -> Void

  private unowned let host: any UIHost
  private let source: () -> Value
  private let settle: DraftSettle<Value>
  private var held: Draft?
  private var base: Value?
  private var moved = false

  init(host: any UIHost, value: @escaping () -> Value, shown: @escaping (Draft) -> Value,
       rebase: @escaping (Draft, Value, Bool) -> Draft?, commit: @escaping (Draft, ChangeReason, InputEvent?) -> Bool,
       say: @escaping (Outcome, Draft, Value) -> Void) {
    self.host = host
    self.shown = shown
    self.rebase = rebase
    self.commit = commit
    self.say = say
    source = value
    settle = DraftSettle(host: host, value: value)
  }

  /// The value a move starts from: the last drop's while it waits for its owner, else the owner's.
  var latest: Value { settle.value }

  /// The move under way, over the owner's value now.
  var draft: Draft? {
    guard let held else { return nil }
    let now = latest
    if now != base {
      base = now
      self.held = rebase(held, now, moved)
    }
    return self.held
  }

  /// What to render.
  var value: Value { draft.map(shown) ?? latest }

  func pickUp(_ draft: Draft) {
    base = latest
    held = draft
    moved = false
    host.invalidate()
  }

  func change(_ draft: Draft) {
    held = draft
    moved = true
    host.invalidate()
  }

  func drop(_ reason: ChangeReason, _ event: InputEvent?) {
    guard let current = draft else { return }
    held = nil
    host.invalidate()
    let value = shown(current), before = source()
    if value != latest {
      guard commit(current, reason, event) else { return say(.cancel, current, latest) }
      settle.settle(value, before: before)
    }
    say(.drop, current, value)
  }

  func cancel() {
    guard let current = draft else { return }
    held = nil
    host.invalidate()
    say(.cancel, current, latest)
  }
}

/// What happened to an item, for the message screen readers hear.
public enum MoveStep: Sendable { case grab, move, drop, cancel }

/// The keys an item that's picked up answers, whatever it moves through.
enum PickUpKey {
  /// Space and Enter, which pick up and drop. A held one does it once.
  static func isGrab(_ input: KeyPress) -> Bool { input.key == .space || input.key == .enter }
}

/// Where a dragged item goes among the others, by the middles the pointer has passed.
enum DropPlace {
  /// After every item `passed` says it's past. An item with no frame isn't on screen; the ones that are
  /// decide, so a list that draws only some of its items still finds the place.
  static func index(_ frames: [CGRect?], passed: (CGRect) -> Bool) -> Int? {
    let shown = frames.indices.filter { frames[$0] != nil }
    guard let first = shown.first else { return nil }
    let count = shown.count { passed(frames[$0]!) }
    return count == 0 ? first : shown[count - 1] + 1
  }

  static func index(_ frames: [CGRect?], at point: CGPoint, vertical: Bool, reversed: Bool = false) -> Int? {
    index(frames) { vertical ? $0.midY < point.y : reversed ? $0.midX > point.x : $0.midX < point.x }
  }

  /// In a grid: past every item on a row above the pointer, and those on its row whose middle it passed.
  static func gridIndex(_ frames: [CGRect?], at point: CGPoint, reversed: Bool = false) -> Int? {
    index(frames) { frame in
      let passed = reversed ? point.x < frame.midX : point.x > frame.midX
      return point.y > frame.maxY || (point.y >= frame.minY && passed)
    }
  }

  /// How many items the first row of a grid holds, from their tops.
  static func columns(_ tops: [CGFloat]) -> Int { max(1, tops.prefix { abs($0 - tops[0]) < 1 }.count) }
}
