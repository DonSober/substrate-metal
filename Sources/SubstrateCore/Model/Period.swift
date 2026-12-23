import Foundation

/// The calendar units, in the period select's order. Mirrors the web's `period.ts`: a week runs
/// Sunday to Saturday, a month is its calendar month, a quarter its three months, a year Jan to Dec.
public enum PeriodKind: String, CaseIterable, Sendable {
  case week
  case month
  case quarter
  case year

  /// The trigger's text ("Week").
  public var title: String {
    switch self {
    case .week: "Week"
    case .month: "Month"
    case .quarter: "Quarter"
    case .year: "Year"
    }
  }

  /// The bare key that picks the unit (`period.ts` `periodKinds`).
  public var shortcut: String {
    switch self {
    case .week: "w"
    case .month: "m"
    case .quarter: "q"
    case .year: "y"
    }
  }

  /// Where the unit sits in the select's list.
  public var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

/// What the period bar shows for one period.
public struct PeriodLabels: Equatable, Sendable {
  public enum Dates: Equatable, Sendable {
    /// A week or a quarter: its two ends, days zero-padded ("Nov 29", "Dec 05"), or months
    /// ("Oct", "Dec").
    case range(first: String, last: String)
    /// A month or a year: one pill, the short name ("Dec") or the year ("2026").
    case single(String)
  }

  public let trigger: String
  public let dates: Dates

  /// The first pill's text, or `nil` when the period shows one pill.
  public var first: String? {
    if case .range(let first, _) = dates { first } else { nil }
  }

  /// The pill pinned to the tray's right edge: a range's last end, or the one name.
  public var last: String {
    switch dates {
    case .range(_, let last): last
    case .single(let only): only
    }
  }
}

/// Calendar arithmetic and formatting for periods, fixed to a Sunday-first Gregorian calendar in
/// US English so labels match the web whatever the system locale.
public enum PeriodCalendar {
  public static let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.firstWeekday = 1 // Sunday
    calendar.locale = Locale(identifier: "en_US_POSIX")
    return calendar
  }()

  private static func formatter(_ format: String) -> DateFormatter {
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.locale = calendar.locale
    formatter.dateFormat = format
    return formatter
  }

  /// `format.ts` `shortDay`: short month and a two-digit day.
  private static let dayFormatter = formatter("MMM dd")
  /// `format.ts` `month`: the short month name.
  private static let monthFormatter = formatter("MMM")

  /// The first day of the period that holds `anchor`.
  public static func start(of kind: PeriodKind, containing anchor: Date) -> Date {
    switch kind {
    case .week:
      let day = calendar.startOfDay(for: anchor)
      let weekday = calendar.component(.weekday, from: day) // 1 = Sunday
      let back = (weekday - calendar.firstWeekday + 7) % 7
      return add(.day, -back, to: day)
    case .month:
      return calendar.date(from: calendar.dateComponents([.year, .month], from: anchor)) ?? anchor
    case .quarter:
      let parts = calendar.dateComponents([.year, .month], from: anchor)
      let first = ((parts.month ?? 1) - 1) / 3 * 3 + 1
      return calendar.date(from: DateComponents(year: parts.year, month: first)) ?? anchor
    case .year:
      return calendar.date(from: calendar.dateComponents([.year], from: anchor)) ?? anchor
    }
  }

  /// Whole months in one unit; nil for a week.
  private static func months(in kind: PeriodKind) -> Int? {
    switch kind {
    case .week: nil
    case .month: 1
    case .quarter: 3
    case .year: 12
    }
  }

  /// The last day of the period that holds `anchor`.
  public static func end(of kind: PeriodKind, containing anchor: Date) -> Date {
    let start = start(of: kind, containing: anchor)
    guard let months = months(in: kind) else { return add(.day, 6, to: start) }
    return add(.day, -1, to: add(.month, months, to: start))
  }

  public static func labels(of kind: PeriodKind, containing anchor: Date) -> PeriodLabels {
    let start = start(of: kind, containing: anchor)
    switch kind {
    case .week:
      let end = add(.day, 6, to: start)
      return PeriodLabels(trigger: kind.title, dates: .range(first: dayFormatter.string(from: start),
                                                             last: dayFormatter.string(from: end)))
    case .month:
      return PeriodLabels(trigger: kind.title, dates: .single(monthFormatter.string(from: start)))
    case .quarter:
      let end = end(of: kind, containing: anchor)
      return PeriodLabels(trigger: kind.title, dates: .range(first: monthFormatter.string(from: start),
                                                             last: monthFormatter.string(from: end)))
    case .year:
      return PeriodLabels(trigger: kind.title, dates: .single(String(calendar.component(.year, from: start))))
    }
  }

  /// Steps the period by `delta` whole units, keeping the day (web: `stepPeriod`).
  public static func stepped(_ kind: PeriodKind, from anchor: Date, by delta: Int) -> Date {
    guard let months = months(in: kind) else { return add(.day, 7 * delta, to: anchor) }
    return add(.month, months * delta, to: anchor)
  }

  /// Every label a pill can show in `kind`, one per month (`period.ts` `pillSamples`): the pill
  /// takes the widest, so stepping through a unit never changes its width. Weeks sample day 10 of
  /// each month (the figures are tabular, so every day is as wide); months and quarters, each
  /// short name; years, "0000" (as wide as any year in tabular figures).
  public static func sizerLabels(for kind: PeriodKind) -> [String] {
    if kind == .year { return ["0000"] }
    let formatter = kind == .week ? dayFormatter : monthFormatter
    return (1...12).compactMap { month in
      calendar.date(from: DateComponents(year: 2026, month: month, day: 10)).map(formatter.string)
    }
  }

  /// Gregorian day and month arithmetic cannot fail; the fallback only satisfies the optional.
  private static func add(_ component: Calendar.Component, _ value: Int, to date: Date) -> Date {
    calendar.date(byAdding: component, value: value, to: date) ?? date
  }
}
