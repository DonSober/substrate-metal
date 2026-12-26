import Foundation

// The invoices, as the web's data.ts, doc-events.ts and activity.ts build and describe them.

public struct Payment: Equatable, Sendable {
  public let at: String
  /// Cents.
  public let amount: Int
}

/// When something happened: a calendar day, or a moment (so a note can say "2 hours ago").
public enum EventTime: Equatable, Sendable {
  case day(String)
  case moment(Date)

  /// For ordering: a bare day counts as its local midnight, as on the web.
  func time(_ days: Days) -> Double {
    switch self {
    case .day(let iso): days.date(iso).timeIntervalSince1970
    case .moment(let date): date.timeIntervalSince1970
    }
  }
}

public struct Actor: Equatable, Sendable {
  public enum Kind: Sendable { case user, client }
  public let kind: Kind
  public var name = ""
  public var isMe = false

  static let me = Actor(kind: .user, name: "You", isMe: true)
  static let client = Actor(kind: .client)
}

public struct DocEvent: Equatable, Sendable {
  /// In the web's order: later kinds win ties on the same day.
  public enum Kind: Int, Sendable { case created, sent, viewed, reminded, edited, paid, voided }
  public let kind: Kind
  public let at: EventTime
  public let actor: Actor
}

public struct Doc: Equatable, Identifiable, Sendable {
  public enum Status: String, Sendable { case draft, paid, unpaid, partial, void }
  /// The badge tone: an unpaid invoice due today or earlier is overdue.
  public enum Tone: String, Sendable { case draft, paid, sent, due, partial, void }

  public let id: String
  public let clientId: String
  public let name: String
  public let number: String
  public internal(set) var status: Status
  /// Cents.
  public let amount: Int
  public let items: Int
  public let dueAt: String
  public internal(set) var issuedAt: String?
  public internal(set) var sentAt: String?
  public let viewedAt: String?
  public internal(set) var payments: [Payment]
  public internal(set) var lastReminderAt: String?
  /// Events with no field of their own (edits, voids), and the moment of each thing done here.
  public internal(set) var events: [DocEvent]
  /// Worked out from the rest, as `cells` is.
  public private(set) var tone: Tone
  /// What the table's cells say, worked out once.
  public private(set) var cells: Cells

  init(id: String, clientId: String, name: String, number: String, status: Status, amount: Int, items: Int, dueAt: String,
       issuedAt: String? = nil, viewedAt: String? = nil, payments: [Payment] = [], lastReminderAt: String? = nil,
       events: [DocEvent], days: Days) {
    self.id = id
    self.clientId = clientId
    self.name = name
    self.number = number
    self.status = status
    self.amount = amount
    self.items = items
    self.dueAt = dueAt
    self.issuedAt = issuedAt
    sentAt = issuedAt
    self.viewedAt = viewedAt
    self.payments = payments
    self.lastReminderAt = lastReminderAt
    self.events = events
    tone = .draft
    cells = Cells(amount: "", items: "", paid: "", status: "", issued: "", note: "")
    derive(days)
  }

  /// Works out the tone and the cells. Call after changing anything else.
  mutating func derive(_ days: Days) {
    tone = switch status {
    case .unpaid: dueAt <= days.todayISO ? .due : .sent
    case .draft: .draft
    case .paid: .paid
    case .partial: .partial
    case .void: .void
    }
    cells = Cells(
      amount: Format.money(cents: amount),
      items: Format.plural(items, "Item"),
      paid: "\(Int(jsRound(paidFraction * 100)))%",
      status: Doc.statusLabels[tone] ?? "",
      issued: issuedAt.map { Format.date($0, .ordinal, days: days) } ?? "Pending",
      note: Activity.note(status: status, tone: tone, dueAt: dueAt, sentAt: sentAt, viewedAt: viewedAt, payments: payments,
                          lastReminderAt: lastReminderAt, events: events, days: days))
  }

  public struct Cells: Equatable, Sendable {
    public let amount: String
    public let items: String
    public let paid: String
    public let status: String
    public let issued: String
    public let note: String
  }

  public var paidAmount: Int { payments.reduce(0) { $0 + $1.amount } }
  public var paidFraction: Double { amount > 0 ? Double(paidAmount) / Double(amount) : 0 }

  public static let statusLabels: [Tone: String] = [
    .draft: "Draft", .paid: "Paid", .sent: "Sent", .due: "Overdue", .partial: "Partial", .void: "Voided",
  ]
}

