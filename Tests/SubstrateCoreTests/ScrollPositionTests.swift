import XCTest
@testable import SubstrateCore

final class ScrollPositionTests: XCTestCase {
  private func run(_ s: inout ScrollPosition, ms: Double, hz: Double = 120) {
    var t = 0.0
    while t < ms - 1e-9 { _ = s.step(dtMs: 1000 / hz); t += 1000 / hz }
  }

  func testTrackpadDeltasApplyOneToOne() {
    var s = ScrollPosition()
    for dy in [3.25, 7.5, 0.4, -1.15] { s.gesture(dy) }
    XCTAssertEqual(s.value, 10, accuracy: 1e-9)
    XCTAssertFalse(s.isMoving, "nothing simulated after a trackpad delta")
  }

  func testWheelEasingIsFrameRateIndependent() {
    var a = ScrollPosition(), b = ScrollPosition()
    a.wheel(100); b.wheel(100)
    run(&a, ms: 100, hz: 120)
    run(&b, ms: 100, hz: 60)
    XCTAssertEqual(a.value, b.value, accuracy: 1e-6)
    XCTAssertEqual(a.value, 100 * (1 - exp(-ScrollPosition.wheelDamping * 0.1)), accuracy: 1e-6)
  }

  func testFastWheelSpinsAccumulateSmoothly() {
    var s = ScrollPosition()
    var last = 0.0
    var moves: [Double] = []
    for frame in 0..<60 {
      if frame % 3 == 0 && frame < 30 { s.wheel(40) }   // ten notches, 40 Hz
      _ = s.step(dtMs: 1000 / 120)
      moves.append(s.value - last)
      last = s.value
    }
    run(&s, ms: 1000)
    XCTAssertEqual(s.value, 400, accuracy: 1e-9)
    XCTAssertTrue(moves.allSatisfy { $0 >= 0 }, "never backs up")
    XCTAssertTrue(moves[..<30].allSatisfy { $0 > 0 }, "never stalls while notches keep coming")
  }

  func testAGestureInterruptsAWheelEaseOrSpringWhereItIs() {
    var s = ScrollPosition()
    s.wheel(200)
    run(&s, ms: 50)
    let mid = s.value
    s.gesture(1)
    XCTAssertEqual(s.value, mid + 1, accuracy: 1e-9)
    XCTAssertFalse(s.isMoving)
    s.scroll(to: 1000, animated: true)
    run(&s, ms: 100)
    let partway = s.value
    s.gesture(-2)
    run(&s, ms: 500)
    XCTAssertEqual(s.value, partway - 2, accuracy: 1e-9)
  }

  func testRetargetingASpringKeepsItsVelocity() {
    var s = ScrollPosition()
    s.scroll(to: 1000, animated: true)
    run(&s, ms: 120)
    let before = s.velocity
    XCTAssertGreaterThan(before, 0)
    s.scroll(to: 2000, animated: true)
    _ = s.step(dtMs: 1000 / 120)
    XCTAssertEqual(s.velocity, before, accuracy: abs(before) * 0.2, "no jolt on retarget")
    run(&s, ms: 2000)
    XCTAssertEqual(s.value, 2000, accuracy: 0.01)
    XCTAssertFalse(s.isMoving)
  }

  func testDrawsAtWholeDevicePixelsButKeepsTheExactOffset() {
    var s = ScrollPosition()
    s.gesture(0.3); s.gesture(0.3)
    XCTAssertEqual(s.value, 0.6, accuracy: 1e-9)
    XCTAssertEqual(s.presented(scale: 2), 0.5)
    XCTAssertEqual(s.presented(scale: 3), 2.0 / 3, accuracy: 1e-9)
  }

  func testClampingTrimsAWheelTarget() {
    var s = ScrollPosition(90)
    s.wheel(100)
    s.clamp(to: 0...120)
    run(&s, ms: 1000)
    XCTAssertEqual(s.value, 120, accuracy: 1e-9)
  }
}

final class ScrollBounceTests: XCTestCase {
  private func bouncing(_ value: Double = 0) -> ScrollPosition {
    var s = ScrollPosition(value)
    s.bounces = true
    s.dimension = 800
    s.clamp(to: 0...1000)
    return s
  }

  /// Steps at 120 Hz until still (or `ms`), returning each frame's value.
  private func settle(_ s: inout ScrollPosition, ms: Double = 2000) -> [Double] {
    var values: [Double] = []
    var t = 0.0
    while t < ms, s.step(dtMs: 1000 / 120) || t == 0 {
      values.append(s.value)
      s.clamp(to: 0...1000)
      t += 1000 / 120
    }
    return values
  }

  func testAFingerPastTheTopMeetsARubberBand() {
    var s = bouncing()
    for _ in 0..<30 { s.gesture(-10) }
    let stretch = 800 * (1 - 1 / (300 * ScrollPosition.rubberBand / 800 + 1))
    XCTAssertEqual(s.value, -stretch, accuracy: 1e-6)
    XCTAssertGreaterThan(s.value, -150, "300 pt of finger shows well under half of it")
    // Back the other way it retraces the band exactly.
    for _ in 0..<30 { s.gesture(10) }
    XCTAssertEqual(s.value, 0, accuracy: 1e-6)
  }

  func testLiftingPastAnEdgeSpringsBackWithoutPassingIt() {
    var s = bouncing()
    for _ in 0..<20 { s.gesture(-10) }
    s.release()
    let values = settle(&s)
    XCTAssertEqual(s.value, 0, accuracy: 1e-9)
    XCTAssertTrue(values.allSatisfy { $0 <= 1e-6 }, "no bounce past the edge")
    XCTAssertLessThan(Double(values.count) / 120, 0.8)
    // Momentum after a lift past the edge is ignored.
    s.gesture(-20, phase: .momentum)
    XCTAssertEqual(s.value, 0, accuracy: 1e-9)
  }

  func testMomentumCarriesPastTheBottomAndSpringsBack() {
    var s = bouncing(900)
    for _ in 0..<3 { _ = s.step(dtMs: 1000 / 120) }
    // A flick: 40 pt per frame (4,800 pt/s) runs into the bottom edge.
    var hit = false
    for _ in 0..<10 where !hit {
      s.gesture(40, phase: .momentum)
      _ = s.step(dtMs: 1000 / 120)
      hit = s.isMoving
    }
    XCTAssertTrue(hit)
    let values = settle(&s)
    let peak = values.max()! - 1000
    XCTAssertGreaterThan(peak, 20)
    XCTAssertLessThan(peak, 90, "capped however fast the flick")
    XCTAssertEqual(s.value, 1000, accuracy: 1e-9)
    // The rest of that momentum is ignored.
    s.gesture(40, phase: .momentum)
    XCTAssertEqual(s.value, 1000, accuracy: 1e-9)
  }

  func testCatchingABounceCarriesOnFromWhatsShown() {
    var s = bouncing()
    for _ in 0..<20 { s.gesture(-10) }
    s.release()
    for _ in 0..<6 { _ = s.step(dtMs: 1000 / 120) }
    let shown = s.value
    XCTAssertLessThan(shown, 0)
    s.gesture(0.001)
    XCTAssertEqual(s.value, shown, accuracy: 0.01, "no jump where the finger lands")
  }

  func testTheWheelDoesNotStretchTheEdges() {
    var s = bouncing(10)
    s.wheel(-200)
    let values = settle(&s)
    XCTAssertTrue(values.allSatisfy { $0 >= 0 })
    XCTAssertEqual(s.value, 0, accuracy: 1e-9)
  }
}
