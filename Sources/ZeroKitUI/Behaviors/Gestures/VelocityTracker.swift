// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/motion/velocity.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, in seconds and points per second.

import CoreGraphics
import Foundation

/// Release velocity along one axis: a least squares fit over the last samples, so one jittery event
/// can't decide a flick. `add` on each move, then read `velocity(at:)` on release. Track x and y with
/// one tracker each.
public struct VelocityTracker: Sendable {
  /// How far back samples count, before the newest. Longer blurs a flick at the end of a slow drag.
  public var horizon = 0.07
  /// How old the newest sample can be before the pointer counts as stopped.
  public var staleAfter = 0.04
  /// The fastest it reads, in points per second either way.
  public var maxSpeed = 8000.0
  /// How many samples it keeps, enough for the horizon at 240 Hz.
  public var capacity = 20
  private var samples: [(time: Double, position: Double)] = []

  public init() {}

  /// A sample no later than the last one is dropped.
  public mutating func add(_ position: CGFloat, at time: Double) {
    if let last = samples.last, time <= last.time { return }
    if samples.count >= capacity { samples.removeFirst(samples.count - capacity + 1) }
    samples.append((time, Double(position)))
  }

  /// Points per second, or 0 when the pointer rested before `now`.
  public func velocity(at now: Double) -> CGFloat {
    guard samples.count > 1, let newest = samples.last, now - newest.time <= staleAfter else { return 0 }
    // Milliseconds from the newest sample keep the sums well scaled, and make the slope at 0 the answer.
    let window = samples.filter { newest.time - $0.time <= horizon + 1e-9 }
      .map { (time: ($0.time - newest.time) * 1000, position: $0.position) }
    return CGFloat(min(maxSpeed, max(-maxSpeed, Self.slope(window) * 1000)))
  }

  public mutating func reset() { samples = [] }

  /// The fitted slope at time 0, where the newest sample is. Fits a parabola to four samples or more;
  /// three would fit it exactly, and a hard stop between them could flip the slope's sign.
  static func slope(_ samples: [(time: Double, position: Double)]) -> Double {
    guard samples.count >= 4 else { return linearSlope(samples) }
    var s = [0.0, 0, 0, 0, 0]
    var x = [0.0, 0, 0]
    for sample in samples {
      let t = sample.time, t2 = t * t
      s[0] += 1; s[1] += t; s[2] += t2; s[3] += t2 * t; s[4] += t2 * t2
      x[0] += sample.position; x[1] += sample.position * t; x[2] += sample.position * t2
    }
    // Cramer's rule for b in x = a + bt + ct².
    let tail = s[1] * s[4] - s[3] * s[2]
    let determinant = s[0] * (s[2] * s[4] - s[3] * s[3]) - s[1] * tail + s[2] * (s[1] * s[3] - s[2] * s[2])
    guard abs(determinant) >= 1e-9 else { return linearSlope(samples) }
    return (s[0] * (x[1] * s[4] - s[3] * x[2]) - x[0] * tail + s[2] * (s[1] * x[2] - x[1] * s[2])) / determinant
  }

  private static func linearSlope(_ samples: [(time: Double, position: Double)]) -> Double {
    guard samples.count > 1 else { return 0 }
    let count = Double(samples.count)
    let meanTime = samples.reduce(0) { $0 + $1.time } / count
    let meanPosition = samples.reduce(0) { $0 + $1.position } / count
    var covariance = 0.0, variance = 0.0
    for sample in samples {
      covariance += (sample.time - meanTime) * (sample.position - meanPosition)
      variance += (sample.time - meanTime) * (sample.time - meanTime)
    }
    return variance > 0 ? covariance / variance : 0
  }
}
