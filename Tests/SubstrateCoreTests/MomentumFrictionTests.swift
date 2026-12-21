import XCTest
import ZeroKitCore

final class MomentumFrictionTests: XCTestCase {
  /// A system-like momentum stream: speed `v0`·e^(−t/τ), one delta per 1/120 s, for two seconds.
  private func stream(v0: Double = 3000, tau: Double = 0.3) -> [(t: Double, dy: Double)] {
    (0..<240).map { i in
      let t = Double(i) / 120
      return (t, v0 * exp(-t / tau) / 120)
    }
  }

  func testNoFrictionLeavesTheSystemsMomentum() {
    var f = MomentumFriction(friction: 0)
    f.begin(at: 0)
    for (t, dy) in stream() { XCTAssertEqual(f.damp(dy, at: t), dy) }
  }

  func testFrictionShortensTheGlideWithoutAJoltAtTheStart() {
    let k = 1.5, tau = 0.3
    var f = MomentumFriction(friction: k)
    f.begin(at: 0)
    let s = stream(tau: tau)
    var damped: [Double] = []
    for (t, dy) in s { if let d = f.damp(dy, at: t) { damped.append(d) } }
    XCTAssertEqual(damped[0], s[0].dy, accuracy: 1e-9, "full speed where the finger lifts")
    let ratio = damped.reduce(0, +) / s.map(\.dy).reduce(0, +)
    XCTAssertEqual(ratio, 1 / (1 + k * tau), accuracy: 0.03)
    XCTAssertTrue(f.isSpent, "the tail is dropped once it stops showing")
    XCTAssertLessThan(damped.count, 160, "stops well before the system's stream does")
  }

  func testAFingerDownStartsAfresh() {
    var f = MomentumFriction(friction: 1.5)
    f.begin(at: 0)
    _ = f.damp(1, at: 5)
    XCTAssertTrue(f.isSpent)
    f.reset()
    f.begin(at: 10)
    XCTAssertEqual(f.damp(4, at: 10), 4)
  }
}
