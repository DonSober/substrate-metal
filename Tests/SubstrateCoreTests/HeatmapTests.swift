import XCTest
@testable import SubstrateCore

/// The heat map's data, scale, geometry and motion against `heatmap.tsx`, `scale.ts` and
/// `map-motion.ts`, on the reference clock (Dec 20, 2026, 12:00 local).
final class HeatmapTests: XCTestCase {
  private let days = Days(now: PeriodCalendar.calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 12))!)

  // MARK: Scale

  func testScaleIsLogarithmicFromQuietestToBusiest() {
    let scale = HeatScale([1, 2, 4, 8])
    XCTAssertEqual(scale.position(1), 0)
    XCTAssertEqual(scale.position(2), 1.0 / 3, accuracy: 1e-12, "1 → 2 is as big a step as 2 → 4")
    XCTAssertEqual(scale.position(4), 2.0 / 3, accuracy: 1e-12)
    XCTAssertEqual(scale.position(8), 1)
  }

  func testScaleFencesOutliers() {
    // Quartiles of the logs: Q1 = 0, Q3 = log 2, so the fence is log 2 + 1.5 log 2 = log 5.66.
    let scale = HeatScale([1, 1, 1, 2, 2, 2, 100])
    XCTAssertEqual(scale.position(100), 1)
    XCTAssertEqual(scale.position(2), log(2) / (2.5 * log(2)), accuracy: 1e-12, "the outlier doesn't stretch the scale")
  }

  func testScaleWithOneCountIsFull() {
    XCTAssertEqual(HeatScale([3, 3]).position(3), 1)
    XCTAssertEqual(HeatScale([]).position(1), 1)
  }

  func testQuantileInterpolatesLinearly() {
    XCTAssertEqual(HeatScale.quantile([1, 2, 3, 4], 0.25), 1.75, accuracy: 1e-12)
    XCTAssertEqual(HeatScale.quantile([1, 2, 3, 4], 0.75), 3.25, accuracy: 1e-12)
  }

  // MARK: Days

  func testDaysCountPaymentsOpenBalancesAndDrafts() {
    let docs = DocSeed.load(days: days)
    let heat = HeatDays(docs, days: days)
    var collected = 0, due = 0, drafts = 0
    for doc in docs {
      collected += doc.payments.reduce(0) { $0 + $1.amount }
      if doc.status == .draft { drafts += doc.amount } else { due += doc.openBalance }
    }
    var seen = Set<String>()
    var sums = (collected: 0, due: 0, drafts: 0)
    for doc in docs {
      for iso in doc.payments.map(\.at) + [doc.dueAt] where seen.insert(iso).inserted {
        let day = heat[iso]
        sums.collected += day.collected.amount
        sums.due += day.due.amount
        sums.drafts += day.drafts.amount
      }
    }
    XCTAssertEqual(sums.collected, collected)
    XCTAssertEqual(sums.due, due)
    XCTAssertEqual(sums.drafts, drafts)
    XCTAssertGreaterThan(heat.activeCount, 0)
  }

  func testAnEmptyDayHasNoHeat() {
    let heat = HeatDays([], days: days)
    let day = heat["2026-12-25"]
    XCTAssertNil(day.heat)
    XCTAssertEqual(day.count, 0)
    XCTAssertEqual(day.offset, 5)
  }

  func testOpenBalanceIsWhatIsStillOwed() {
    let docs = DocSeed.load(days: days)
    for doc in docs {
      switch doc.status {
      case .unpaid, .partial: XCTAssertEqual(doc.openBalance, max(0, doc.amount - doc.paidAmount))
      default: XCTAssertEqual(doc.openBalance, 0)
      }
    }
  }

  // MARK: Geometry

  func testGeometryMatchesTheWebAtTheReferenceWidth() {
    // `rest-boxes.json`: the viewport is 778.75 wide, tiles 18 on a 22 pt row pitch.
    let g = HeatmapGeometry(width: 800, scale: 2)
    XCTAssertEqual(g.cols, 35)
    XCTAssertEqual(g.cell, 18)
    XCTAssertEqual(g.gap, 4)
    XCTAssertEqual(g.colGap, 4.375)
    XCTAssertEqual(g.mapWidth, 778.75)
    XCTAssertEqual(g.future, 4)
    XCTAssertEqual(g.height, 170, "the month row and seven rows; the web's 172 adds the grid's half-gap padding")
  }

  func testStripRunsSundayToSaturdayAcrossTheTimeline() {
    let strip = HeatStrip(HeatDays([], days: days), days: days)
    XCTAssertEqual(days.calendar.component(.weekday, from: strip.start), 1, "starts on a Sunday")
    XCTAssertEqual(strip.days.count, strip.weeks * 7)
    XCTAssertEqual(strip.days[strip.todayIndex].iso, "2026-12-20")
    XCTAssertEqual(strip.todayIndex % 7, 0, "Dec 20, 2026 is a Sunday")
    // Months are labelled at least three columns apart, in order.
    for (a, b) in zip(strip.months, strip.months.dropFirst()) { XCTAssertGreaterThanOrEqual(b.col - a.col, 3) }
    let g = HeatmapGeometry(width: 800, scale: 2)
    // Today's week sits four columns from the right end.
    XCTAssertEqual(strip.todayIndex / 7 - strip.home(g), g.cols - 1 - g.future)
    let limits = strip.limits(g)
    XCTAssertLessThan(limits.lowerBound, 0)
    XCTAssertGreaterThan(limits.upperBound, 0)
    // The window can reach back to the timeline's start (Oct 1, 2023) and on to its end (Apr 1, 2028).
    let firstShown = strip.days[(strip.home(g) + Int(limits.lowerBound)) * 7].iso
    let lastShown = strip.days[(strip.home(g) + Int(limits.upperBound) + g.cols) * 7 - 1].iso
    XCTAssertLessThanOrEqual(firstShown, "2023-10-01")
    XCTAssertGreaterThanOrEqual(lastShown, "2028-03-31")
  }

  func testHeatRangeEndsAreTheWebsColours() {
    // `oklch(73.92% 0.1576 235.34)` is outside sRGB but inside Display P3: shown whole, not clipped.
    let busy = HeatColors.fill(1)
    XCTAssertEqual(busy, DisplayColor.oklch(0.7392, 0.1576, 235.34))
    XCTAssertGreaterThan(busy.x, 0.2, "sRGB would have clipped red to 0")
    XCTAssertLessThan(busy.z, 1)
    XCTAssertEqual(HeatColors.fill(nil), Theme.color(.chart.background.recessed))
  }

  // MARK: Motion

  private func motion() -> MapMotion {
    var m = MapMotion()
    m.limits = -100...20
    m.span = 35
    m.weekPt = 22.375
    return m
  }

  /// Fingers move `weeksPerFrame` each frame for `frames` frames at 120 Hz, then lift; runs until
  /// the map rests (or `ms` passes). Returns the frames it took to rest.
  @discardableResult
  private func swipe(_ m: inout MapMotion, weeksPerFrame: Double, frames: Int, ms: Double = 3000) -> Int {
    m.touch()
    for _ in 0..<frames {
      m.feed(weeksPerFrame)
      m.advance(dtMs: 1000 / 120)
    }
    m.lift()
    var n = 0
    while m.isMoving && Double(n) * 1000 / 120 < ms {
      m.advance(dtMs: 1000 / 120)
      n += 1
    }
    return n
  }

  func testFingersMoveTheMapOneToOne() {
    var m = motion()
    m.touch()
    m.feed(1.25)
    m.feed(0.5)
    XCTAssertEqual(m.value, 1.75, accuracy: 1e-12)
    XCTAssertTrue(m.isTracking)
    XCTAssertFalse(m.isSlow, "the hover hides under the fingers")
  }

  func testAThrowCoastsOntoAWholeWeek() {
    var m = motion()
    swipe(&m, weeksPerFrame: 0.3, frames: 12)
    XCTAssertFalse(m.isMoving)
    XCTAssertEqual(m.value, m.value.rounded(), "rests on a week")
    // 36 weeks/s on 200 ms of friction carries it about 7 weeks past where the fingers left it.
    XCTAssertGreaterThan(m.value, 3.6 + 5)
    XCTAssertTrue(m.isSlow)
  }

  func testAGlideNeverOvershootsItsWeek() {
    var m = motion()
    m.touch()
    for _ in 0..<12 {
      m.feed(0.3)
      m.advance(dtMs: 1000 / 120)
    }
    m.lift()
    let destination = m.destination
    var last = m.value
    while m.isMoving {
      m.advance(dtMs: 1000 / 120)
      XCTAssertGreaterThanOrEqual(m.value, last - 1e-9, "one deceleration, never back")
      XCTAssertLessThanOrEqual(m.value, destination + 1e-9)
      last = m.value
    }
    XCTAssertEqual(m.value, destination)
  }

  func testASlowReleaseLandsOnTheNearestWeek() {
    var m = motion()
    swipe(&m, weeksPerFrame: 0.004, frames: 100)
    XCTAssertEqual(m.value, 0, "0.4 weeks of crawl lands back on the week it started from")
  }

  func testFingersHeldStillThrowNothing() {
    var m = motion()
    m.touch()
    for _ in 0..<12 {
      m.feed(0.3)
      m.advance(dtMs: 1000 / 120)
    }
    for _ in 0..<12 { m.advance(dtMs: 1000 / 120) } // 100 ms without movement
    m.lift()
    XCTAssertEqual(m.destination, 4, "lands on the week under the fingers (3.6)")
  }

  func testTheEndsStretchAndSpringBack() {
    var m = motion()
    m.jump(to: 20)
    m.touch()
    m.feed(10)
    XCTAssertGreaterThan(m.value, 20)
    XCTAssertLessThan(m.value, 20 + MapMotion.stretch, "stretches less than the fingers moved, at most 3 weeks")
    for _ in 0..<6 { m.advance(dtMs: 1000 / 120) }
    m.lift()
    while m.isMoving { m.advance(dtMs: 1000 / 120) }
    XCTAssertEqual(m.value, 20)
  }

  func testAThrowIntoAnEndComesBackToIt() {
    var m = motion()
    m.jump(to: 15)
    swipe(&m, weeksPerFrame: 0.3, frames: 12)
    XCTAssertEqual(m.value, 20)
  }

  func testAThrowIsCappedAtFiftyTwoWeeks() {
    var m = motion()
    swipe(&m, weeksPerFrame: -5, frames: 6)
    XCTAssertGreaterThanOrEqual(m.value, -30 - 52 - 1)
  }

  func testAPressBrakesAGlide() {
    var free = motion(), braked = motion()
    swipe(&free, weeksPerFrame: 0.3, frames: 12)
    braked.touch()
    for _ in 0..<12 {
      braked.feed(0.3)
      braked.advance(dtMs: 1000 / 120)
    }
    braked.lift()
    for _ in 0..<3 { braked.advance(dtMs: 1000 / 120) }
    XCTAssertTrue(braked.brake())
    while braked.isMoving { braked.advance(dtMs: 1000 / 120) }
    XCTAssertLessThan(braked.value, free.value)
    XCTAssertEqual(braked.value, braked.value.rounded())
  }

  func testHoverReturnsAsAGlideSlows() {
    var m = motion()
    m.touch()
    for _ in 0..<12 {
      m.feed(0.3)
      m.advance(dtMs: 1000 / 120)
    }
    m.lift()
    var slowWhileMoving = false
    while m.isMoving {
      m.advance(dtMs: 1000 / 120)
      if m.isSlow && m.isMoving { slowWhileMoving = true }
    }
    XCTAssertTrue(slowWhileMoving, "the hover comes back for the last short drift")
  }
}
