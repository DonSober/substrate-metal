import Foundation

/// A line-for-line port of Motion 15.0.3's spring generator (`motion-dom`,
/// `animation/generators/spring.mjs`). Times are milliseconds, as in Motion; values are in the
/// animated unit, and `velocity` options and results are in units per second.
public struct MotionSpringOptions: Sendable {
  public var from: Double
  public var to: Double
  public var stiffness: Double?
  public var damping: Double?
  public var mass: Double?
  /// Milliseconds, as Motion's `duration` for springs.
  public var duration: Double?
  public var bounce: Double?
  /// Seconds.
  public var visualDuration: Double?
  /// Units per second.
  public var velocity: Double = 0
  public var restSpeed: Double?
  public var restDelta: Double?

  public init(
    from: Double = 0, to: Double = 1, stiffness: Double? = nil, damping: Double? = nil, mass: Double? = nil,
    duration: Double? = nil, bounce: Double? = nil, visualDuration: Double? = nil, velocity: Double = 0,
    restSpeed: Double? = nil, restDelta: Double? = nil
  ) {
    self.from = from
    self.to = to
    self.stiffness = stiffness
    self.damping = damping
    self.mass = mass
    self.duration = duration
    self.bounce = bounce
    self.visualDuration = visualDuration
    self.velocity = velocity
    self.restSpeed = restSpeed
    self.restDelta = restDelta
  }
}

public struct MotionState: Sendable, Equatable {
  public var done: Bool
  public var value: Double
}

private enum SpringConst {
  static let defaultStiffness = 100.0
  static let defaultDamping = 10.0
  static let defaultMass = 1.0
  static let defaultDuration = 800.0
  static let defaultBounce = 0.3
  static let restSpeedGranular = 0.01
  static let restSpeedDefault = 2.0
  static let restDeltaGranular = 0.005
  static let restDeltaDefault = 0.5
  static let minDuration = 0.01
  static let maxDuration = 10.0
  static let minDamping = 0.05
  static let safeMin = 0.001
  static let rootIterations = 12
}

private func clamp(_ lo: Double, _ hi: Double, _ v: Double) -> Double { min(hi, max(lo, v)) }

private func bounceToDampingRatio(_ bounce: Double) -> Double {
  bounce < 0 ? 1 / max(1 + bounce, SpringConst.minDamping) : max(1 - bounce, SpringConst.minDamping)
}

private func approximateRoot(_ envelope: (Double) -> Double, _ derivative: (Double) -> Double, _ initialGuess: Double) -> Double {
  var result = initialGuess
  for _ in 1..<SpringConst.rootIterations {
    result = result - envelope(result) / derivative(result)
  }
  return result
}

private func overdampedFreqScale(_ dampingRatio: Double, _ criticalFreqTime: Double) -> Double {
  if !(dampingRatio > 1) { return 1 }
  let root = (dampingRatio * dampingRatio - 1).squareRoot()
  let slow = dampingRatio - root
  let fast = dampingRatio + root
  let target = 2 * root * exp(-criticalFreqTime) * (1 + criticalFreqTime)
  return approximateRoot(
    { freqTime in fast * exp(-slow * freqTime) - slow * exp(-fast * freqTime) - target },
    { freqTime in exp(-fast * freqTime) - exp(-slow * freqTime) },
    criticalFreqTime
  ) / criticalFreqTime
}

private func calcAngularFreq(_ undampedFreq: Double, _ dampingRatio: Double) -> Double {
  undampedFreq * (1 - dampingRatio * dampingRatio).squareRoot()
}

private struct FoundSpring { var stiffness: Double; var damping: Double; var duration: Double }

