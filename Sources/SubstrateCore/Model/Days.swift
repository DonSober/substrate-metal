import Foundation

/// Dates as the web's `format.ts` keeps them: every invoice date is a day offset from today,
/// stored as an ISO calendar date ("2026-11-27") so dates compare as strings. Today and now are
/// given, not read from the system, so snapshots run on the web reference's clock.
public struct Days: Sendable {
  public let calendar: Calendar
  /// Local midnight on the day the page opened.
  public let today: Date
  /// The moment the page opened, for relative times ("2 hours ago").
  public let now: Date
  public let todayISO: String

  public init(now: Date, calendar: Calendar = PeriodCalendar.calendar) {
    self.calendar = calendar
    self.now = now
    today = calendar.startOfDay(for: now)
    todayISO = Self.iso(today, calendar)
  }

  private static func iso(_ date: Date, _ calendar: Calendar) -> String {
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
  }

  public func iso(_ date: Date) -> String { Self.iso(date, calendar) }

  /// ISO date `offset` days from today.
  public func iso(offset: Int) -> String { iso(add(offset, to: today)) }

  public func add(_ days: Int, to date: Date) -> Date {
    calendar.date(byAdding: .day, value: days, to: date) ?? date
  }

  /// The local midnight an ISO date names.
  public func date(_ iso: String) -> Date {
    let parts = iso.prefix(10).split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return today }
    return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) ?? today
  }

  /// Whole days from `a` to `b`, positive when `b` is later. Safe across DST.
  public func between(_ a: Date, _ b: Date) -> Int {
    calendar.dateComponents([.day], from: calendar.startOfDay(for: a), to: calendar.startOfDay(for: b)).day ?? 0
  }

  public func between(_ a: String, _ b: String) -> Int { between(date(a), date(b)) }

  public func year(_ date: Date) -> Int { calendar.component(.year, from: date) }
  /// 1-based.
  public func month(_ date: Date) -> Int { calendar.component(.month, from: date) }
  public func day(_ date: Date) -> Int { calendar.component(.day, from: date) }
}

/// An inclusive range of ISO calendar dates.
public struct DayRange: Equatable, Sendable {
  public let start: String
  public let end: String

  public func contains(_ iso: String) -> Bool { iso >= start && iso <= end }
}

/// JavaScript's `Math.round`: halves go up, toward +∞.
func jsRound(_ x: Double) -> Double { (x + 0.5).rounded(.down) }

/// Money and dates as `format.ts` writes them, in US English whatever the system locale.
public enum Format {
  private static let usdCents: NumberFormatter = {
    let f = NumberFormatter()
    f.locale = Locale(identifier: "en_US")
    f.numberStyle = .currency
    f.currencyCode = "USD"
    f.minimumFractionDigits = 2
    f.maximumFractionDigits = 2
    return f
  }()

  /// "$4,120.00".
  public static func money(cents: Int) -> String {
    usdCents.string(from: NSNumber(value: Double(cents) / 100)) ?? ""
  }

  /// `count` and the right noun: plural(3, "Item") is "3 Items".
  public static func plural(_ count: Int, _ singular: String, _ pluralForm: String? = nil) -> String {
    "\(count) \(count == 1 ? singular : (pluralForm ?? singular + "s"))"
  }

  private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

  /// 1 is "1st", 22 is "22nd", 13 is "13th".
  public static func ordinal(_ n: Int) -> String {
    if (11...13).contains(n % 100) { return "\(n)th" }
    switch n % 10 {
    case 1: return "\(n)st"
    case 2: return "\(n)nd"
    case 3: return "\(n)rd"
    default: return "\(n)th"
    }
  }

  public enum DateStyle: Sendable {
    /// "Dec 20", or "Jan 16, 2027" outside this year.
    case short
    /// "Nov 20th", or "Nov 20th, 2025" outside this year.
    case ordinal
  }

  public static func date(_ iso: String, _ style: DateStyle, days: Days) -> String {
    let d = days.date(iso)
    let month = months[days.month(d) - 1]
    let text = switch style {
    case .short: "\(month) \(days.day(d))"
    case .ordinal: "\(month) \(ordinal(days.day(d)))"
    }
    return days.year(d) == days.year(days.today) ? text : "\(text), \(days.year(d))"
  }
}