// MARK: - Building from the seed

/// The web's seed rows (`data.ts`, exported to `Resources/seed.json`): money in whole dollars,
/// dates as day offsets from today.
enum DocSeed {
  private struct Row: Decodable {
    struct Paid: Decodable {
      let day: Int
      let amount: Int
    }
    let id: String
    let name: String
    let number: String
    let status: String
    let due: Int
    let issued: Int
    let amount: Int
    let paid: [Paid]?
    let items: Int?
    let unviewed: Bool?
    let reminded: Int?
    let edited: Double?
    let editedBy: String?
    let voidedBy: String?
  }

  /// The web's slug: "Redwood & Co." is "redwood-and-co".
  static func clientId(_ name: String) -> String {
    var s = name.lowercased().replacingOccurrences(of: "&", with: "and")
    s = s.replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
    return s.replacingOccurrences(of: "^-|-$", with: "", options: .regularExpression)
  }

  /// A stable 1 to 8 line items, more for bigger invoices (`data.ts` `itemsFor`).
  private static func items(_ row: Row) -> Int {
    var h: UInt32 = 0
    for unit in row.id.utf16 { h = h &* 31 &+ UInt32(unit) }
    let base = row.amount < 500 ? 1 : row.amount < 1500 ? 2 : 3
    return min(8, base + Int(h % 4))
  }

  private static func teammate(_ name: String) -> Actor { Actor(kind: .user, name: name) }

  /// A row the model can't hold. It fails the whole seed, where leaving the row out would show one invoice fewer.
  private struct BadRow: Error, CustomStringConvertible {
    let description: String
  }

  private static func doc(_ row: Row, days: Days) throws -> Doc {
    guard let status = Doc.Status(rawValue: row.status) else {
      throw BadRow(description: "invoice \(row.id) has the status \"\(row.status)\", which isn't one of draft, paid, unpaid, partial or void")
    }
    let draft = status == .draft
    let issuedAt = draft ? nil : days.iso(offset: -row.issued)
    var events: [DocEvent] = []
    if status == .void {
      events.append(DocEvent(kind: .voided, at: .day(days.iso(offset: min(0, 2 - row.issued))),
                             actor: row.voidedBy.map(teammate) ?? .me))
    }
    if let edited = row.edited {
      events.append(DocEvent(kind: .edited, at: .moment(days.now.addingTimeInterval(-edited * 3600)),
                             actor: row.editedBy.map(teammate) ?? .me))
    }
    let dueAt = days.iso(offset: row.due)
    let payments = (row.paid ?? []).map { Payment(at: days.iso(offset: $0.day), amount: $0.amount * 100) }
    let amount = row.amount * 100
    return Doc(
      id: row.id, clientId: clientId(row.name), name: row.name, number: row.number, status: status,
      amount: amount, items: row.items ?? items(row), dueAt: dueAt, issuedAt: issuedAt,
      viewedAt: draft || row.unviewed == true ? nil : days.iso(offset: min(0, 1 - row.issued)), payments: payments,
      lastReminderAt: row.reminded.map { days.iso(offset: $0) }, events: events, days: days)
  }

  /// Every invoice in the seed, in its order.
  static func load(days: Days) -> [Doc] {
    do {
      guard let url = Bundle.module.url(forResource: "seed", withExtension: "json") else { throw CocoaError(.fileNoSuchFile) }
      return try JSONDecoder().decode([Row].self, from: Data(contentsOf: url)).map { try doc($0, days: days) }
    } catch {
      // The same file in every build, so a debug build stops here the first time anything runs. A release build
      // goes on with no invoices, and says why: an empty app would otherwise look like one with nothing in it.
      FileHandle.standardError.write(Data("Substrate: no invoices are shown, because seed.json couldn't be read: \(error)\n".utf8))
      assertionFailure("seed.json: \(error)")
      return []
    }
  }
}

// MARK: - Activity (`activity.ts`)

enum Activity {
  /// "just now", "5 minutes ago", "2 hours ago", "today", "yesterday", "3 days ago".
  static func relative(_ at: EventTime, days: Days) -> String {
    let day: Date
    switch at {
    case .moment(let date):
      let minutes = Int((days.now.timeIntervalSince(date) / 60).rounded(.down))
      if minutes < 1 { return "just now" }
      if minutes < 60 { return "\(Format.plural(minutes, "minute")) ago" }
      if minutes < 24 * 60 { return "\(Format.plural(minutes / 60, "hour")) ago" }
      day = date
    case .day(let iso):
      day = days.date(iso)
    }
    let count = days.between(day, days.today)
    if count <= 0 { return "today" }
    if count == 1 { return "yesterday" }
    return "\(count) days ago"
  }

