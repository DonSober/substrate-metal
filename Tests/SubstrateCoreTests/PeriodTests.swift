import XCTest
@testable import SubstrateCore

final class PeriodTests: XCTestCase {
  private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
    PeriodCalendar.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
  }

  func testWeekRunsSundayToSaturday() {
    // Dec 20, 2026 is a Sunday; every day of that week maps to it.
    for day in 20...26 {
      XCTAssertEqual(PeriodCalendar.labels(of: .week, containing: date(2026, 12, day)).dates,
                     .range(first: "Dec 20", last: "Dec 26"), "Dec \(day)")
    }
    XCTAssertEqual(PeriodCalendar.labels(of: .week, containing: date(2026, 12, 19)).dates,
                   .range(first: "Dec 13", last: "Dec 19"))
  }

  func testWeekCrossesTheYear() {
    XCTAssertEqual(PeriodCalendar.labels(of: .week, containing: date(2026, 12, 30)).dates,
                   .range(first: "Dec 27", last: "Jan 02"), "days are zero-padded")
  }

  func testMonthShowsOnePill() {
    let labels = PeriodCalendar.labels(of: .month, containing: date(2026, 12, 20))
    XCTAssertEqual(labels.trigger, "Month")
    XCTAssertNil(labels.first)
    XCTAssertEqual(labels.last, "Dec", "the short month name")
  }

  func testStepping() {
    XCTAssertEqual(PeriodCalendar.labels(of: .week, containing: PeriodCalendar.stepped(.week, from: date(2026, 12, 20), by: 1)).last,
                   "Jan 02")
    XCTAssertEqual(PeriodCalendar.labels(of: .month, containing: PeriodCalendar.stepped(.month, from: date(2026, 12, 20), by: -1)).last,
                   "Nov")
  }

  func testSizersAreOnePerMonth() {
    XCTAssertEqual(PeriodCalendar.sizerLabels(for: .week).first, "Jan 10")
    XCTAssertEqual(PeriodCalendar.sizerLabels(for: .week).count, 12)
    XCTAssertEqual(PeriodCalendar.sizerLabels(for: .month), ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
                                                              "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"])
  }
}
