// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/focus/grid-focus.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit.

import Foundation

/// A cell, by its row and column from 0.
public struct GridCell: Hashable, Sendable {
  public var row: Int
  public var column: Int
  public init(row: Int, column: Int) {
    self.row = row
    self.column = column
  }
}

/// One Tab stop for a grid, moved by row and column: arrows go a cell, Home and End to the row's
/// ends, or with Command or Control the grid's, Page Up and Page Down a page. It works by index,
/// so it moves to cells that aren't rendered: `reveal` scrolls them in, and focus lands once they
/// bind.
///
/// Wire each cell's part: `focus` to `policy`, `onKey` to `key`, `onFocus` to `focusChanged`,
/// `bind` to `bind`. A press focuses the cell, which makes it active.
@MainActor public final class GridFocus {
  /// How and from where the active cell moved.
  public struct Move {
    public var from: GridCell?
    public var to: GridCell
    public var reason: ChangeReason
    public var event: InputEvent?
    /// Shift was held, so a grid can extend its selection.
    public var isExtending: Bool
  }

  private unowned let host: any UIHost
  private let rows: @MainActor () -> Int
  private let columns: @MainActor () -> Int
  private let ref: @MainActor (GridCell) -> PartRef
  private let pageSize: @MainActor () -> Int
  private let isDisabled: @MainActor (GridCell) -> Bool
  private let reveal: (@MainActor (GridCell) -> Void)?
  private let onMove: (@MainActor (Move) -> Void)?

  private var current: GridCell?
  private var bound: Set<GridCell> = []
  private var waiting: (cell: GridCell, before: GridCell?, move: WaitingMove)?
  private var firstBound: GridCell?

  /// - Parameters:
  ///   - rows: How many rows there are, rendered or not.
  ///   - pageSize: How many rows Page Up and Page Down move, usually how many show.
  ///   - isDisabled: Cells that can't take focus. The arrows skip them.
  ///   - reveal: Scrolls to a cell before focus moves to it.
  ///   - onMove: Runs after the active cell moves.
  public init(
    host: any UIHost, rows: @escaping @MainActor () -> Int, columns: @escaping @MainActor () -> Int,
    ref: @escaping @MainActor (GridCell) -> PartRef, pageSize: @escaping @MainActor () -> Int = { 10 },
    isDisabled: @escaping @MainActor (GridCell) -> Bool = { _ in false },
    reveal: (@MainActor (GridCell) -> Void)? = nil, onMove: (@MainActor (Move) -> Void)? = nil
  ) {
    self.host = host
    self.rows = rows
    self.columns = columns
    self.ref = ref
    self.pageSize = pageSize
    self.isDisabled = isDisabled
    self.reveal = reveal
    self.onMove = onMove
  }

  /// The active cell, or nil before the grid is entered. While focus waits for a cell to render,
  /// it's that cell; when the person goes elsewhere first, it's the one they left.
  public var active: GridCell? {
    if let waiting, !waiting.move.holds(in: host) { giveUp(waiting.before) }
    return current
  }

  /// A cell part's focus policy. The active cell has the Tab stop while it's rendered, else the
  /// first rendered cell that can take focus does.
  public func policy(_ cell: GridCell) -> FocusPolicy {
    guard isAllowed(cell) else { return .none }
    return stop == cell ? .tabStop : .programmatic
  }

  private var stop: GridCell? {
    if let active, bound.contains(active), isAllowed(active) { return active }
    if bound.isEmpty { return end(forward: true) }
    if firstBound.map(isAllowed) != true {
      firstBound = bound.filter(isAllowed).min { ($0.row, $0.column) < ($1.row, $1.column) }
    }
    return firstBound
  }

  /// A cell was rendered. Call it from the slot's `bind` and return its cleanup.
  public func bind(_ cell: GridCell) -> Cleanup {
    bound.insert(cell)
    firstBound = nil
    if let waiting, waiting.cell == cell {
      if !waiting.move.holds(in: host) { giveUp(waiting.before) } else if focusRendered(cell) { self.waiting = nil }
    }
    return { [weak self] in
      self?.bound.remove(cell)
      self?.firstBound = nil
    }
  }