  private static let verbs: [DocEvent.Kind: String] = [
    .created: "Created", .edited: "Edited", .sent: "Sent", .viewed: "Viewed", .reminded: "Reminded",
    .paid: "Paid", .voided: "Voided",
  ]

  /// The Issued column's second line: the latest thing that happened, or how late the invoice is.
  static func note(status: Doc.Status, tone: Doc.Tone, dueAt: String, sentAt: String?, viewedAt: String?,
                   payments: [Payment], lastReminderAt: String?, events: [DocEvent], days: Days) -> String {
    var all = events
    if let sentAt { all.append(DocEvent(kind: .sent, at: .day(sentAt), actor: .me)) }
    if let viewedAt { all.append(DocEvent(kind: .viewed, at: .day(viewedAt), actor: .client)) }
    for p in payments { all.append(DocEvent(kind: .paid, at: .day(p.at), actor: .client)) }
    if let lastReminderAt { all.append(DocEvent(kind: .reminded, at: .day(lastReminderAt), actor: .me)) }
    // Newest first; on the same moment the later kind wins, then the earlier entry.
    let timeline = all.enumerated().sorted { a, b in
      let (x, y) = (a.element, b.element)
      let (tx, ty) = (x.at.time(days), y.at.time(days))
      if tx != ty { return tx > ty }
      if x.kind != y.kind { return x.kind.rawValue > y.kind.rawValue }
      return a.offset < b.offset
    }.map(\.element)

    if status == .void {
      let voided = timeline.first { $0.kind == .voided }
      if let voided, voided.actor.kind == .user { return "Voided by \(voided.actor.name)" }
      return "Voided"
    }
    let late = days.between(dueAt, days.todayISO)
    let latest = timeline.first
    if tone == .due, late > 0, latest.map({ $0.at.time(days) < EventTime.day(dueAt).time(days) }) ?? true {
      return "\(Format.plural(late, "day")) overdue"
    }
    guard let latest else { return status == .draft ? "Not sent" : "Not viewed" }
    let by = latest.actor.kind == .user && !latest.actor.isMe ? " by \(latest.actor.name)" : ""
    return "\(verbs[latest.kind] ?? "")\(by) \(relative(latest.at, days: days))"
  }
}

// MARK: - Sorting (`doc-table.tsx`)

public enum SortKey: String, CaseIterable, Sendable {
  case client, amount, paid, issued
}

public struct DocSort: Equatable, Sendable {
  public enum Direction: Sendable { case ascending, descending }
  public let key: SortKey
  public let direction: Direction

  public init(key: SortKey, direction: Direction) {
    self.key = key
    self.direction = direction
  }

  /// A header press: ascending, then descending, then back to the group's own order.
  public static func next(after sort: DocSort?, pressing key: SortKey) -> DocSort? {
    guard let sort, sort.key == key else { return DocSort(key: key, direction: .ascending) }
    return sort.direction == .ascending ? DocSort(key: key, direction: .descending) : nil
  }
}

extension Array where Element == Doc {
  /// Ordered by `sort`, stably; undated drafts go last either way.
  public func sorted(by sort: DocSort?) -> [Doc] {
    guard let sort else { return self }
    let sign = sort.direction == .ascending ? 1 : -1
    return enumerated().sorted { a, b in
      let (x, y) = (a.element, b.element)
      if sort.key == .issued, (x.issuedAt == nil) != (y.issuedAt == nil) { return x.issuedAt != nil }
      let order = sign * Self.order(x, y, on: sort.key)
      return order == 0 ? a.offset < b.offset : order < 0
    }.map(\.element)
  }

  private static let collation = Locale(identifier: "en_US")

  private static func order(_ x: Doc, _ y: Doc, on key: SortKey) -> Int {
    switch key {
    case .client:
      x.name.compare(y.name, options: [.caseInsensitive, .diacriticInsensitive], locale: collation).rawValue
    case .amount: compare(x.amount, y.amount)
    case .paid: compare(x.paidFraction, y.paidFraction)
    case .issued: compare(x.issuedAt ?? "", y.issuedAt ?? "")
    }
  }

  private static func compare<T: Comparable>(_ x: T, _ y: T) -> Int { x < y ? -1 : (x > y ? 1 : 0) }
}