private func findSpring(duration durationMs: Double, bounce: Double) -> FoundSpring {
  let dampingRatio = bounceToDampingRatio(bounce)
  let duration = clamp(SpringConst.minDuration, SpringConst.maxDuration, durationMs / 1000)
  var envelope: (Double) -> Double
  var derivative: (Double) -> Double
  if dampingRatio < 1 {
    let env: (Double) -> Double = { undampedFreq in
      let exponentialDecay = undampedFreq * dampingRatio
      let delta = exponentialDecay * duration
      let b = calcAngularFreq(undampedFreq, dampingRatio)
      let c = exp(-delta)
      return SpringConst.safeMin - (exponentialDecay / b) * c
    }
    envelope = env
    derivative = { undampedFreq in
      let exponentialDecay = undampedFreq * dampingRatio
      let delta = exponentialDecay * duration
      let e = dampingRatio * dampingRatio * undampedFreq * undampedFreq * duration
      let f = exp(-delta)
      let g = calcAngularFreq(undampedFreq * undampedFreq, dampingRatio)
      let factor: Double = -env(undampedFreq) + SpringConst.safeMin > 0 ? -1 : 1
      return (factor * -e * f) / g
    }
  } else {
    envelope = { undampedFreq in
      let a = exp(-undampedFreq * duration)
      let b = undampedFreq * duration + 1
      return -SpringConst.safeMin + a * b
    }
    derivative = { undampedFreq in
      let a = exp(-undampedFreq * duration)
      let b = -undampedFreq * (duration * duration)
      return a * b
    }
  }
  let initialGuess = 5 / duration
  let criticalFreq = approximateRoot(envelope, derivative, initialGuess)
  let undampedFreq = criticalFreq * overdampedFreqScale(dampingRatio, criticalFreq * duration)
  let stiffness = undampedFreq * undampedFreq
  return FoundSpring(stiffness: stiffness, damping: dampingRatio * 2 * stiffness.squareRoot(), duration: duration * 1000)
}

private func isValidPhysics(_ value: Double, canBeZero: Bool = false) -> Bool {
  (canBeZero ? value >= 0 : value > 0) && value < .infinity
}

private func resolvePhysics(_ value: Double?, canBeZero: Bool = false) -> Double? {
  if let value, isValidPhysics(value, canBeZero: canBeZero) { return value }
  return nil
}

private struct ResolvedSpring {
  var stiffness: Double
  var damping: Double
  var mass: Double
  var duration: Double?
  var isResolvedFromDuration: Bool
  var isTimeDefined: Bool
}

private func getSpringOptions(_ o: MotionSpringOptions) -> ResolvedSpring {
  let validStiffness = resolvePhysics(o.stiffness)
  let validDamping = resolvePhysics(o.damping, canBeZero: true)
  let validMass = resolvePhysics(o.mass)
  var r = ResolvedSpring(
    stiffness: validStiffness ?? SpringConst.defaultStiffness,
    damping: validDamping ?? SpringConst.defaultDamping,
    mass: validMass ?? SpringConst.defaultMass,
    duration: o.duration,
    isResolvedFromDuration: false,
    isTimeDefined: (validStiffness ?? validDamping ?? validMass) == nil && (o.duration != nil || o.bounce != nil)
  )
  if r.isTimeDefined {
    if let vd = o.visualDuration, vd != 0 {
      let dampingRatio = bounceToDampingRatio(o.bounce ?? 0)
      let root = ((2 * Double.pi) / (vd * 1.2)) * overdampedFreqScale(dampingRatio, (2 * Double.pi) / 1.2)
      r.stiffness = root * root
      r.damping = 2 * dampingRatio * r.stiffness.squareRoot()
    } else {
      let found = findSpring(duration: o.duration ?? SpringConst.defaultDuration, bounce: o.bounce ?? SpringConst.defaultBounce)
      r.stiffness = found.stiffness
      r.damping = found.damping
      r.duration = found.duration
      r.isResolvedFromDuration = true
    }
    if !isValidPhysics(r.stiffness) || !isValidPhysics(r.damping, canBeZero: true) {
      r.stiffness = SpringConst.defaultStiffness
      r.damping = SpringConst.defaultDamping
    }
  }
  return r
}

/// Motion's spring generator: `next(t)` gives the value at `t` ms, `velocity(t)` units/s.
public final class MotionSpring {
  private var target: Double
  private var delta: Double
  private var vel: Double
  private var restSpeed = 0.0
  private var restDelta = 0.0
  private let options: MotionSpringOptions
  private let isResolvedFromDuration: Bool
  private let isTimeDefined: Bool
  private let duration: Double?
  private let dampingRatio: Double
  private let undampedAngularFreq: Double
  private let decay: Double
  // Underdamped
  private var angularFreq = 0.0
  private var cA = 0.0, cSin = 0.0, cCos = 0.0
  // Critically damped
  private var cC = 0.0
  // Overdamped
  private var slow = 0.0, fast = 0.0, cS = 0.0, cF = 0.0, limit = Double.infinity, dampedAngularFreq = 0.0
  public private(set) var state: MotionState
  /// Set for springs resolved from a duration; nil otherwise (Motion's `calculatedDuration`).
  public let calculatedDuration: Double?

