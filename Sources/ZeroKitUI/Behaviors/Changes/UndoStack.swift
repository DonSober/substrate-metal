// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/kernel/undo-stack.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit.

import Foundation

/// An undo stack for any state: a board's columns, a drawing, a text. Record the state after each
/// edit; `undo` and `redo` return the state to show. Edits of one `group` that follow each other
/// quickly join one entry, like a run of typing or a drag's steps.
public struct UndoStack<State> {
  /// How many steps back are kept.
  public var limit: Int
  /// Seconds of pause after which an edit starts a new entry.
  public var groupDelay: Double
  private var entries: [State]
  private var index = 0
  /// The last edit, while more can join its entry.
  private var open: (group: String, time: Double)?

  public init(_ state: State, limit: Int = 100, groupDelay: Double = 0.5) {
    entries = [state]
    self.limit = limit
    self.groupDelay = groupDelay
  }

  public var canUndo: Bool { index > 0 }
  public var canRedo: Bool { index < entries.count - 1 }

  /// Records the state after an edit. Without a group, like "insert", it's an entry of its own.
  public mutating func record(
    _ state: State, group: String? = nil, at time: Double = ProcessInfo.processInfo.systemUptime
  ) {
    entries.removeSubrange((index + 1)...)
    if let group, let open, open.group == group, time - open.time < groupDelay {
      entries[index] = state
    } else {
      entries.append(state)
      if entries.count > limit + 1 { entries.removeFirst() }
      index = entries.count - 1
    }
    open = group.map { ($0, time) }
  }

  /// Ends the open group, so the next edit starts an entry, like after the caret jumps.
  public mutating func seal() { open = nil }

  /// Steps back. Nil at the first entry.
  public mutating func undo() -> State? {
    open = nil
    guard canUndo else { return nil }
    index -= 1
    return entries[index]
  }
  /// Steps forward again. Nil at the last entry.
  public mutating func redo() -> State? {
    open = nil
    guard canRedo else { return nil }
    index += 1
    return entries[index]
  }

  /// Rewrites every entry, for a change that isn't a step of its own.
  public mutating func rewrite(_ update: (State) -> State) { entries = entries.map(update) }

  /// Starts over, like after a value from outside.
  public mutating func reset(to state: State) {
    entries = [state]
    index = 0
    open = nil
  }
}
