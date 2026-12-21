import CoreGraphics
import XCTest
@testable import SubstrateCore

/// The timeline scrubber under the heat map: its geometry against the web capture, and the brush's
/// motion.
final class TimelineTests: XCTestCase {
  private let days = Days(now: PeriodCalendar.calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 12))!)

  // MARK: Geometry

  /// `rest-boxes.json` at 1440 × 900.
  func testGeometryMatchesTheWeb() {
    let layout = PageLayout(viewport: PageLayout.referenceViewport)
    let box = layout.heatmapTimeline
    XCTAssertEqual(box, CGRect(x: 349, y: 388, width: 800, height: 61))
    let t = TimelineGeometry(box: box, scale: 2)
    XCTAssertEqual(t.track, CGRect(x: 352, y: 391, width: 794, height: 32))
    XCTAssertEqual(t.ticks, CGRect(x: 362, y: 399, width: 774, height: 16))
    XCTAssertEqual(t.years, CGRect(x: 352, y: 426, width: 794, height: 20))
    let ticks: [CGFloat] = [362, 405, 448, 491, 534, 576.5, 619.5, 662.5, 705.5, 748.5, 791.5, 834.5, 877.5,
                            920.5, 963, 1006, 1049, 1092, 1135]
    XCTAssertEqual((0...TimelineGeometry.quarters).map { t.tick($0).minX }, ticks)
    XCTAssertEqual(t.tick(0), CGRect(x: 362, y: 403, width: 1, height: 8), "October: short")
    XCTAssertEqual(t.tick(1), CGRect(x: 405, y: 399, width: 1, height: 16), "January: tall")
    XCTAssertEqual(t.yearColumn(0), CGRect(x: 362, y: 426, width: 86, height: 20))
    XCTAssertEqual(t.yearColumn(8).minX, 1050)
  }

  func testTheRestingBrushMatchesTheWeb() {
    let strip = HeatStrip(HeatDays([], days: days), days: days)
    let g = HeatmapGeometry(width: 800, scale: 2)
    let span = Double(strip.endDay - strip.firstDay)
    XCTAssertEqual(span, 1644, "Oct 1, 2023 to Apr 1, 2028")
    let start = Double(strip.home(g) * 7 - strip.firstDay)
    let t = TimelineGeometry(box: CGRect(x: 349, y: 388, width: 800, height: 61), scale: 2)
    let brush = t.brush(left: start / span, width: Double(g.cols * 7) / span)
    // `.hm-brush`: 810, 394, 129 × 26.
    XCTAssertEqual(brush, CGRect(x: 810, y: 394, width: 129, height: 26))
    XCTAssertEqual(strip.firstYear, 2024)
    XCTAssertEqual(strip.year(ofDay: strip.todayIndex), 2026)
  }

  func testBrushColoursAreTheWebsInP3() {
    // The edge, `oklch(73.689% 0.15821 235.851)`, is a colour sRGB can't show: P3 shows it whole.
    let edge = TimelineColors.brushEdge
    XCTAssertEqual(edge.x * 255, 81.9, accuracy: 1)
    XCTAssertEqual(edge.y * 255, 180.2, accuracy: 1)
    XCTAssertEqual(edge.z * 255, 248.7, accuracy: 1)
    XCTAssertEqual(TimelineColors.brushHatch.w, 0.12)
  }

  // MARK: Motion

  private func motion() -> MapMotion {
    var m = MapMotion()
    m.limits = -100...20
    m.span = 35
    m.weekPt = 22.375
    return m
  }

  private func rest(_ m: inout MapMotion, ms: Double = 3000) {
    var t = 0.0
    while m.isMoving && t < ms {
      m.advance(dtMs: 1000 / 120)
      t += 1000 / 120
    }
  }

  func testTheBrushMovesTheMapOneToOne() {
    var m = motion()
    m.grab()
    m.track(0.4)
    m.track(-1.5)
    XCTAssertEqual(m.value, -1.1, accuracy: 1e-12)
    XCTAssertTrue(m.isTracking)
    XCTAssertFalse(m.isSlow, "the hover hides while the brush is held")
  }

  func testLettingGoThrowsOntoAWeek() {
    var m = motion()
    m.grab()
    for _ in 0..<10 {
      m.track(0.5) // 60 weeks a second
      m.advance(dtMs: 1000 / 120)
    }
    m.release()
    XCTAssertTrue(m.isMoving)
    rest(&m)
    XCTAssertFalse(m.isMoving)
    XCTAssertEqual(m.value, m.value.rounded())
    // 0.06 weeks/ms on 80 ms of friction: about 5 weeks on.
    XCTAssertGreaterThan(m.value, 5 + 3)
    XCTAssertLessThan(m.value, 5 + 7)
  }

  func testABrushHeldStillLandsWhereItIs() {
    var m = motion()
    m.grab()
    for _ in 0..<10 {
      m.track(0.5)
      m.advance(dtMs: 1000 / 120)
    }
    for _ in 0..<10 { m.advance(dtMs: 1000 / 120) }
    m.release()
    rest(&m)
    XCTAssertEqual(m.value, 5)
  }

  func testTheBrushStretchesPastAnEndAndComesBack() {
    var m = motion()
    m.grab()
    m.track(25) // 5 weeks past the end
    XCTAssertGreaterThan(m.value, 20)
    XCTAssertLessThan(m.value, 22, "rubber-banded")
    for _ in 0..<10 { m.advance(dtMs: 1000 / 120) }
    m.release()
    rest(&m)
    XCTAssertEqual(m.value, 20)
  }

  func testASeekLandsExactlyOnItsWeek() {
    var m = motion()
    m.seek(to: -40.4)
    XCTAssertEqual(m.destination, -40)
    XCTAssertTrue(m.isMoving)
    var overshot = false
    while m.isMoving {
      m.advance(dtMs: 1000 / 120)
      if m.value < -40 - 0.01 { overshot = true }
    }
    XCTAssertFalse(overshot)
    XCTAssertEqual(m.value, -40)
  }

  func testASeekIsClampedToTheEnds() {
    var m = motion()
    m.seek(to: 300)
    XCTAssertEqual(m.destination, 20)
    rest(&m)
    XCTAssertEqual(m.value, 20)
  }

  func testDraggingOnFromASeekBuildsOnIt() {
    var m = motion()
    m.seek(to: -30)
    m.advance(dtMs: 1000 / 120)
    m.track(2)
    XCTAssertTrue(m.isTracking)
    // It closes the gap to where the seek was heading, plus the drag.
    for _ in 0..<60 { m.advance(dtMs: 1000 / 120) }
    XCTAssertEqual(m.value, -28, accuracy: 0.01)
    m.release()
    rest(&m)
    XCTAssertEqual(m.value, -28)
  }

  func testGrabbingStopsAGlide() {
    var m = motion()
    m.seek(to: -60)
    for _ in 0..<5 { m.advance(dtMs: 1000 / 120) }
    m.grab()
    let held = m.value
    for _ in 0..<20 { m.advance(dtMs: 1000 / 120) }
    XCTAssertEqual(m.value, held, "caught where it was")
    XCTAssertGreaterThan(held, -60)
  }

  func testReduceMotionSeeksAtOnce() {
    var m = motion()
    m.reduceMotion = true
    m.seek(to: -12)
    XCTAssertEqual(m.value, -12)
    XCTAssertFalse(m.isMoving)
  }
}
