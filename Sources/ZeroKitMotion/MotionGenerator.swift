import Foundation

/// A function of time, as Motion's generators are: `next(t)` gives the value `t` ms after the
/// start and whether it has settled. Springs, inertia, tweens and keyframes all are one.
public protocol MotionGenerator: AnyObject {
  func next(_ t: Double) -> MotionState
  /// Known up front for tweens, keyframes and springs resolved from a duration; nil otherwise.
  var calculatedDuration: Double? { get }
  /// The exact velocity at `t` ms in units per second, where the generator knows it (springs).
  func analyticVelocity(at t: Double) -> Double?
}

extension MotionGenerator {
  public func analyticVelocity(at t: Double) -> Double? { nil }
}

/// Motion's `maxGeneratorDuration`: a generator still moving after 20 s is treated as endless.
public let motionMaxGeneratorDuration = 20_000.0

/// Motion's `calcGeneratorDuration`: steps the generator 50 ms at a time until it settles.
/// Infinite if it hasn't by `maxDuration`.
public func motionGeneratorDuration(
  _ generator: any MotionGenerator, timeStep: Double = 50, maxDuration: Double = motionMaxGeneratorDuration
) -> Double {
  var duration = 0.0
  var state = generator.next(duration)
  while !state.done && duration < maxDuration {
    duration += timeStep
    state = generator.next(duration)
  }
  return duration >= maxDuration ? .infinity : duration
}

/// Motion's `calcGeneratorVelocity`: analytic where known, else over the last 5 ms. Before the
/// start it is `initial`.
public func motionGeneratorVelocity(_ generator: any MotionGenerator, at t: Double, initial: Double = 0) -> Double {
  if t <= 0 { return initial }
  if let v = generator.analyticVelocity(at: t) { return v }
  let prevT = max(t - 5, 0)
  let current = generator.next(t).value
  let previous = generator.next(prevT).value
  return t - prevT != 0 ? (current - previous) * (1000 / (t - prevT)) : 0
}

extension MotionSpring: MotionGenerator {
  public func analyticVelocity(at t: Double) -> Double? { velocity(at: t) }
}

extension MotionInertia: MotionGenerator {
  public var calculatedDuration: Double? { nil }
}

/// A two-value tween as a generator (`MotionTween` is the value type underneath).
public final class MotionTweenGenerator: MotionGenerator {
  public let tween: MotionTween
  public init(_ tween: MotionTween) { self.tween = tween }
  public func next(_ t: Double) -> MotionState { tween.next(t) }
  public var calculatedDuration: Double? { tween.durationMs }
}

/// A generator's progress from 0 to 1 used as an easing, as Motion turns a spring into one for a
/// sequence (`createGeneratorEasing`): the generator runs over 0 … `scale` for as long as it
/// takes to settle, and the easing replays that curve over any duration.
public struct MotionGeneratorEasing: Sendable {
  public let ease: MotionEasingFunction
  /// How long the generator takes to settle, ms: the duration this easing is meant to play over.
  public let durationMs: Double

  /// A spring as an easing. `scale` is the distance the spring is meant to cover, which sets its
  /// rest thresholds (Motion uses the keyframes' real distance, or 100).
  public init(spring options: MotionSpringParameters, scale: Double = 100) {
    var o = options.springOptions(from: 0, to: scale, velocity: 0)
    o.from = 0
    o.to = scale
    let spring = MotionSpring(o)
    let duration = min(motionGeneratorDuration(spring), motionMaxGeneratorDuration)
    // Replays the same deterministic curve; a fresh spring keeps the closure free of shared state.
    let frozen = o
    ease = { progress in
      MotionSpring(frozen).next(duration * progress).value / scale
    }
    durationMs = duration
  }
}
