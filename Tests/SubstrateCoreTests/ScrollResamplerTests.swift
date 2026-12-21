import XCTest
import ZeroKitCore

final class ScrollResamplerTests: XCTestCase {
  /// A deterministic jitter in [-1, 1].
  private func jitter(_ i: Int) -> Double {
    let x = sin(Double(i) * 12.9898) * 43758.5453
    return (x - x.rounded(.down)) * 2 - 1
  }

  /// Feeds a steady drag at `speed` pt/s from events at `eventHz` (hardware times jittered by up to
  /// `jitterMs`, delivered `lateMs` after they happen) and samples at `frameHz`. Returns each frame's
  /// movement and what applying events as they arrive would have moved.
  private func drag(speed: Double, eventHz: Double, frameHz: Double, jitterMs: Double = 1.5,
                    lateMs: Double = 2, seconds: Double = 0.5) -> (resampled: [Double], raw: [Double]) {
    var r = ScrollResampler()
    let eventDt = 1 / eventHz, frameDt = 1 / frameHz
    var events: [(t: Double, dy: Double)] = []
    var t = 1.0, last = 1.0, i = 0
    while t < 1 + seconds {
      let hw = t + jitter(i) * jitterMs / 1000
      events.append((hw, speed * (hw - last)))
      last = hw
      t += eventDt
      i += 1
    }
    var resampled: [Double] = [], raw: [Double] = []
    var next = 0
    var frame = 1.0 + 0.0031 // out of phase with the events
    while frame < 1 + seconds {
      var arrived = 0.0
      while next < events.count, events[next].t + lateMs / 1000 <= frame {
        r.add(events[next].dy, at: events[next].t, arrival: events[next].t + lateMs / 1000)
        arrived += events[next].dy
        next += 1
      }
      resampled.append(r.step(frameTime: frame))
      raw.append(arrived)
      frame += frameDt
    }
    return (resampled, raw)
  }

  private func spread(_ xs: ArraySlice<Double>) -> Double { (xs.max() ?? 0) - (xs.min() ?? 0) }

  func testSteadyDragMovesEvenlyEveryFrame() {
    let (resampled, raw) = drag(speed: 1200, eventHz: 120, frameHz: 120)
    let steady = resampled.dropFirst(6).dropLast(2)
    let expected = 1200.0 / 120
    for step in steady { XCTAssertEqual(step, expected, accuracy: 0.6) }
    XCTAssertLessThan(spread(steady), spread(raw.dropFirst(6).dropLast(2)) / 2,
                      "resampled frames are far more even than events applied as they arrive")
  }

  func testInputAndDisplayRatesThatDisagree() {
    for (eventHz, frameHz) in [(90.0, 120.0), (120.0, 60.0), (100.0, 120.0)] {
      let (resampled, raw) = drag(speed: 900, eventHz: eventHz, frameHz: frameHz)
      let steady = resampled.dropFirst(8).dropLast(2)
      let expected = 900 / frameHz
      XCTAssertFalse(steady.contains(0), "no frame stands still (\(eventHz) Hz events, \(frameHz) Hz frames)")
      for step in steady { XCTAssertEqual(step, expected, accuracy: expected * 0.12) }
      XCTAssertLessThan(spread(steady), spread(raw.dropFirst(8).dropLast(2)))
    }
  }

  func testNoDistanceIsLostOnceTheStreamEnds() {
    var r = ScrollResampler()
    var shown = 0.0
    let deltas = [3.25, 7.5, 12, 9.4, 4.1, 0.6]
    for (i, dy) in deltas.enumerated() {
      r.add(dy, at: 1 + Double(i) * 0.008)
      shown += r.step(frameTime: 1 + Double(i) * 0.008 + 0.002)
    }
    r.end()
    var frame = 1.06
    while !r.isSettled, frame < 2 {
      shown += r.step(frameTime: frame)
      frame += 1.0 / 120
    }
    XCTAssertTrue(r.isSettled)
    XCTAssertEqual(shown, deltas.reduce(0, +), accuracy: 1e-9)
  }

  func testPredictionNeverStepsBackward() {
    // A fast drag that stops dead: the prediction runs ahead, then holds instead of stepping back.
    var r = ScrollResampler()
    var steps: [Double] = []
    var t = 1.0
    for _ in 0..<20 { r.add(20, at: t); t += 1.0 / 120 }
    var frame = 1.0
    while frame < t + 0.1 {
      steps.append(r.step(frameTime: frame))
      frame += 1.0 / 120
    }
    XCTAssertTrue(steps.allSatisfy { $0 >= 0 }, "\(steps)")
  }

  func testAPauseDoesNotSpreadTheNextMoveAcrossIt() {
    var r = ScrollResampler()
    for i in 0..<5 { r.add(10, at: 1 + Double(i) / 120) }
    r.end()
    var frame = 1.0
    while frame < 1.3 { _ = r.step(frameTime: frame); frame += 1.0 / 120 }
    // After 0.25 s of nothing, the next event's movement shows within about two frames.
    r.add(10, at: 1.3)
    var moved = 0.0
    for k in 1...3 { moved += r.step(frameTime: 1.3 + Double(k) / 120) }
    XCTAssertGreaterThan(moved, 9)
  }

  func testReversingFollowsTheFinger() {
    var r = ScrollResampler()
    var t = 1.0, frame = 1.0
    var total = 0.0
    for i in 0..<30 {
      r.add(i < 15 ? 8 : -8, at: t)
      t += 1.0 / 120
      total += r.step(frameTime: frame)
      frame += 1.0 / 120
    }
    r.end()
    for _ in 0..<10 { total += r.step(frameTime: frame); frame += 1.0 / 120 }
    XCTAssertEqual(total, 0, accuracy: 1e-9)
  }

  func testOneLargeEventIsNotPredictedPast() {
    // A lone event has nothing to predict from: it eases in over one interval and lands exactly.
    var r = ScrollResampler()
    r.add(120, at: 1)
    var steps: [Double] = []
    var frame = 1.0
    for _ in 0..<12 { steps.append(r.step(frameTime: frame)); frame += 1.0 / 120 }
    r.end()
    for _ in 0..<4 { steps.append(r.step(frameTime: frame)); frame += 1.0 / 120 }
    XCTAssertTrue(steps.allSatisfy { $0 >= 0 }, "\(steps)")
    XCTAssertEqual(steps.reduce(0, +), 120, accuracy: 1e-9)
    XCTAssertTrue(r.isSettled)
  }

  func testAStopDeadAfterAPredictionHoldsInsteadOfBouncing() {
    var r = ScrollResampler()
    var t = 1.0, frame = 1.0
    var steps: [Double] = []
    for _ in 0..<12 { r.add(20, at: t); t += 1.0 / 120 }
    // The finger stops; frames keep coming, then it lifts.
    while frame < t + 0.05 { steps.append(r.step(frameTime: frame)); frame += 1.0 / 120 }
    r.end()
    for _ in 0..<4 { steps.append(r.step(frameTime: frame)); frame += 1.0 / 120 }
    XCTAssertTrue(steps.allSatisfy { $0 >= 0 }, "\(steps)")
    XCTAssertTrue(r.isSettled)
    XCTAssertEqual(steps.reduce(0, +), 240, accuracy: 20, "never more than one event past the finger")
  }
}
