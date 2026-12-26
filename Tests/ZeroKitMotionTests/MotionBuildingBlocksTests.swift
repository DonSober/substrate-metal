import XCTest
@testable import ZeroKitMotion

/// The building blocks on top of the solvers, replayed against samples recorded from Motion 15.0.3
/// (`tools/motion-samples.mjs`): easings, interpolate, colour mixing, keyframes, default
/// transitions, and delay and repeat. Each must agree to within 1e-9 of its scale.
final class MotionBuildingBlocksTests: XCTestCase {
  typealias JSON = [String: Any]

  func fixture(_ section: String) throws -> JSON {
    let url = try XCTUnwrap(Bundle.module.url(forResource: "motion-samples", withExtension: "json", subdirectory: "Fixtures"))
    let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? JSON)
    return try XCTUnwrap(root[section] as? JSON, "missing \(section): rerun tools/motion-samples.mjs")
  }

  func close(_ a: Double, _ b: Double, _ what: @autoclosure () -> String, scale: Double = 1, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a, b, accuracy: 1e-9 * max(1, abs(scale), abs(b)), what(), file: file, line: line)
  }

  func ease(named name: String) -> MotionEase {
    MotionEase.named.first { $0.name == name }!
  }

  func testEasings() throws {
    let special: [String: MotionEase] = [
      "steps4end": .steps(4, .end), "steps4start": .steps(4, .start),
      "mirrorBezier": .mirrored(.cubicBezier(0.5, 0, 0.75, 0)), "reverseBezier": .reversed(.cubicBezier(0.5, 0, 0.75, 0)),
    ]
    for (name, ys) in try fixture("easeCurves") {
      let f = (special[name] ?? ease(named: name)).function
      for (i, y) in (ys as! [Double]).enumerated() { close(f(Double(i) / 100), y, "\(name) at \(i)%") }
    }
  }

  func testInterpolate() throws {
    for (name, raw) in try fixture("interpolates") {
      let c = raw as! JSON
      let eases = (c["ease"] as? [String])?.map { Optional(ease(named: $0).function) } ?? []
      let f = MotionInterpolator(c["input"] as! [Double], c["output"] as! [Double], clamp: c["clamp"] as? Bool ?? true, eases: eases)
      for s in c["samples"] as! [JSON] {
        close(f(s["x"] as! Double), s["y"] as! Double, "\(name) at \(s["x"]!)", scale: 20)
      }
    }
  }

  func testColourMix() throws {
    let url = try XCTUnwrap(Bundle.module.url(forResource: "motion-samples", withExtension: "json", subdirectory: "Fixtures"))
    let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? JSON)
    for m in root["colorMixes"] as! [JSON] {
      let a = m["a"] as! Double, b = m["b"] as! Double, v = m["v"] as! Double
      close(MotionRGBA.mixLinearChannel(a / 255, b / 255, v) * 255, m["y"] as! Double, "channel \(a)→\(b) at \(v)", scale: 255)
    }
  }

  func testKeyframes() throws {
    for (name, raw) in try fixture("keyframeSamples") {
      let c = raw as! JSON
      let values = c["keyframes"] as! [Double]
      let duration = c["duration"] as! Double
      let g: MotionKeyframes
      if let names = c["ease"] as? [String] {
        g = MotionKeyframes(values, times: c["times"] as? [Double], eases: names.map { ease(named: $0).function }, durationMs: duration)
      } else if let name = c["ease"] as? String {
        g = MotionKeyframes(values, times: c["times"] as? [Double], ease: ease(named: name).function, durationMs: duration)
      } else {
        g = MotionKeyframes(values, times: c["times"] as? [Double], durationMs: duration)
      }
      for s in c["samples"] as! [JSON] {
        let t = s["t"] as! Double
        let state = g.next(t)
        close(state.value, s["value"] as! Double, "\(name) at \(t)", scale: 100)
        XCTAssertEqual(state.done, s["done"] as! Bool, "\(name) done at \(t)")
      }
    }
  }

  func testDefaultTransitions() throws {
    let d = try fixture("defaults")
    func spring(_ spec: MotionSpec) -> MotionSpringParameters {
      guard case .spring(let p) = spec.kind else { XCTFail("not a spring"); return .init() }
      return p
    }
    for (key, spec) in [("x", MotionDefaults.spec(for: .transform, target: 1)), ("scaleTo0", MotionDefaults.spec(for: .scale, target: 0)),
                        ("scaleTo1", MotionDefaults.spec(for: .scale, target: 1))] {
      let e = d[key] as! JSON
      let p = spring(spec)
      XCTAssertEqual(p.stiffness, e["stiffness"] as? Double, key)
      close(p.damping!, e["damping"] as! Double, "\(key) damping")
      XCTAssertEqual(p.restSpeed, e["restSpeed"] as? Double, key)
    }
    let opacity = d["opacity"] as! JSON
    XCTAssertEqual(MotionDefaults.spec(for: .other, target: 1), .tween(300, .cubicBezier(0.25, 0.1, 0.35, 1)))
    XCTAssertEqual(opacity["ease"] as? [Double], [0.25, 0.1, 0.35, 1])
    XCTAssertEqual(MotionDefaults.spec(for: .transform, keyframeCount: 3, target: 0), .tween(800, .easeInOut))
    XCTAssertEqual((d["threeKeyframes"] as! JSON)["duration"] as? Double, 0.8)
  }

  /// Builds the track `MotionValue` would for these Motion options.
  func track(_ o: JSON) -> MotionTrack {
    let values = o["keyframes"] as! [Double]
    let repeatType = (o["repeatType"] as? String).flatMap(MotionRepeatType.init(rawValue:)) ?? .loop
    let playback = MotionPlayback(
      delayMs: o["delay"] as? Double ?? 0, repeatCount: o["repeat"] as? Int ?? 0, repeatType: repeatType,
      repeatDelayMs: o["repeatDelay"] as? Double ?? 0
    )
    let duration = o["duration"] as? Double ?? 300
    let easing = (o["ease"] as? String).map { ease(named: $0).function } ?? MotionEasings.easeInOut
    return MotionTrack(playback: playback, first: values[0], last: values[values.count - 1]) { mirrored in
      let k = mirrored ? Array(values.reversed()) : values
      if o["type"] as? String == "spring" {
        let p = MotionSpringParameters(
          stiffness: o["stiffness"] as? Double, damping: o["damping"] as? Double, bounce: o["bounce"] as? Double,
          visualDuration: o["visualDuration"] as? Double
        )
        return MotionSpring(p.springOptions(from: k[0], to: k[1], velocity: 0))
      }
      return MotionKeyframes(k, times: o["times"] as? [Double], ease: easing, durationMs: duration)
    }
  }

  func testDelayAndRepeat() throws {
    for (name, raw) in try fixture("tracks") {
      let c = raw as! JSON
      let t = track(c["options"] as! JSON)
      let samples = c["samples"] as! [JSON]
      for s in samples {
        let time = s["t"] as! Double
        close(t.sample(time).value, s["value"] as! Double, "\(name) at \(time)", scale: 100)
      }
      // Motion's `sample()` reports the current play's generator as done, which a reverse repeat
      // ends at its start; the animation itself has finished, as `MotionTrack` says.
      XCTAssertTrue(t.durationMs.isFinite, name)
      XCTAssertTrue(t.sample(t.durationMs).done, "\(name) done at its end")
      XCTAssertFalse(t.sample(t.durationMs - 1).done, "\(name) still playing just before")
    }
  }

  /// The pieces fit together on a value: delay holds the start, a mirrored repeat ends at the end,
  /// keyframes start from the current value, and a colour mixes in squared space.
  func testValuesPlayTracks() {
    var v = MotionValue(10)
    v.animate(to: 20, spec: .tween(100, .linear).delayed(by: 50).repeating(1, .mirror), holdsFirstFrame: false)
    v.advance(dtMs: 40)
    XCTAssertEqual(v.value, 10)
    while v.advance(dtMs: 1000.0 / 120) {}
    XCTAssertEqual(v.value, 10, "a mirrored single repeat ends where it began")

    var k = MotionValue(5)
    k.animate(keyframes: [nil, 50, 0], eases: [MotionEasings.linear], durationMs: 200, holdsFirstFrame: false)
    k.advance(dtMs: 50)
    XCTAssertEqual(k.value, 27.5, accuracy: 1e-9)
    while k.advance(dtMs: 1000.0 / 120) {}
    XCTAssertEqual(k.value, 0)

    var color = MotionMixed(MotionRGBA(hex: 0x000000))
    color.animate(to: MotionRGBA(hex: 0xFFFFFF), with: .tween(durationMs: 100, ease: MotionEasings.linear), holdsFirstFrame: false)
    color.advance(dtMs: 50)
    XCTAssertEqual(color.value.red, 0.5.squareRoot(), accuracy: 1e-9, "mixes in squared space")
  }
}
