import Foundation

/// Motion's inertia generator (`animation/generators/inertia.mjs`): friction toward a target, with a
/// spring that catches the value at a boundary. Times in ms; `velocity` in units per second.
public final class MotionInertia {
  public let timeConstant: Double
  private let origin: Double
  /// Where friction would bring it to rest, before any boundary catches it.
  public let target: Double
  private var amplitude: Double
  private let min: Double?
  private let max: Double?
  private let restDelta: Double
  private let restSpeed: Double?
  private let bounceDamping: Double
  private let bounceStiffness: Double
  public private(set) var state: MotionState
  private var timeReachedBoundary: Double?
  private var spring: MotionSpring?

  public init(
    from origin: Double, velocity: Double = 0, power: Double = 0.8, timeConstant: Double = 325,
    bounceDamping: Double = 10, bounceStiffness: Double = 500, modifyTarget: ((Double) -> Double)? = nil,
    min: Double? = nil, max: Double? = nil, restDelta: Double = 0.5, restSpeed: Double? = nil
  ) {
    self.origin = origin
    self.timeConstant = timeConstant
    self.min = min
    self.max = max
    self.restDelta = restDelta
    self.restSpeed = restSpeed
    self.bounceDamping = bounceDamping
    self.bounceStiffness = bounceStiffness
    state = MotionState(done: false, value: origin)
    var amp = power * velocity
    let ideal = origin + amp
    let tgt = modifyTarget?(ideal) ?? ideal
    if tgt != ideal { amp = tgt - origin }
    amplitude = amp
    target = tgt
    checkCatchBoundary(0)
  }

  private func isOutOfBounds(_ v: Double) -> Bool {
    if let min, v < min { return true }
    if let max, v > max { return true }
    return false
  }

  private func nearestBoundary(_ v: Double) -> Double {
    guard let min else { return max ?? v }
    guard let max else { return min }
    return abs(min - v) < abs(max - v) ? min : max
  }

  private func calcDelta(_ t: Double) -> Double { -amplitude * exp(-t / timeConstant) }

  private func applyFriction(_ t: Double) {
    let delta = calcDelta(t)
    state.done = abs(delta) <= restDelta
    state.value = state.done ? target : (t != 0 ? target + delta : origin)
  }

  private func checkCatchBoundary(_ t: Double) {
    guard isOutOfBounds(state.value) else { return }
    timeReachedBoundary = t
    spring = MotionSpring(MotionSpringOptions(
      from: state.value, to: nearestBoundary(state.value), stiffness: bounceStiffness, damping: bounceDamping,
      velocity: (-calcDelta(t) / timeConstant) * 1000, restSpeed: restSpeed, restDelta: restDelta
    ))
  }

  @discardableResult
  public func next(_ t: Double) -> MotionState {
    var hasUpdatedFrame = false
    if spring == nil && timeReachedBoundary == nil {
      hasUpdatedFrame = true
      applyFriction(t)
      checkCatchBoundary(t)
    }
    if let reached = timeReachedBoundary, t >= reached, let spring {
      return spring.next(t - reached)
    }
    if !hasUpdatedFrame { applyFriction(t) }
    return state
  }
}
