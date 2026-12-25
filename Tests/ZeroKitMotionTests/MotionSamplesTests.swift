import XCTest
@testable import ZeroKitMotion

/// Each test replays samples recorded from Motion 15.0.3 (`tools/motion-samples.mjs`) and requires
/// the Swift port to agree to within 1e-9 (relative to the value's scale).
final class MotionSamplesTests: XCTestCase {
  struct Sample: Decodable { var t: Double; var value: Double; var done: Bool; var velocity: Double? }
  struct SpringOptions: Decodable {
    var from, to: Double
    var stiffness, damping, mass, duration, bounce, visualDuration, velocity: Double?
  }
  struct SpringCase: Decodable { var options: SpringOptions; var samples: [Sample] }
  struct RetargetCase: Decodable {
    var options: SpringOptions; var retargetAt: Double; var newTo: Double; var fromValue: Double; var velocity: Double
    var samples: [Sample]
  }
  struct BezierPoint: Decodable { var x: Double; var y: Double }
  struct InertiaOptions: Decodable { var from: Double; var velocity: Double; var power, timeConstant, min, max: Double? }
  struct InertiaCase: Decodable { var options: InertiaOptions; var samples: [Sample] }
  struct Fixture: Decodable {
    var springs: [String: SpringCase]
    var retargets: [String: RetargetCase]
    var beziers: [String: [BezierPoint]]
    var inertias: [String: InertiaCase]
  }

  func load() throws -> Fixture {
    let url = try XCTUnwrap(Bundle.module.url(forResource: "motion-samples", withExtension: "json", subdirectory: "Fixtures"))
    return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
  }

  func make(_ o: SpringOptions) -> MotionSpring {
    MotionSpring(MotionSpringOptions(
      from: o.from, to: o.to, stiffness: o.stiffness, damping: o.damping, mass: o.mass, duration: o.duration,
      bounce: o.bounce, visualDuration: o.visualDuration, velocity: o.velocity ?? 0
    ))
  }

  func assertClose(_ a: Double, _ b: Double, _ what: String, scale: Double = 1, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a, b, accuracy: 1e-9 * max(1, abs(scale), abs(b)), what, file: file, line: line)
  }

  func testSprings() throws {
    for (name, c) in try load().springs {
      let spring = make(c.options)
      for s in c.samples {
        let state = spring.next(s.t)
        assertClose(state.value, s.value, "\(name) value at \(s.t)", scale: c.options.to)
        XCTAssertEqual(state.done, s.done, "\(name) done at \(s.t)")
        if let v = s.velocity { assertClose(spring.velocity(at: s.t), v, "\(name) velocity at \(s.t)", scale: c.options.to) }
      }
    }
  }

  func testRetargetedSprings() throws {
    for (name, c) in try load().retargets {
      let spring = make(c.options)
      let value = spring.next(c.retargetAt).value
      assertClose(value, c.fromValue, "\(name) value before retarget", scale: 100)
      assertClose(spring.velocity(at: c.retargetAt), c.velocity, "\(name) velocity before retarget", scale: 100)
      spring.retarget(from: value, to: c.newTo, velocity: spring.velocity(at: c.retargetAt))
      for s in c.samples {
        let state = spring.next(s.t)
        assertClose(state.value, s.value, "\(name) retargeted value at \(s.t)", scale: 100)
        XCTAssertEqual(state.done, s.done, "\(name) retargeted done at \(s.t)")
        if let v = s.velocity { assertClose(spring.velocity(at: s.t), v, "\(name) retargeted velocity at \(s.t)", scale: 100) }
      }
    }
  }

  func testCubicBeziers() throws {
    for (key, points) in try load().beziers {
      let p = key.split(separator: ",").map { Double($0)! }
      let ease = motionCubicBezier(p[0], p[1], p[2], p[3])
      for pt in points { assertClose(ease(pt.x), pt.y, "bezier \(key) at \(pt.x)") }
    }
  }

  func testInertia() throws {
    for (name, c) in try load().inertias {
      let o = c.options
      let g = MotionInertia(
        from: o.from, velocity: o.velocity, power: o.power ?? 0.8, timeConstant: o.timeConstant ?? 325, min: o.min, max: o.max
      )
      for s in c.samples {
        let state = g.next(s.t)
        assertClose(state.value, s.value, "\(name) inertia value at \(s.t)", scale: 300)
        XCTAssertEqual(state.done, s.done, "\(name) inertia done at \(s.t)")
      }
    }
  }
}

/// `MotionValue` keeps Motion's semantics: a new animation inherits the current velocity.
final class MotionValueTests: XCTestCase {
  func testRetargetInheritsVelocityAndSettles() {
    var v = MotionValue(0)
    v.animate(to: 100, with: MotionTransition.spring(stiffness: 305, damping: 35, mass: 1))
    for _ in 0..<7 { v.advance(dtMs: 1000.0 / 120) }
    XCTAssertGreaterThan(v.velocity, 0)
    let before = v.value
    v.animate(to: 0, with: MotionTransition.spring(stiffness: 305, damping: 35, mass: 1))
    v.advance(dtMs: 1000.0 / 120)
    XCTAssertGreaterThan(v.value, before - 0.5, "carries its upward speed into the reversal")
    var frames = 0
    while v.advance(dtMs: 1000.0 / 120), frames < 600 { frames += 1 }
    XCTAssertEqual(v.value, 0)
    XCTAssertFalse(v.isAnimating)
  }

  func testTweenReachesTargetExactly() {
    var v = MotionValue(0)
    v.animate(to: 1, with: MotionTransition.tween(durationMs: 300, ease: motionCubicBezier(0.25, 1, 0.5, 1)))
    var frames = 0
    while v.advance(dtMs: 1000.0 / 120) { frames += 1 }
    XCTAssertEqual(v.value, 1)
    XCTAssertEqual(frames, 36, accuracy: 1) // 0.3 s at 120 Hz
  }
}
