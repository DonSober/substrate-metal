// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/motion/{projection,rubber-band,sector}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, in seconds and points per second.

import CoreGraphics
import Foundation

/// The physics gestures share. A namespace, so its short names can't clash with an app's own.
public enum GestureMath {
  /// How far something thrown at `velocity` points per second travels before it stops, keeping `rate`
  /// of its speed each millisecond: 0.998 for a scroll view, 0.99 for a fast one.
  public static func projectDistance(_ velocity: CGFloat, rate: CGFloat = 0.998) -> CGFloat {
    velocity / 1000 * rate / (1 - rate)
  }

  /// How far something dragged `overshoot` points past an edge shows, resisting more the further it
  /// goes and never reaching `dimension`, like a scroll view.
  public static func rubberBand(_ overshoot: CGFloat, dimension: CGFloat, coefficient: CGFloat = 0.55) -> CGFloat {
    guard overshoot > 0, dimension > 0 else { return 0 }
    return (1 - 1 / (overshoot * coefficient / dimension + 1)) * dimension
  }

  /// The travel that shows as `shown`, for a drag that starts inside the band without a jump.
  public static func rubberBandInverse(_ shown: CGFloat, dimension: CGFloat, coefficient: CGFloat = 0.55) -> CGFloat {
    guard shown > 0, dimension > 0 else { return 0 }
    let ratio = min(shown / dimension, 0.999999)
    return (1 / (1 - ratio) - 1) * dimension / coefficient
  }

  /// The band's slope. A release inside it hands a spring the pointer's velocity times this.
  public static func rubberBandSlope(_ overshoot: CGFloat, dimension: CGFloat, coefficient: CGFloat = 0.55) -> CGFloat {
    guard overshoot > 0, dimension > 0 else { return 1 }
    let base = overshoot * coefficient / dimension + 1
    return coefficient / (base * base)
  }

  /// The wedge a stroke points into, from 0 to `count - 1`, clockwise from the top (or from `start`
  /// turns), or nil within `deadZone` points of the center. With four, 0 is up, 1 right, 2 down, 3 left.
  public static func sectorOf(_ stroke: CGVector, count: Int, deadZone: CGFloat = 18, start: CGFloat = 0) -> Int? {
    guard count > 0, hypot(stroke.dx, stroke.dy) >= deadZone else { return nil }
    let turn = (atan2(stroke.dx, -stroke.dy) / (2 * .pi) - start + 2).truncatingRemainder(dividingBy: 1)
    return Int((turn * CGFloat(count)).rounded()) % count
  }

  /// The index of the resting extent a release settles on. `candidates` are ascending, with 0 among
  /// them when the thing can be dismissed.
  /// - Parameters:
  ///   - velocity: Points per second, positive toward a larger extent.
  ///   - rate: As in `projectDistance`.
  ///   - minFlingVelocity: Below this speed the nearest candidate wins.
  ///   - skips: Whether a fling can pass over a candidate.
  public static func snapTarget(
    extent: CGFloat, velocity: CGFloat, candidates: [CGFloat], rate: CGFloat = 0.99,
    minFlingVelocity: CGFloat = 500, skips: Bool = true
  ) -> Int? {
    guard abs(velocity) >= minFlingVelocity else { return nearestIndex(candidates, to: extent) }
    guard var target = nearestIndex(candidates, to: extent + projectDistance(velocity, rate: rate)) else { return nil }
    let forward = velocity > 0
    let next = forward
      ? candidates.firstIndex { $0 > extent + 0.5 }
      : candidates.lastIndex { $0 < extent - 0.5 }
    guard let next else { return target }
    // A fling always gets at least to the next one its way.
    let isBehind = forward ? candidates[target] <= extent + 0.5 : candidates[target] >= extent - 0.5
    if isBehind { target = next }
    if !skips { target = forward ? min(target, next) : max(target, next) }
    return target
  }

  /// The first of the values nearest `value`.
  public static func nearestIndex(_ values: [CGFloat], to value: CGFloat) -> Int? {
    values.indices.min { abs(values[$0] - value) < abs(values[$1] - value) }
  }
}