  /// A cell's part gained or lost focus.
  public func focusChanged(_ cell: GridCell, _ input: FocusInput) {
    guard input.isFocused else { return }
    waiting = nil
    guard current != cell else { return }
    let from = current
    current = cell
    // Tab entering the grid isn't a move, but a press on a cell is.
    if input.source != .keyboard, input.source != .programmatic {
      onMove?(Move(from: from, to: cell, reason: .itemPress, event: .focus(input), isExtending: false))
    }
  }

  /// Makes a cell active and focuses it, now or once it renders. False for a cell that can't
  /// take focus.
  @discardableResult public func focus(
    _ cell: GridCell, reason: ChangeReason = .imperative, event: InputEvent? = nil, isExtending: Bool = false
  ) -> Bool {
    guard isAllowed(cell) else { return false }
    let from = active
    let before = waiting?.before ?? from
    waiting = nil
    current = cell
    reveal?(cell)
    if !focusRendered(cell) { waiting = (cell, before, WaitingMove(host)) }
    host.invalidate()
    if from != cell { onMove?(Move(from: from, to: cell, reason: reason, event: event, isExtending: isExtending)) }
    return true
  }

  /// Handles a key pressed on a cell. An arrow at the grid's edge counts, though nothing moves.
  public func key(_ input: KeyPress) -> Bool {
    guard !input.modifiers.contains(.option), let from = active ?? stop else { return false }
    let isFar = !input.modifiers.isDisjoint(with: [.command, .control])
    let forward = host.layoutDirection == .rightToLeft ? -1 : 1
    let to: GridCell?
    switch input.key {
    case .up where !isFar: to = step(from, -1, 0)
    case .down where !isFar: to = step(from, 1, 0)
    case .left where !isFar: to = step(from, 0, -forward)
    case .right where !isFar: to = step(from, 0, forward)
    case .home: to = isFar ? end(forward: true) : step(GridCell(row: from.row, column: -1), 0, 1)
    case .end: to = isFar ? end(forward: false) : step(GridCell(row: from.row, column: columns()), 0, -1)
    case .pageUp: to = step(GridCell(row: max(0, from.row - pageSize()) + 1, column: from.column), -1, 0)
    case .pageDown: to = step(GridCell(row: min(rows() - 1, from.row + pageSize()) - 1, column: from.column), 1, 0)
    default: to = nil
    }
    guard let to else { return false }
    return focus(to, reason: .listNavigation, event: .key(input), isExtending: input.modifiers.contains(.shift))
  }

  private func giveUp(_ before: GridCell?) {
    waiting = nil
    current = before.flatMap { bound.contains($0) ? $0 : nil }
  }
  private func focusRendered(_ cell: GridCell) -> Bool {
    let ref = ref(cell)
    guard host.part(ref) != nil, host.focus(ref) else { return false }
    host.reveal(ref)
    return true
  }
  private func isInside(_ cell: GridCell) -> Bool {
    cell.row >= 0 && cell.column >= 0 && cell.row < rows() && cell.column < columns()
  }
  private func isAllowed(_ cell: GridCell) -> Bool { isInside(cell) && !isDisabled(cell) }

  /// The nearest allowed cell going one way, or `cell` itself.
  private func step(_ cell: GridCell, _ rowStep: Int, _ columnStep: Int) -> GridCell {
    var next = GridCell(row: cell.row + rowStep, column: cell.column + columnStep)
    while isInside(next) {
      if !isDisabled(next) { return next }
      next.row += rowStep
      next.column += columnStep
    }
    return cell
  }
  /// The first allowed cell or the last, row by row: a month's first and last rows may not be full.
  private func end(forward: Bool) -> GridCell? {
    let column = forward ? -1 : columns()
    for index in 0..<max(0, rows()) {
      let cell = step(GridCell(row: forward ? index : rows() - 1 - index, column: column), 0, forward ? 1 : -1)
      if cell.column != column { return cell }
    }
    return nil
  }
}
