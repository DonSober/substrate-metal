// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/selection/cell-range.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Takes the grid's focus as closures and finds the cell under a drag through its owner.

import CoreGraphics
import Foundation

/// Selecting a rectangle of cells, as a spreadsheet does: Shift with the arrows grows it from the
/// active cell, a drag paints it, Shift with a click stretches it, and Space with Shift or Control
/// takes whole rows or columns.
///
/// It works by index beside whatever keeps the grid's active cell, so a range reaches rows that
/// aren't rendered. Send it a cell's keys and pointer input in place of the grid's own; keys that
/// aren't about ranges go on to the grid through `move`, and drop the range.
@MainActor public final class CellSelection {
  public typealias Cell = CellRange.Cell

  /// The grid's side of it.
  @MainActor public struct Grid {
    public var rows: @MainActor () -> Int
    public var columns: @MainActor () -> Int
    /// The cell that has the tab stop, or nil before the grid is entered.
    public var active: @MainActor () -> Cell?
    /// Makes a pressed cell active and focuses it.
    public var focus: @MainActor (Cell, InputEvent?) -> Void
    /// Moves the active cell for a key, and returns whether it took the key.
    public var move: @MainActor (KeyPress) -> Bool
    /// The cell under a point in the canvas, for drags.
    public var cell: @MainActor (CGPoint) -> Cell?
    /// Scrolls a cell the range grows to into view.
    public var reveal: @MainActor (Cell) -> Void
    /// Hears where a drag is, and nil when it ends, to scroll near the edges. Call `repaint` after
    /// scrolling, since the pointer is then over another cell.
    public var onDrag: @MainActor (CGPoint?) -> Void
    public init(
      rows: @escaping @MainActor () -> Int, columns: @escaping @MainActor () -> Int,
      active: @escaping @MainActor () -> Cell?,
      focus: @escaping @MainActor (Cell, InputEvent?) -> Void,
      move: @escaping @MainActor (KeyPress) -> Bool,
      cell: @escaping @MainActor (CGPoint) -> Cell?,
      reveal: @escaping @MainActor (Cell) -> Void = { _ in },
      onDrag: @escaping @MainActor (CGPoint?) -> Void = { _ in }
    ) {
      self.rows = rows
      self.columns = columns
      self.active = active
      self.focus = focus
      self.move = move
      self.cell = cell
      self.reveal = reveal
      self.onDrag = onDrag
    }
  }

  private unowned let host: any UIHost
  private let grid: Grid
  private let current: @MainActor () -> CellRange?
  private let set: @MainActor (CellRange?, ChangeReason, InputEvent?) -> Bool
  private let message: (CellRange) -> String
  private var drag: (cell: Cell, input: PointerInput)?

  /// - Parameters:
  ///   - range: The range now, or nil when only the active cell is selected.
  ///   - set: Asks for a new one, and returns false when refused.
  ///   - message: What VoiceOver says after the keyboard changes it.
  public init(
    host: any UIHost, grid: Grid, range: @escaping @MainActor () -> CellRange?,
    set: @escaping @MainActor (CellRange?, ChangeReason, InputEvent?) -> Bool,
    message: @escaping (CellRange) -> String = cellRangeMessage
  ) {
    self.host = host
    self.grid = grid
    current = range
    self.set = set
    self.message = message
  }

  /// The range, or the active cell alone. Nil before the grid is entered.
  public var selected: CellRange? { current() ?? grid.active().map(CellRange.init) }

  /// Selects a range, kept inside the grid, or nil for the active cell alone. Returns false when
  /// nothing changed.
  @discardableResult public func select(_ range: CellRange?, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    let next = range.map { CellRange(anchor: clamp($0.anchor), end: clamp($0.end)) }
    return next != current() && set(next, reason, event)
  }
  @discardableResult public func selectAll(reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    select(everything, reason: reason, event: event)
  }
  @discardableResult public func selectRows(_ from: Int, _ to: Int? = nil, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    select(rows(from, to ?? from), reason: reason, event: event)
  }
  @discardableResult public func selectColumns(_ from: Int, _ to: Int? = nil, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    select(columns(from, to ?? from), reason: reason, event: event)
  }

  /// The range's text, read cell by cell, for the pasteboard.
  public func text(_ read: (Cell) -> String) -> String {
    guard let selected else { return "" }
    return cellsToText(selected.rows.map { row in selected.columns.map { read(Cell(row: row, column: $0)) } })
  }

