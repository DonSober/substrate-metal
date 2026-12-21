import Foundation

/// One day on the heat map (`heatmap.tsx` `Day`): what happened on it and where it sits on the
/// heat scale.
public struct HeatDay: Equatable, Sendable {
  public struct Tally: Equatable, Sendable {
    public var count = 0
    /// Cents.
    public var amount = 0
  }

  public let iso: String
  /// Days from today: negative in the past.
  public let offset: Int
  /// Payments that landed on the day.
  public var collected = Tally()
  /// Open invoices due on the day, by what's still owed.
  public var due = Tally()
  /// Drafts due on the day, unsent.
  public var drafts = Tally()
  /// The invoices behind the day, each once.
  public var ids: [String] = []
  /// 0 (the quietest day with activity) to 1 (the busiest); nil: nothing happened.
  public var heat: Double?

  public var count: Int { collected.count + due.count + drafts.count }

  init(iso: String, offset: Int) {
    self.iso = iso
    self.offset = offset
  }
}

/// Every day with activity, from the invoices: their payments, their open balances by due date,
/// and drafts by due date. Heat is relative to all of them, so a day keeps its colour wherever the
/// map is.
///
/// The web adds years of generated payment history; this map reads the current invoices only, so
/// it's sparse outside the last few months.
public struct HeatDays: Sendable {
  private let byISO: [String: HeatDay]
  private let days: Days

  public init(_ docs: [Doc], days: Days) {
    self.days = days
    var byISO: [String: HeatDay] = [:]
    var ids: [String: [String]] = [:]
    func edit(_ iso: String, _ id: String, _ change: (inout HeatDay) -> Void) {
      var day = byISO[iso] ?? HeatDay(iso: iso, offset: days.between(days.todayISO, iso))
      change(&day)
      byISO[iso] = day
      if !(ids[iso]?.contains(id) ?? false) { ids[iso, default: []].append(id) }
    }
    for doc in docs {
      for payment in doc.payments {
        edit(payment.at, doc.id) {
          $0.collected.count += 1
          $0.collected.amount += payment.amount
        }
      }
    }
    for doc in docs {
      if doc.status == .draft {
        edit(doc.dueAt, doc.id) {
          $0.drafts.count += 1
          $0.drafts.amount += doc.amount
        }
      } else if doc.openBalance > 0 {
        edit(doc.dueAt, doc.id) {
          $0.due.count += 1
          $0.due.amount += doc.openBalance
        }
      }
    }
    let scale = HeatScale(byISO.values.map(\.count))
    for iso in Array(byISO.keys) {
      byISO[iso]!.ids = ids[iso] ?? []
      byISO[iso]!.heat = scale.position(byISO[iso]!.count)
    }
    self.byISO = byISO
  }

  /// `iso`'s day: an empty one if nothing happened on it.
  public subscript(iso: String) -> HeatDay {
    byISO[iso] ?? HeatDay(iso: iso, offset: days.between(days.todayISO, iso))
  }

  /// How many days had activity.
  public var activeCount: Int { byISO.count }
}

extension Doc {
  /// What the client still owes, in cents (`data.ts` `openBalance`): zero for drafts, paid and
  /// void invoices.
  public var openBalance: Int {
    guard status == .unpaid || status == .partial else { return 0 }
    return max(0, amount - paidAmount)
  }
}

/// The heat scale (`scale.ts`): each count gets its own shade on a log scale, so 1 → 2 is as big a
/// step as 2 → 4 or 4 → 8, with outliers fenced by Tukey's upper fence (Q3 + k × IQR) on the log
/// counts, so one very busy day doesn't wash the rest out. Quartiles by linear interpolation
/// (Hyndman & Fan type 7).
public struct HeatScale: Sendable {
  private let lo: Double
  private let hi: Double
  private let empty: Bool

  public init(_ counts: [Int], fence: Double = 1.5) {
    let logs = counts.map { log(Double($0)) }.sorted()
    guard let first = logs.first, let last = logs.last else {
      lo = 0
      hi = 0
      empty = true
      return
    }
    empty = false
    let q1 = Self.quantile(logs, 0.25), q3 = Self.quantile(logs, 0.75)
    lo = first
    hi = q3 > q1 ? min(last, q3 + fence * (q3 - q1)) : last
  }

  /// `count`'s place: 0 (the quietest count) to 1 (the fence, or the busiest count).
  public func position(_ count: Int) -> Double {
    guard !empty, hi > lo else { return 1 }
    return max(0, min(1, (log(Double(count)) - lo) / (hi - lo)))
  }

  /// The `p` quantile of ascending `sorted`, by linear interpolation.
  static func quantile(_ sorted: [Double], _ p: Double) -> Double {
    let h = Double(sorted.count - 1) * p
    let i = Int(h.rounded(.down))
    return sorted[i] + (h - Double(i)) * (sorted[min(i + 1, sorted.count - 1)] - sorted[i])
  }
}

extension Format {
  private static let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
  private static let shortMonths = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

  /// "Fri, Dec 11" (`formatDay`).
  public static func weekdayDay(_ iso: String, days: Days) -> String {
    let d = days.date(iso)
    let weekday = days.calendar.component(.weekday, from: d) - 1
    return "\(weekdays[weekday]), \(shortMonths[days.month(d) - 1]) \(days.day(d))"
  }

  /// Whole dollars, shortened past a thousand (`formatMoneyCompact`): "$840", "$4.1k", "$12k",
  /// "$1.2M".
  public static func moneyCompact(cents: Int) -> String {
    let dollars = Int(jsRound(Double(cents) / 100))
    let abs = Swift.abs(dollars)
    let sign = dollars < 0 ? "−" : ""
    func short(_ x: Double) -> String {
      let text = String(format: "%.1f", x)
      return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }
    if abs < 1000 { return "\(sign)$\(abs)" }
    if abs < 10_000 { return "\(sign)$\(short(Double(abs) / 1000))k" }
    if abs < 1_000_000 { return "\(sign)$\(Int(jsRound(Double(abs) / 1000)))k" }
    return "\(sign)$\(short(Double(abs) / 1_000_000))M"
  }
}
