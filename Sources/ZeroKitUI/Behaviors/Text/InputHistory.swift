// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/text/input-history.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. The field says where its caret is.

import Foundation

/// Steps through earlier values with the arrow keys, like a terminal or a chat box: Up brings back
/// the previous value, Down the next, and Down past the newest what was being typed. Edits to a
/// value brought back last until `entries` changes, like after a send.
///
/// Ask it before the field moves its caret, and not while a menu is open or text is being composed.
@MainActor public final class InputHistory<Value: Equatable> {
  public enum Direction: Sendable { case up, down }

  private let entries: @MainActor () -> [Value]
  private let read: @MainActor () -> Value
  private let write: @MainActor (Value, KeyPress) -> Bool
  private let isAtEdge: @MainActor (Direction) -> Bool
  private let id: (@MainActor (Value) -> String)?

  private var seen: [Value] = []
  /// The index shown. `seen.count` is the value being typed.
  private var shown = 0
  private var edits: [Int: Value] = [:]

  /// - Parameters:
  ///   - entries: The earlier values, oldest first.
  ///   - read: What the field shows now.
  ///   - write: Shows a value with the caret at its end, as if it was typed. Returns false when
  ///     the change was canceled.
  ///   - isAtEdge: Whether the caret can't move any further that way: on the first or last line,
  ///     wrapped lines included, with nothing selected. A single line is always at its edge.
  ///   - id: Names a value, like a message's ID, so the one shown keeps its place when `entries`
  ///     changes. Without it, any change starts over.
  public init(
    entries: @escaping @MainActor () -> [Value], read: @escaping @MainActor () -> Value,
    write: @escaping @MainActor (Value, KeyPress) -> Bool, isAtEdge: @escaping @MainActor (Direction) -> Bool = { _ in true },
    id: (@MainActor (Value) -> String)? = nil
  ) {
    self.entries = entries
    self.read = read
    self.write = write
    self.isAtEdge = isAtEdge
    self.id = id
  }

  /// Handles Up and Down, and returns whether it brought back a value.
  public func key(_ input: KeyPress) -> Bool {
    guard input.modifiers.isEmpty, input.key == .up || input.key == .down,
          isAtEdge(input.key == .up ? .up : .down) else { return false }
    let entries = entries()
    if entries != seen {
      if let id { follow(entries, id) } else { reset() }
    }
    let next = shown + (input.key == .up ? -1 : 1)
    guard next >= 0, next <= seen.count else { return false }
    edits[shown] = read()
    guard let value = edits[next] ?? (next < seen.count ? seen[next] : nil), write(value, input) else { return false }
    shown = next
    return true
  }

  /// Starts again from the newest value, and forgets edits to values brought back.
  public func reset() {
    seen = entries()
    shown = seen.count
    edits = [:]
  }

  /// Keeps the value shown, and edits to values brought back, on their IDs.
  private func follow(_ entries: [Value], _ id: @MainActor (Value) -> String) {
    let current = shown < seen.count ? id(seen[shown]) : nil
    let draft = edits[seen.count]
    var edited: [String: Value] = [:]
    for (index, value) in edits where index < seen.count { edited[id(seen[index])] = value }
    seen = entries
    edits = [:]
    for (index, entry) in entries.enumerated() { edits[index] = edited[id(entry)] }
    edits[seen.count] = draft
    shown = current.flatMap { current in seen.firstIndex { id($0) == current } } ?? seen.count
  }
}
