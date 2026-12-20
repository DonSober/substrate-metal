import CoreGraphics

/// The table's data columns, in order (`doc-table.tsx` `columns`). The checkbox and the actions
/// button sit in fixed tracks at either end, outside the fitting.
public enum DocColumn: String, CaseIterable, Sendable {
  case client, amount, paid, status, issued

  public var title: String {
    switch self {
    case .client: "Client"
    case .amount: "Amount"
    case .paid: "Paid"
    case .status: "Status"
    case .issued: "Issued"
    }
  }

  /// Columns are hidden from the highest number down when there isn't room; Client never is.
  public var priority: Int {
    switch self {
    case .client: 1
    case .amount: 2
    case .status: 3
    case .issued: 4
    case .paid: 5
    }
  }

  /// Status is the one column a header press doesn't sort.
  public var sortKey: SortKey? {
    switch self {
    case .client: .client
    case .amount: .amount
    case .paid: .paid
    case .status: nil
    case .issued: .issued
    }
  }
}

/// Which columns show and how wide each track is (`table-fit.ts` `layoutOf`). Every column is as
/// wide as its widest cell; the room left over is split into equal gaps, each carried at the end
/// of the track before it. When even the minimum gap doesn't fit, the least important column goes.
public struct TableTracks: Equatable, Sendable {
  /// The checkbox and actions tracks.
  public static let lead: CGFloat = 30
  public static let trail: CGFloat = 44
  /// The smallest gap between two data columns before one is dropped.
  public static let minGap: CGFloat = 8

  /// Each shown column's track width, gap included.
  public let widths: [DocColumn: CGFloat]
  public let gap: CGFloat
  /// Shown columns, in order.
  public let shown: [DocColumn]

  public var hidden: [DocColumn] { DocColumn.allCases.filter { widths[$0] == nil } }

  /// Fits columns whose widest cells are `content` into `available` points (the header row's
  /// content width). Nil when there is nothing to fit.
  public init?(content: [DocColumn: CGFloat], available: CGFloat) {
    guard available > 0, !content.isEmpty else { return nil }
    // Whole pixels: widths round up so text never truncates, the gap rounds down, and the pixels
    // left over go one each to the last tracks.
    let room = available.rounded(.down) - Self.lead - Self.trail
    func width(_ c: DocColumn) -> CGFloat { ((content[c] ?? 0) - 0.01).rounded(.up) }

    var shown = DocColumn.allCases
    for c in DocColumn.allCases.sorted(by: { $0.priority > $1.priority }) {
      let needed = shown.reduce(0) { $0 + width($1) } + Self.minGap * CGFloat(shown.count - 1)
      if shown.count <= 1 || needed <= room { break }
      shown.removeAll { $0 == c }
    }

    let total = shown.reduce(0) { $0 + width($1) }
    let gap = shown.count > 1 ? max(0, ((room - total) / CGFloat(shown.count - 1)).rounded(.down)) : 0
    var spare = shown.count > 1 ? max(0, room - total - gap * CGFloat(shown.count - 1)) : 0
    var widths: [DocColumn: CGFloat] = [:]
    for (i, c) in shown.enumerated() {
      // The last column standing takes all the room (and truncates).
      widths[c] = shown.count == 1 ? max(0, room) : width(c) + (i == shown.count - 1 ? 0 : gap)
    }
    for c in shown.reversed() where spare > 0 {
      widths[c, default: 0] += 1
      spare -= 1
    }
    self.widths = widths
    self.gap = gap
    self.shown = shown
  }

  /// Each shown column's track as an x range, the first starting at `x` (after the checkbox track).
  public func tracks(from x: CGFloat) -> [(column: DocColumn, minX: CGFloat, width: CGFloat)] {
    var cursor = x
    return shown.map { c in
      let w = widths[c] ?? 0
      defer { cursor += w }
      return (c, cursor, w)
    }
  }
}
