// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/selection/cell-range.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with the pure range apart from the behavior that changes it.

import CoreGraphics
import Foundation

/// A rectangle of cells, from the cell it started at to the cell it reaches.
public struct CellRange: Hashable, Sendable {
  /// A cell's place, from 0.
  public struct Cell: Hashable, Sendable {
    public var row: Int
    public var column: Int
    public init(row: Int, column: Int) {
      self.row = row
      self.column = column
    }
  }

  /// The sides of a range a cell sits on, for drawing its outline.
  public struct Edges: OptionSet, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let top = Edges(rawValue: 1)
    public static let right = Edges(rawValue: 2)
    public static let bottom = Edges(rawValue: 4)
    public static let left = Edges(rawValue: 8)
  }

  public var anchor: Cell
  public var end: Cell
  public init(anchor: Cell, end: Cell) {
    self.anchor = anchor
    self.end = end
  }
  public init(_ cell: Cell) { self.init(anchor: cell, end: cell) }

  public var rows: ClosedRange<Int> { min(anchor.row, end.row)...max(anchor.row, end.row) }
  public var columns: ClosedRange<Int> { min(anchor.column, end.column)...max(anchor.column, end.column) }
  public func contains(_ cell: Cell) -> Bool { rows.contains(cell.row) && columns.contains(cell.column) }

  /// Empty for a cell inside the range, or outside it.
  public func edges(of cell: Cell) -> Edges {
    guard contains(cell) else { return [] }
    var edges: Edges = []
    if cell.row == rows.lowerBound { edges.insert(.top) }
    if cell.row == rows.upperBound { edges.insert(.bottom) }
    if cell.column == columns.lowerBound { edges.insert(.left) }
    if cell.column == columns.upperBound { edges.insert(.right) }
    return edges
  }

  /// The cells that look different after a range changed: those that joined or left it, and those
  /// whose edges moved. For redrawing only what changed.
  public static func changed(from old: CellRange?, to new: CellRange?) -> Set<Cell> {
    var cells: Set<Cell> = []
    func addOutside(_ range: CellRange, _ other: CellRange?) {
      for row in range.rows {
        let covered = other.flatMap { $0.rows.contains(row) ? $0.columns : nil }
        var column = range.columns.lowerBound
        while column <= range.columns.upperBound {
          if let covered, covered.contains(column) { column = covered.upperBound }
          else { cells.insert(Cell(row: row, column: column)) }
          column += 1
        }
      }
    }
    func addRow(_ range: CellRange, _ row: Int) { for column in range.columns { cells.insert(Cell(row: row, column: column)) } }
    func addColumn(_ range: CellRange, _ column: Int) { for row in range.rows { cells.insert(Cell(row: row, column: column)) } }
    if let old { addOutside(old, new) }
    if let new { addOutside(new, old) }
    if let old, let new {
      for side in [\ClosedRange<Int>.lowerBound, \.upperBound] {
        if old.rows[keyPath: side] != new.rows[keyPath: side] {
          addRow(old, old.rows[keyPath: side])
          addRow(new, new.rows[keyPath: side])
        }
        if old.columns[keyPath: side] != new.columns[keyPath: side] {
          addColumn(old, old.columns[keyPath: side])
          addColumn(new, new.columns[keyPath: side])
        }
      }
    }
    return cells
  }
}

/// What VoiceOver says when a range changes from the keyboard, like "2 rows by 3 columns selected".
public func cellRangeMessage(_ range: CellRange) -> String {
  let (rows, columns) = (range.rows.count, range.columns.count)
  if rows * columns == 1 { return "1 cell selected" }
  return "\(rows) \(rows == 1 ? "row" : "rows") by \(columns) \(columns == 1 ? "column" : "columns") selected"
}

/// Text with tabs between cells and newlines between rows, quoted where a cell holds either. It's
/// what spreadsheets copy and paste.
public func cellsToText(_ rows: [[String]]) -> String {
  rows.map { row in
    row.map { cell in
      let needsQuotes = cell.unicodeScalars.contains { "\t\n\r\"".unicodeScalars.contains($0) }
      return needsQuotes ? "\"" + cell.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : cell
    }.joined(separator: "\t")
  }.joined(separator: "\n")
}

/// Reads tab-separated text, as spreadsheets copy it, into rows of cells.
public func textToCells(_ text: String) -> [[String]] {
  // Scalars, since "\r\n" is one Character.
  let scalars = Array(text.unicodeScalars)
  var rows: [[String]] = [[]]
  var cell = String.UnicodeScalarView()
  var isQuoted = false
  var index = 0
  func endCell() {
    rows[rows.count - 1].append(String(cell))
    cell = String.UnicodeScalarView()
  }
  while index < scalars.count {
    let scalar = scalars[index]
    let next = index + 1 < scalars.count ? scalars[index + 1] : nil
    switch scalar {
    case "\"" where isQuoted && next == "\"":
      cell.append("\"")
      index += 1
    case "\"" where isQuoted:
      isQuoted = false
    case _ where isQuoted:
      cell.append(scalar)
    case "\"" where cell.isEmpty:
      isQuoted = true
    case "\t":
      endCell()
    case "\n", "\r":
      if scalar == "\r", next == "\n" { index += 1 }
      endCell()
      rows.append([])
    default:
      cell.append(scalar)
    }
    index += 1
  }
  endCell()
  // A copied range ends with a newline, which isn't another row.
  if rows.count > 1, rows.last == [""] { rows.removeLast() }
  return rows
}