  public init(_ options: MotionSpringOptions) {
    self.options = options
    let r = getSpringOptions(options)
    isResolvedFromDuration = r.isResolvedFromDuration
    isTimeDefined = r.isTimeDefined
    duration = r.duration
    calculatedDuration = r.isResolvedFromDuration ? r.duration : nil
    dampingRatio = r.damping / (2 * (r.stiffness * r.mass).squareRoot())
    undampedAngularFreq = (r.stiffness / r.mass).squareRoot() / 1000
    decay = dampingRatio * undampedAngularFreq
    target = options.to
    delta = options.to - options.from
    vel = 0
    state = MotionState(done: false, value: options.from)
    vel = inheritVelocity(options.velocity)
    setRestThresholds()
    if dampingRatio < 1 {
      angularFreq = calcAngularFreq(undampedAngularFreq, dampingRatio)
    } else if dampingRatio > 1 {
      dampedAngularFreq = undampedAngularFreq * (dampingRatio * dampingRatio - 1).squareRoot()
      slow = decay - dampedAngularFreq
      fast = decay + dampedAngularFreq
      limit = (dampedAngularFreq < 1 || isTimeDefined) ? .infinity : 300 / dampedAngularFreq
    }
    update()
  }

  private func inheritVelocity(_ v: Double) -> Double {
    isResolvedFromDuration ? 0 : -(v / 1000)
  }

  private func setRestThresholds() {
    let isGranular = abs(delta) < 5
    restSpeed = (options.restSpeed.flatMap { $0 != 0 ? $0 : nil }) ?? (isGranular ? SpringConst.restSpeedGranular : SpringConst.restSpeedDefault)
    restDelta = (options.restDelta.flatMap { $0 != 0 ? $0 : nil }) ?? (isGranular ? SpringConst.restDeltaGranular : SpringConst.restDeltaDefault)
  }

  private func update() {
    if dampingRatio < 1 {
      cA = (vel + decay * delta) / angularFreq
      cSin = decay * cA + delta * angularFreq
      cCos = decay * delta - cA * angularFreq
    } else if dampingRatio == 1 {
      cC = vel + undampedAngularFreq * delta
    } else {
      let p = (vel + decay * delta) / dampedAngularFreq
      cS = (delta + p) / 2
      cF = (delta - p) / 2
    }
  }

  private func decayAt(_ rate: Double, _ t: Double) -> Double {
    exp(t > limit ? (decay - rate) * limit - decay * t : -rate * t)
  }

  private func resolveSpring(_ t: Double) -> Double {
    if dampingRatio < 1 {
      let env = exp(-decay * t)
      return target - env * (cA * sin(angularFreq * t) + delta * cos(angularFreq * t))
    } else if dampingRatio == 1 {
      return target - exp(-undampedAngularFreq * t) * (delta + cC * t)
    }
    return target - cS * decayAt(slow, t) - cF * decayAt(fast, t)
  }

  private func resolveVelocity(_ t: Double) -> Double {
    if dampingRatio < 1 {
      let env = exp(-decay * t)
      return env * (cSin * sin(angularFreq * t) + cCos * cos(angularFreq * t))
    } else if dampingRatio == 1 {
      return exp(-undampedAngularFreq * t) * (undampedAngularFreq * cC * t - vel)
    }
    return slow * cS * decayAt(slow, t) + fast * cF * decayAt(fast, t)
  }

  /// Velocity at `t` ms, in units per second.
  public func velocity(at t: Double) -> Double { resolveVelocity(t) * 1000 }

  @discardableResult
  public func next(_ t: Double) -> MotionState {
    let current = resolveSpring(t)
    if !isResolvedFromDuration {
      let currentVelocity = resolveVelocity(t) * 1000
      state.done = abs(currentVelocity) <= restSpeed && abs(target - current) <= restDelta
    } else {
      state.done = t >= (duration ?? 0)
    }
    state.value = state.done ? target : current
    return state
  }

  /// Aims the spring at a new target from `from`, with `velocity` in units per second.
  public func retarget(from: Double, to: Double, velocity newVelocity: Double) {
    target = to
    delta = to - from
    vel = inheritVelocity(newVelocity)
    if !(options.restSpeed != nil && options.restDelta != nil) { setRestThresholds() }
    state.done = false
    update()
  }
}
