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
