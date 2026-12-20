import Foundation

/// The period units M1 supports. Quarter and year follow in M2 (see docs/PLAN.md).
/// Mirrors `period.ts` on the web: a week runs Sunday to Saturday; a month is its calendar month.
enum PeriodKind: String, CaseIterable {
  case week
  case month

  var triggerLabel: String {
    switch self {
    case .week: "Week"
    case .month: "Month"
    }
  }

  var key: Character {
    switch self {
    case .week: "w"
    case .month: "m"
    }
  }
}

/// What the period bar shows: the trigger's name and the pills of the dates.
struct PeriodLabels: Equatable {
  let trigger: String
  /// Week: the first and last day ("Dec 20", "Dec 26"). Month: one pill ("December").
  let pills: [String]
}

enum PeriodModel {
  static let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.firstWeekday = 1 // Sunday
    calendar.locale = Locale(identifier: "en_US_POSIX")
    return calendar
  }()

  private static let dayFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "MMM d"
    return formatter
  }()

  private static let monthFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "MMMM"
    return formatter
  }()

  /// The first day of the period that holds `anchor`.
  static func start(of kind: PeriodKind, containing anchor: Date) -> Date {
    switch kind {
    case .week:
      let day = calendar.startOfDay(for: anchor)
      let weekday = calendar.component(.weekday, from: day) // 1 = Sunday
      let back = (weekday - calendar.firstWeekday + 7) % 7
      return calendar.date(byAdding: .day, value: -back, to: day)!
    case .month:
      let comps = calendar.dateComponents([.year, .month], from: anchor)
      return calendar.date(from: comps)!
    }
  }

  static func labels(of kind: PeriodKind, containing anchor: Date) -> PeriodLabels {
    let start = start(of: kind, containing: anchor)
    switch kind {
    case .week:
      let end = calendar.date(byAdding: .day, value: 6, to: start)!
      return PeriodLabels(trigger: kind.triggerLabel, pills: [dayFormatter.string(from: start), dayFormatter.string(from: end)])
    case .month:
      return PeriodLabels(trigger: kind.triggerLabel, pills: [monthFormatter.string(from: start)])
    }
  }

  /// Steps the period by one whole unit, keeping the place (web: `stepPeriod`).
  static func stepped(_ kind: PeriodKind, from anchor: Date, by delta: Int) -> Date {
    switch kind {
    case .week: calendar.date(byAdding: .day, value: 7 * delta, to: anchor)!
    case .month: calendar.date(byAdding: .month, value: delta, to: anchor)!
    }
  }
}
