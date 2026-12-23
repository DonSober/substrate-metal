// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/focus/collection.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit.

/// How far a key moves in a list.
public enum RovingStep: Hashable, Sendable {
  case by(Int), first, last

  /// Which arrows move focus: Up and Down, Left and Right, or all four, like a rating.
  public enum Arrows: Sendable, Hashable {
    case horizontal, vertical, both
    public init(_ axis: Axis) { self = axis == .horizontal ? .horizontal : .vertical }
  }

  /// The step a key takes, or nil for keys the list leaves alone, like arrows along the other
  /// axis. Left and Right swap right to left.
  public static func of(_ key: Key, arrows: Arrows, direction: LayoutDirection) -> RovingStep? {
    switch key {
    case .home: .first
    case .end: .last
    case .up where arrows != .horizontal: .by(-1)
    case .down where arrows != .horizontal: .by(1)
    case .left where arrows != .vertical: .by(direction == .rightToLeft ? 1 : -1)
    case .right where arrows != .vertical: .by(direction == .rightToLeft ? -1 : 1)
    default: nil
    }
  }

  /// The index the step lands on, wrapping or stopping at the ends. Nil in an empty list.
  public func index(from index: Int, count: Int, loops: Bool) -> Int? {
    guard count > 0 else { return nil }
    switch self {
    case .first: return 0
    case .last: return count - 1
    case .by(let step):
      let next = index + step
      return loops ? ((next % count) + count) % count : min(max(next, 0), count - 1)
    }
  }

  /// Whether the step goes toward the end.
  public var isForward: Bool {
    switch self {
    case .first: false
    case .last: true
    case .by(let step): step > 0
    }
  }
}

/// A text field's caret, for deciding whether the field or the group around it gets an arrow key.
public struct FieldCaret: Hashable, Sendable {
  public var selection: Range<Int>
  public var length: Int
  /// Multi-line text and number fields use Up and Down themselves.
  public var usesUpDown: Bool
  public init(selection: Range<Int>, length: Int, usesUpDown: Bool = false) {
    self.selection = selection
    self.length = length
    self.usesUpDown = usesUpDown
  }

  /// Whether the field keeps a key for its caret. Left and Right leave only from the end they
  /// point at, with nothing selected. Home and End always stay.
  public func keeps(_ key: Key, direction: LayoutDirection) -> Bool {
    switch key {
    case .home, .end: return true
    case .up, .down: return usesUpDown
    case .left, .right:
      guard selection.isEmpty else { return true }
      let isBackward = key == (direction == .rightToLeft ? .right : .left)
      return isBackward ? selection.lowerBound > 0 : selection.upperBound < length
    default: return false
    }
  }
}
