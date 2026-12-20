import Foundation

/// Bernstein form: exactly 0 at t = 0 and exactly 1 at t = 1.
private func calcBezier(_ t: Double, _ a1: Double, _ a2: Double) -> Double {
  t * (3 * (1 - t) * ((1 - t) * a1 + t * a2) + t * t)
}

/// Motion's `cubicBezier` (`motion-utils`, `easing/cubic-bezier.mjs`), ported line for line.
public func motionCubicBezier(_ mX1: Double, _ mY1: Double, _ mX2: Double, _ mY2: Double) -> @Sendable (Double) -> Double {
  if mX1 == mY1 && mX2 == mY2 { return { $0 } }
  return { @Sendable x in
    var lowerBound = 0.0
    var upperBound = 1.0
    var t = x
    var i = 0
    while true {
      if !(t >= lowerBound && t <= upperBound) { t = (lowerBound + upperBound) / 2 }
      let currentX = calcBezier(t, mX1, mX2) - x
      if currentX * currentX < 1e-28 || i == 40 { break }
      if currentX > 0 { upperBound = t } else { lowerBound = t }
      t -= (currentX * 1e-7) / (calcBezier(t + 1e-7, mX1, mX2) - x - currentX)
      i += 1
    }
    return calcBezier(t, mY1, mY2)
  }
}

/// A tween as Motion's keyframes generator plays two values: `duration` ms, eased progress.
public struct MotionTween: Sendable {
  public var from: Double
  public var to: Double
  public var durationMs: Double
  public var ease: @Sendable (Double) -> Double

  public init(from: Double, to: Double, durationMs: Double, ease: @escaping @Sendable (Double) -> Double) {
    self.from = from
    self.to = to
    self.durationMs = durationMs
    self.ease = ease
  }

  public func next(_ t: Double) -> MotionState {
    let progress = durationMs > 0 ? min(1, max(0, t / durationMs)) : 1
    let done = t >= durationMs
    let value = done ? to : from + (to - from) * ease(progress)
    return MotionState(done: done, value: value)
  }
}