  /// A key pressed on a cell. Shift with an arrow grows the range a cell, with Command or Control
  /// to the grid's edge, and with Home or End to the row's ends. Shift-Space takes the rows,
  /// Control-Space the columns, Command-A every cell, and Escape goes back to the active cell.
  public func key(_ input: KeyPress) -> Bool {
    guard !input.modifiers.contains(.option) else { return false }
    let active = grid.active() ?? Cell(row: 0, column: 0)
    let range = current()
    let isShifted = input.modifiers.contains(.shift)
    let isFar = !input.modifiers.isDisjoint(with: [.command, .control])
    switch input.key {
    case .character("a") where isFar && !isShifted:
      return take(everything, input)
    case .space where isShifted && !isFar:
      let taken = range?.rows ?? active.row...active.row
      return take(rows(taken.lowerBound, taken.upperBound), input)
    case .space where isFar && !isShifted:
      let taken = range?.columns ?? active.column...active.column
      return take(columns(taken.lowerBound, taken.upperBound), input)
    case .escape where range != nil:
      return take(nil, input)
    default:
      break
    }
    if isShifted, let to = target(input.key, from: range?.end ?? active, isFar: isFar) {
      let next = CellRange(anchor: range?.anchor ?? active, end: clamp(to))
      grid.reveal(next.end)
      return take(next.anchor == next.end ? nil : next, input)
    }
    guard grid.move(input) else { return false }
    select(nil, reason: .listNavigation, event: .key(input))
    return true
  }

  /// Pointer input on a cell. A press makes the cell active and a drag paints the range to the cell
  /// under the pointer; Shift stretches the range instead. Returns true for a press it takes.
  public func pointer(_ input: PointerInput, on cell: Cell) -> Bool {
    switch input.phase {
    case .down:
      guard input.button == 0 else { return false }
      if input.modifiers.contains(.shift), let active = grid.active() {
        select(CellRange(anchor: current()?.anchor ?? active, end: cell), reason: .itemPress, event: .pointer(input))
        return true
      }
      grid.focus(cell, .pointer(input))
      select(nil, reason: .itemPress, event: .pointer(input))
      drag = (cell, input)
      return true
    case .move:
      guard drag != nil else { return false }
      drag?.input = input
      grid.onDrag(input.location)
      repaint()
      return true
    case .up, .cancel:
      guard drag != nil else { return false }
      drag = nil
      grid.onDrag(nil)
      return true
    case .enter, .leave:
      return false
    }
  }

  /// Paints the range to the cell now under a drag's pointer, like after the grid scrolled under it.
  public func repaint() {
    guard let drag, let hit = grid.cell(drag.input.location) else { return }
    select(hit == drag.cell ? nil : CellRange(anchor: drag.cell, end: hit), reason: .drag, event: .pointer(drag.input))
  }

  private var last: Cell { Cell(row: grid.rows() - 1, column: grid.columns() - 1) }
  private var everything: CellRange { CellRange(anchor: Cell(row: 0, column: 0), end: last) }
  private func rows(_ from: Int, _ to: Int) -> CellRange {
    CellRange(anchor: Cell(row: from, column: 0), end: Cell(row: to, column: last.column))
  }
  private func columns(_ from: Int, _ to: Int) -> CellRange {
    CellRange(anchor: Cell(row: 0, column: from), end: Cell(row: last.row, column: to))
  }
  private func clamp(_ cell: Cell) -> Cell {
    Cell(row: max(0, min(last.row, cell.row)), column: max(0, min(last.column, cell.column)))
  }

  private func take(_ range: CellRange?, _ input: KeyPress) -> Bool {
    if select(range, reason: .listNavigation, event: .key(input)), let heard = range ?? grid.active().map(CellRange.init) {
      host.announce(message(heard))
    }
    return true
  }

  private func target(_ key: Key, from cell: Cell, isFar: Bool) -> Cell? {
    var to = cell
    switch (key, host.layoutDirection) {
    case (.up, _): to.row = isFar ? 0 : cell.row - 1
    case (.down, _): to.row = isFar ? last.row : cell.row + 1
    case (.left, .leftToRight), (.right, .rightToLeft): to.column = isFar ? 0 : cell.column - 1
    case (.right, .leftToRight), (.left, .rightToLeft): to.column = isFar ? last.column : cell.column + 1
    case (.home, _): to = Cell(row: isFar ? 0 : cell.row, column: 0)
    case (.end, _): to = Cell(row: isFar ? last.row : cell.row, column: last.column)
    default: return nil
    }
    return to
  }
}
