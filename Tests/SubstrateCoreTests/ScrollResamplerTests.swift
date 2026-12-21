import XCTest
import ZeroKitCore

final class ScrollResamplerTests: XCTestCase {
  /// A steady swipe: trackpad events every ~8.3 ms on their own clock (jittered by up to ±0.5 ms,
  /// out of phase with the display), each reaching the app 0.5–7 ms after it happened, as the
  /// event queue delivers them; frames at 120 Hz.
  private func swipe(seconds: Double, speed: Double = 960, eventPhase: Double = 0.0031)
    -> (events: [(t: Double, arrival: Double, dy: Double)], frames: [Double]) {
    var rng = SeededRandom(seed: 7)
    var events: [(Double, Double, Double)] = []
    var t = eventPhase
    var last = 0.0
    while t < seconds {
      let stamp = t + Double.random(in: -0.0005...0.0005, using: &rng)
      let arrival = stamp + Double.random(in: 0.0005...0.007, using: &rng)
      events.append((stamp, arrival, speed * (stamp - last)))
      last = stamp
      t += 1.0 / 120
    }
    let frames = stride(from: 0.0, to: seconds + 0.1, by: 1.0 / 120).map { $0 }
    return (events, frames)
  }

  /// Plays events into the resampler as they'd arrive before each frame; returns per-frame moves.
  private func play(_ events: [(t: Double, arrival: Double, dy: Double)], frames: [Double], scale: Double = 2)
    -> [Double] {
    var r = ScrollResampler(scale: scale)
    var next = 0
    var moves: [Double] = []
    var previous = frames.first ?? 0
    for now in frames {
      while next < events.count, events[next].arrival <= now {
        r.addPrecise(events[next].dy, at: events[next].t, arrival: events[next].arrival)
        next += 1
      }
      moves.append(r.step(now: now, dt: now - previous))
      previous = now
    }
    return moves
  }

  func testASteadySwipeMovesEvenlyEveryFrame() {
    let (events, frames) = swipe(seconds: 1)
    let moves = play(events, frames: frames)
    // Once the delivery delay is measured (the first ~60 ms) and until the swipe stops, every
    // frame moves 8 pt ± one device pixel.
    let steady = moves[8..<(moves.count - 16)]
    for move in steady {
      XCTAssertEqual(move, 8, accuracy: 0.5 + 0.0001, "uneven frame: \(steady.map { $0 })")
    }
    // Applying each event as it arrives (what the canvas did) gives 0, 8 and 16 pt frames.
    var direct: [Double] = [], next = 0
    for now in frames {
      var sum = 0.0
      while next < events.count, events[next].arrival <= now { sum += events[next].dy; next += 1 }
      direct.append(sum)
    }
    XCTAssertGreaterThan(direct[8..<(direct.count - 16)].filter { abs($0 - 8) > 4 }.count, 5)
  }

  func testEveryPositionIsOnTheDevicePixelGridAndNothingIsLost() {
    let (events, frames) = swipe(seconds: 0.5, speed: 333.3)
    var position = 0.0
    for move in play(events, frames: frames, scale: 2) {
      position += move
      XCTAssertEqual((position * 2).rounded(), position * 2, accuracy: 1e-9)
    }
    let total = events.reduce(0) { $0 + $1.dy }
    XCTAssertEqual(position, (total * 2).rounded() / 2, accuracy: 1e-9)
  }

  func testAPauseDoesNotSmearTheNextMoveAcrossIt() {
    var r = ScrollResampler(scale: 2)
    r.addPrecise(10, at: 0)
    var shown = 0.0
    for i in 1...10 { shown += r.step(now: Double(i) / 120, dt: 1.0 / 120) }
    XCTAssertEqual(shown, 10)
    XCTAssertTrue(r.isSettled)
    // Half a second later: the new move shows within about two frames, not spread over the pause.
    r.addPrecise(6, at: 0.5)
    shown = 0
    for i in 0..<3 { shown += r.step(now: 0.5 + Double(i) / 120 + 0.002, dt: 1.0 / 120) }
    XCTAssertEqual(shown, 6)
  }

  func testAWheelNotchEasesOutAndStacks() {
    var r = ScrollResampler(scale: 2)
    r.addWheel(40)
    var moves: [Double] = []
    var t = 0.0
    while !r.isSettled, moves.count < 120 { t += 1.0 / 120; moves.append(r.step(now: t, dt: 1.0 / 120)) }
    XCTAssertEqual(moves.reduce(0, +), 40)
    XCTAssertGreaterThan(moves.count, 6, "eased, not a jump")
    XCTAssertLessThan(Double(moves.count) / 120, 0.25)
    XCTAssertGreaterThanOrEqual(moves.first!, moves.last!, "eases out")
    XCTAssertTrue(moves.allSatisfy { $0 >= 0 })
    // A second notch mid-ease adds to what's left.
    r.addWheel(40); _ = r.step(now: t + 1.0 / 120, dt: 1.0 / 120)
    r.addWheel(40)
    var rest = 0.0
    while !r.isSettled { t += 1.0 / 120; rest += r.step(now: t, dt: 1.0 / 120) }
    XCTAssertGreaterThan(rest, 40)
  }
}

/// SplitMix64, so the swipe is the same on every run.
private struct SeededRandom: RandomNumberGenerator {
  var state: UInt64
  init(seed: UInt64) { state = seed }
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}
