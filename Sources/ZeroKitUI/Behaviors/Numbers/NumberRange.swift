// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/number/steps.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit.

import Foundation

/// Decimal arithmetic without floating point noise.
public enum NumberMath {
  /// How many decimals a number has, counting exponents like 1e-7.
  public static func decimals(of value: Double) -> Int {
    guard value.isFinite, value != value.rounded() else { return 0 }
    let parts = String(value).lowercased().split(separator: "e")
    let mantissa = parts[0].split(separator: ".")
    let count = mantissa.count > 1 && mantissa[1] != "0" ? mantissa[1].count : 0
    return max(0, count - (parts.count > 1 ? Int(parts[1]) ?? 0 : 0))
  }

  /// Rounds to a number of decimals, which also drops noise like 0.1 + 0.2.
  public static func rounded(_ value: Double, to decimals: Int) -> Double {
    guard value.isFinite else { return value }
    return Double(String(format: "%.*f", min(decimals, 100), value)) ?? value
  }

  /// Wraps a value into the loop from `min` up to `max`: `wrap(370, 0, 360)` is 10.
  public static func wrap(_ value: Double, _ min: Double, _ max: Double) -> Double {
    let span = max - min
    guard span > 0 else { return min }
    let rest = (value - min).truncatingRemainder(dividingBy: span)
    return (rest + span).truncatingRemainder(dividingBy: span) + min
  }
}

/// The bounds and steps a numeric control shares. The grid starts at `min` when that's finite, and
/// at 0 otherwise. A `step` of 0 keeps values exactly.
public struct NumberRange: Hashable, Sendable {
  public enum StepSize: Hashable, Sendable { case step, large, small }

  /// What a key or a gesture asks of a number.
  public enum Move: Hashable, Sendable {
    case step(_ direction: Int, StepSize = .step)
    case min, max
  }

  /// Values a scrub lands on when it comes within `threshold`, like a timeline's chapters.
  public struct Snap: Hashable, Sendable {
    public var points: [Double]
    public var threshold: Double
    public init(points: [Double], threshold: Double) {
      self.points = points
      self.threshold = threshold
    }
  }

  /// Where a scrub is, and the point it's pulled to, so a release can commit `point ?? value`.
  public struct Scrub: Hashable, Sendable {
    public var value: Double
    public var point: Double?
  }

  public var min: Double
  public var max: Double
  public var step: Double
  /// What Shift, Page Up and Page Down move by. Ten steps when nil.
  public var largeStep: Double?
  /// What Option moves by, on a grid of its own. The step when nil.
  public var smallStep: Double?
  public var snap: Snap?

  public init(min: Double = -.infinity, max: Double = .infinity, step: Double = 1, largeStep: Double? = nil,
              smallStep: Double? = nil, snap: Snap? = nil) {
    self.min = min
    self.max = max
    self.step = step
    self.largeStep = largeStep
    self.smallStep = smallStep
    self.snap = snap
  }

  public func clamp(_ value: Double) -> Double { Swift.min(Swift.max(value, min), max) }

  /// The highest value on the grid, which is `max` only when a step lands on it.
  public var maxOnGrid: Double {
    guard max.isFinite, step > 0 else { return max }
    return NumberMath.rounded(base + count(max - base).rounded(.down) * step, to: precision)
  }

  /// The nearest value on the grid, within the bounds.
  public func snapped(_ value: Double) -> Double {
    guard step > 0 else { return clamp(value) }
    let onGrid = base + (count(value - base) + 0.5).rounded(.down) * step
    return NumberMath.rounded(Swift.min(Swift.max(onGrid, min), maxOnGrid), to: precision)
  }

  /// The value `steps` steps away, within the bounds. A value off the grid moves onto it first, so
  /// 1.5 steps up to 2.
  public func stepped(_ value: Double, by steps: Int) -> Double {
    guard step > 0 else { return clamp(value + Double(steps)) }
    let position = count(value - base)
    let from = steps > 0 ? position.rounded(.down) : position.rounded(.up)
    let next = base + (from + Double(steps)) * step
    return NumberMath.rounded(Swift.min(Swift.max(next, min), maxOnGrid), to: precision)
  }

  /// Steps of one size, several at once for a fast scrub. Ignores snap points.
  public func stepped(_ value: Double, by steps: Int, size: StepSize) -> Double {
    switch size {
    case .step: return stepped(value, by: steps)
    case .large: return snapped(clamp(value + Double(steps) * (largeStep ?? step * 10)))
    case .small:
      guard let smallStep, smallStep > 0 else { return stepped(value, by: steps) }
      var fine = self
      fine.step = smallStep
      return fine.stepped(value, by: steps)
    }
  }

  /// The value a move lands on. With snap points a step stops at the first one it reaches ahead,
  /// and leaves the one it's on freely.
  public func moved(_ value: Double, _ move: Move, snapping: Bool = true) -> Double {
    switch move {
    case .min: return min
    case .max: return maxOnGrid
    case .step(let direction, let size):
      let next = stepped(value, by: direction, size: size)
      guard snapping, let snap else { return next }
      let sign = Double(direction.signum())
      let stop = snap.points
        .filter { ($0 - value) * sign > 0 && (next + sign * snap.threshold - $0) * sign >= 0 }
        .min { $0 * sign < $1 * sign }
      return stop.map(clamp) ?? next
    }
  }

  /// Where a scrubbed value lands: on the nearest snap point within the threshold, or on the grid.
  /// With `ease`, a value near a point moves toward it by a curve over closeness, from 0 at the
  /// threshold to 1 on the point, in place of jumping there.
  public func scrubbed(_ value: Double, snapping: Bool = true, ease: ((Double) -> Double)? = nil) -> Scrub {
    guard snapping, let snap,
          let nearest = snap.points.filter({ abs($0 - value) <= snap.threshold })
            .min(by: { abs($0 - value) < abs($1 - value) })
    else { return Scrub(value: snapped(value), point: nil) }
    let point = clamp(nearest)
    guard let ease, snap.threshold > 0 else { return Scrub(value: point, point: point) }
    let pull = ease(1 - abs(point - value) / snap.threshold)
    return Scrub(value: clamp(value + (point - value) * pull), point: point)
  }

  private var base: Double { min.isFinite ? min : 0 }
  private var precision: Int { Swift.max(NumberMath.decimals(of: step), NumberMath.decimals(of: base)) }
  /// A count of steps, cut to the 15 digits a double holds exactly: 123456788.99999999 is 123456789.
  private func count(_ distance: Double) -> Double {
    let steps = distance / step
    guard steps.isFinite else { return steps }
    return Double(String(format: "%.14e", steps)) ?? steps
  }
}
