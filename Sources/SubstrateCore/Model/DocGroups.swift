import Foundation

/// A table's place in the list, counted from the top. Tables are slots, not groups: the groups
/// fill them from the top in order, a slot no longer needed folds away from the bottom, and a
/// slot that gets another group morphs to it in place. A table's sort and Show more/less belong
/// to its slot. (The web keeps each group in a fixed slot by id; this is a deliberate change.)
public typealias TableSlot = Int

/// One table of the list layout: a titled run of invoices (`app.tsx` groups).
public struct DocGroup: Equatable, Identifiable, Sendable {
  public enum ID: String, Sendable { case overdue, period, due, search }

  public let id: ID
  public let title: String
  public let subtitle: String
  /// The dates the group covers, shown on the right of its header. Search results have none.
  public let range: DayRange?
  /// In the group's own order (by due date); a column sort reorders a copy.
  public let docs: [Doc]
  /// How many rows show before "Show more": 3 in the first group, 5 in the rest. A search or a
  /// status filter shows everything it matches.
  public let limit: Int?
  /// The table it fills: its place in the list.
  public let slot: TableSlot
}

/// Splits invoices into the list's groups around the reporting period (`store.ts`): what slipped
/// in the 30 days before it, what is due in it, and the 3 weeks after. A search looks past the
/// period, so it gets one flat group.
public enum DocGrouping {
  public static let lookbackDays = 30
  public static let lookaheadDays = 21

  public static func groups(_ docs: [Doc], period: PeriodKind, anchor: Date, search: String, statuses: [Doc.Status] = [],
                            days: Days) -> [DocGroup] {
    let query = search.trimmingCharacters(in: .whitespaces)
    let byDue = docs.filter { (statuses.isEmpty || statuses.contains($0.status)) && matches($0, query) }.enumerated().sorted { a, b in
      a.element.dueAt != b.element.dueAt ? a.element.dueAt < b.element.dueAt : a.offset < b.offset
    }.map(\.element)

    if !query.isEmpty {
      guard !byDue.isEmpty else { return [] }
      let subtitle = "\(byDue.count) \(byDue.count == 1 ? "match" : "matches")"
      return [DocGroup(id: .search, title: "Results", subtitle: subtitle, range: nil, docs: byDue, limit: nil, slot: 0)]
    }

    let start = PeriodCalendar.start(of: period, containing: anchor)
    let end = PeriodCalendar.end(of: period, containing: anchor)
    let before = DayRange(start: days.iso(days.add(-lookbackDays, to: start)), end: days.iso(days.add(-1, to: start)))
    let during = DayRange(start: days.iso(start), end: days.iso(end))
    let after = DayRange(start: days.iso(days.add(1, to: end)), end: days.iso(days.add(lookaheadDays, to: end)))
    let periodDays = days.between(start, end) + 1

    let candidates: [(DocGroup.ID, String, String, DayRange, [Doc])] = [
      (.overdue, "Overdue", "Previous \(lookbackDays) days", before,
       byDue.filter { before.contains($0.dueAt) && $0.tone == .due }),
      (.period, period.title, Format.plural(periodDays, "day"), during, byDue.filter { during.contains($0.dueAt) }),
      (.due, "Due", "Following \(lookaheadDays / 7) weeks", after, byDue.filter { after.contains($0.dueAt) }),
    ]
    var groups: [DocGroup] = []
    for (id, title, subtitle, range, list) in candidates where !list.isEmpty {
      groups.append(DocGroup(id: id, title: title, subtitle: subtitle, range: range, docs: list,
                             limit: statuses.isEmpty ? (groups.isEmpty ? 3 : 5) : nil, slot: groups.count))
    }
    return groups
  }

  /// Matches the name, the client slug, the invoice number, the id or the amount ("590", "590.00").
  static func matches(_ d: Doc, _ query: String) -> Bool {
    let q = query.lowercased()
    if q.isEmpty { return true }
    let amount = String(format: "%.2f", Double(d.amount) / 100)
    let whole = amount.hasSuffix(".00") ? String(amount.dropLast(3)) : amount
    if [d.name, d.clientId, d.number, d.id, amount, whole].contains(where: { $0.lowercased().contains(q) }) {
      return true
    }
    let digits = q.replacingOccurrences(of: "[$,\\s]", with: "", options: .regularExpression)
    return !digits.isEmpty && amount.hasPrefix(digits)
  }
}
