import Foundation

/// How a value gets from where it is to a target. The runtime form, which can hold any easing
/// function; `MotionSpec` is the same thing as data, for presets.
public enum MotionTransition: Sendable {
  case spring(stiffness: Double, damping: Double, mass: Double)
  case springDuration(visual: Double, bounce: Double) // seconds
  /// Any of Motion's spring options, rest thresholds included.
  case springWith(MotionSpringParameters)
  case tween(durationMs: Double, ease: MotionEasingFunction)
  /// Friction from the value's current velocity, caught by a spring at `min` / `max`. The target
  /// it's given is ignored: inertia finds its own, as Motion's does.
  case inertia(MotionInertiaParameters)
  /// No motion: the value jumps to its target.
  case instant

  /// The spring's parameters, for the spring cases.
  var springParameters: MotionSpringParameters? {
    switch self {
    case .spring(let k, let c, let m): MotionSpringParameters(stiffness: k, damping: c, mass: m)
    case .springDuration(let visual, let bounce): MotionSpringParameters(bounce: bounce, visualDuration: visual)
    case .springWith(let p): p
    case .tween, .inertia, .instant: nil
    }
  }
}

/// Motion's spring options as data. Give stiffness / damping / mass for a physical spring, or a
/// duration (or visual duration) with a bounce for one resolved from time. Unset values take
/// Motion's defaults.
public struct MotionSpringParameters: Hashable, Sendable, Codable {
  public var stiffness: Double?
  public var damping: Double?
  public var mass: Double?
  /// Milliseconds.
  public var durationMs: Double?
  /// -1 … 1: 0 is critically damped, above overshoots, below is overdamped.
  public var bounce: Double?
  /// Seconds: how long it looks like it takes (the bounces after don't count).
  public var visualDuration: Double?
  /// Settled once slower than this (units per second) …
  public var restSpeed: Double?
  /// … and closer to the target than this.
  public var restDelta: Double?

  public init(
    stiffness: Double? = nil, damping: Double? = nil, mass: Double? = nil, durationMs: Double? = nil,
    bounce: Double? = nil, visualDuration: Double? = nil, restSpeed: Double? = nil, restDelta: Double? = nil
  ) {
    self.stiffness = stiffness
    self.damping = damping
    self.mass = mass
    self.durationMs = durationMs
    self.bounce = bounce
    self.visualDuration = visualDuration
    self.restSpeed = restSpeed
    self.restDelta = restDelta
  }

  public func springOptions(from: Double, to: Double, velocity: Double) -> MotionSpringOptions {
    MotionSpringOptions(
      from: from, to: to, stiffness: stiffness, damping: damping, mass: mass, duration: durationMs, bounce: bounce,
      visualDuration: visualDuration, velocity: velocity, restSpeed: restSpeed, restDelta: restDelta
    )
  }
}

/// Motion's inertia options as data (`animation/generators/inertia.mjs` defaults).
public struct MotionInertiaParameters: Hashable, Sendable, Codable {
  /// How far the value glides: the target is `power × velocity` away.
  public var power: Double = 0.8
  /// Ms: how quickly friction slows it.
  public var timeConstant: Double = 325
  public var bounceStiffness: Double = 500
  public var bounceDamping: Double = 10
  public var min: Double?
  public var max: Double?
  public var restDelta: Double = 0.5
  public var restSpeed: Double?

  public init(
    power: Double = 0.8, timeConstant: Double = 325, bounceStiffness: Double = 500, bounceDamping: Double = 10,
    min: Double? = nil, max: Double? = nil, restDelta: Double = 0.5, restSpeed: Double? = nil
  ) {
    self.power = power
    self.timeConstant = timeConstant
    self.bounceStiffness = bounceStiffness
    self.bounceDamping = bounceDamping
    self.min = min
    self.max = max
    self.restDelta = restDelta
    self.restSpeed = restSpeed
  }

  public func generator(from origin: Double, velocity: Double) -> MotionInertia {
    MotionInertia(
      from: origin, velocity: velocity, power: power, timeConstant: timeConstant, bounceDamping: bounceDamping,
      bounceStiffness: bounceStiffness, min: min, max: max, restDelta: restDelta, restSpeed: restSpeed
    )
  }
}

public enum MotionRepeatType: String, Hashable, Sendable, Codable {
  /// Starts over from the beginning.
  case loop
  /// Plays back to the start, easing reversed (Motion's `reverse`).
  case reverse
  /// Plays back to the start on the same easing, as if the keyframes were swapped (Motion's `mirror`).
  case mirror
}

/// When an animation starts and how often it plays: Motion's `delay`, `repeat`, `repeatType` and
/// `repeatDelay`, in milliseconds.
public struct MotionPlayback: Hashable, Sendable, Codable {
  public var delayMs: Double
  /// How many times it plays again after the first; `MotionPlayback.forever` never stops.
  public var repeatCount: Int
  public var repeatType: MotionRepeatType
  /// A pause between plays.
  public var repeatDelayMs: Double

  public static let forever = Int.max
  public static let once = MotionPlayback()

  public init(delayMs: Double = 0, repeatCount: Int = 0, repeatType: MotionRepeatType = .loop, repeatDelayMs: Double = 0) {
    self.delayMs = delayMs
    self.repeatCount = repeatCount
    self.repeatType = repeatType
    self.repeatDelayMs = repeatDelayMs
  }
}

/// A whole transition as data: what kind of motion and when it plays. What presets save.
public struct MotionSpec: Hashable, Sendable, Codable {
  public enum Kind: Hashable, Sendable, Codable {
    case spring(MotionSpringParameters)
    case tween(durationMs: Double, ease: MotionEase)
    case inertia(MotionInertiaParameters)
    case instant
  }

  public var kind: Kind
  public var playback: MotionPlayback

  public init(_ kind: Kind, playback: MotionPlayback = .once) {
    self.kind = kind
    self.playback = playback
  }

  public static func spring(stiffness: Double, damping: Double, mass: Double = 1) -> MotionSpec {
    MotionSpec(.spring(MotionSpringParameters(stiffness: stiffness, damping: damping, mass: mass)))
  }

  /// A spring that looks like it takes `visualDuration` seconds, with `bounce` (0 = none).
  public static func spring(visualDuration: Double, bounce: Double = 0) -> MotionSpec {
    MotionSpec(.spring(MotionSpringParameters(bounce: bounce, visualDuration: visualDuration)))
  }

  public static func tween(_ durationMs: Double, _ ease: MotionEase = .easeInOut) -> MotionSpec {
    MotionSpec(.tween(durationMs: durationMs, ease: ease))
  }

  public static let instant = MotionSpec(.instant)

  /// How long it takes to look finished, for something that only knows how to fade over a time.
  public var seconds: Double {
    switch kind {
    case .tween(let ms, _): ms / 1000
    case .spring(let p):
      p.visualDuration ?? p.durationMs.map { $0 / 1000 } ?? 2 * .pi / ((p.stiffness ?? 100) / (p.mass ?? 1)).squareRoot() / 1.2
    case .inertia(let p): p.timeConstant / 1000
    case .instant: 0
    }
  }

  public func delayed(by ms: Double) -> MotionSpec {
    var copy = self
    copy.playback.delayMs = ms
    return copy
  }

  public func repeating(_ count: Int = MotionPlayback.forever, _ type: MotionRepeatType = .loop, delayMs: Double = 0) -> MotionSpec {
    var copy = self
    copy.playback.repeatCount = count
    copy.playback.repeatType = type
    copy.playback.repeatDelayMs = delayMs
    return copy
  }

  public var transition: MotionTransition {
    switch kind {
    case .spring(let p): .springWith(p)
    case .tween(let duration, let ease): .tween(durationMs: duration, ease: ease.function)
    case .inertia(let p): .inertia(p)
    case .instant: .instant
    }
  }
}

/// What kind of property a value is, which picks Motion's default transition for it.
public enum MotionValueKind: String, Hashable, Sendable, Codable {
  /// Position, rotation, skew, perspective: Motion's transform values other than scale.
  case transform
  case scale
  /// Everything else: opacity, colour, size, radius, blur …
  case other
}

/// Motion's default transitions (`animation/utils/default-transitions.mjs`): what a value does
/// when nothing says otherwise. Transforms spring, scale springs without overshooting to 0, and
/// everything else eases for 0.3 s; more than two keyframes play over 0.8 s.
public enum MotionDefaults {
  public static let underDampedSpring = MotionSpec(.spring(MotionSpringParameters(stiffness: 500, damping: 25, restSpeed: 10)))

  public static func criticallyDampedSpring(target: Double) -> MotionSpec {
    MotionSpec(.spring(MotionSpringParameters(stiffness: 550, damping: target == 0 ? 2 * 550.0.squareRoot() : 30, restSpeed: 10)))
  }

  public static let keyframes = MotionSpec(.tween(durationMs: 800, ease: .easeInOut))
  /// A slightly shallower version of the browser's default ease.
  public static let ease = MotionSpec(.tween(durationMs: 300, ease: .cubicBezier(0.25, 0.1, 0.35, 1)))

  public static func spec(for kind: MotionValueKind, keyframeCount: Int = 2, target: Double) -> MotionSpec {
    if keyframeCount > 2 { return keyframes }
    switch kind {
    case .scale: return criticallyDampedSpring(target: target)
    case .transform: return underDampedSpring
    case .other: return ease
    }
  }
}

// MARK: Coding

/// As a Motion transition object, flat: `{"type": "spring", "visualDuration": 0.2, "bounce": 0}`,
/// `{"type": "tween", "durationMs": 120, "ease": "easeOut"}`, `{"type": "inertia", "power": 0.8}`
/// or `{"type": "instant"}`, with `delayMs`, `repeat`, `repeatType` and `repeatDelayMs` when set.
/// Times are milliseconds except a spring's `visualDuration`, which is seconds as in Motion.
extension MotionSpec {
  private enum Keys: String, CodingKey {
    case type, stiffness, damping, mass, durationMs, bounce, visualDuration, restSpeed, restDelta
    case ease, power, timeConstant, bounceStiffness, bounceDamping, min, max
    case delayMs, `repeat`, repeatType, repeatDelayMs
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    switch try c.decode(String.self, forKey: .type) {
    case "spring":
      kind = .spring(MotionSpringParameters(
        stiffness: try c.decodeIfPresent(Double.self, forKey: .stiffness), damping: try c.decodeIfPresent(Double.self, forKey: .damping),
        mass: try c.decodeIfPresent(Double.self, forKey: .mass), durationMs: try c.decodeIfPresent(Double.self, forKey: .durationMs),
        bounce: try c.decodeIfPresent(Double.self, forKey: .bounce), visualDuration: try c.decodeIfPresent(Double.self, forKey: .visualDuration),
        restSpeed: try c.decodeIfPresent(Double.self, forKey: .restSpeed), restDelta: try c.decodeIfPresent(Double.self, forKey: .restDelta)
      ))
    case "tween":
      kind = .tween(durationMs: try c.decode(Double.self, forKey: .durationMs), ease: try c.decodeIfPresent(MotionEase.self, forKey: .ease) ?? .easeInOut)
    case "inertia":
      var p = MotionInertiaParameters()
      p.power = try c.decodeIfPresent(Double.self, forKey: .power) ?? p.power
      p.timeConstant = try c.decodeIfPresent(Double.self, forKey: .timeConstant) ?? p.timeConstant
      p.bounceStiffness = try c.decodeIfPresent(Double.self, forKey: .bounceStiffness) ?? p.bounceStiffness
      p.bounceDamping = try c.decodeIfPresent(Double.self, forKey: .bounceDamping) ?? p.bounceDamping
      p.min = try c.decodeIfPresent(Double.self, forKey: .min)
      p.max = try c.decodeIfPresent(Double.self, forKey: .max)
      p.restDelta = try c.decodeIfPresent(Double.self, forKey: .restDelta) ?? p.restDelta
      p.restSpeed = try c.decodeIfPresent(Double.self, forKey: .restSpeed)
      kind = .inertia(p)
    case "instant":
      kind = .instant
    case let other:
      throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown transition type \(other)")
    }
    let repeatCount = try c.decodeIfPresent(Int.self, forKey: .repeat) ?? 0
    playback = MotionPlayback(
      delayMs: try c.decodeIfPresent(Double.self, forKey: .delayMs) ?? 0, repeatCount: repeatCount < 0 ? MotionPlayback.forever : repeatCount,
      repeatType: try c.decodeIfPresent(MotionRepeatType.self, forKey: .repeatType) ?? .loop,
      repeatDelayMs: try c.decodeIfPresent(Double.self, forKey: .repeatDelayMs) ?? 0
    )
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: Keys.self)
    switch kind {
    case .spring(let p):
      try c.encode("spring", forKey: .type)
      try c.encodeIfPresent(p.stiffness, forKey: .stiffness)
      try c.encodeIfPresent(p.damping, forKey: .damping)
      try c.encodeIfPresent(p.mass, forKey: .mass)
      try c.encodeIfPresent(p.durationMs, forKey: .durationMs)
      try c.encodeIfPresent(p.bounce, forKey: .bounce)
      try c.encodeIfPresent(p.visualDuration, forKey: .visualDuration)
      try c.encodeIfPresent(p.restSpeed, forKey: .restSpeed)
      try c.encodeIfPresent(p.restDelta, forKey: .restDelta)
    case .tween(let duration, let ease):
      try c.encode("tween", forKey: .type)
      try c.encode(duration, forKey: .durationMs)
      try c.encode(ease, forKey: .ease)
    case .inertia(let p):
      try c.encode("inertia", forKey: .type)
      try c.encode(p.power, forKey: .power)
      try c.encode(p.timeConstant, forKey: .timeConstant)
      try c.encode(p.bounceStiffness, forKey: .bounceStiffness)
      try c.encode(p.bounceDamping, forKey: .bounceDamping)
      try c.encodeIfPresent(p.min, forKey: .min)
      try c.encodeIfPresent(p.max, forKey: .max)
      try c.encode(p.restDelta, forKey: .restDelta)
      try c.encodeIfPresent(p.restSpeed, forKey: .restSpeed)
    case .instant:
      try c.encode("instant", forKey: .type)
    }
    if playback.delayMs != 0 { try c.encode(playback.delayMs, forKey: .delayMs) }
    if playback.repeatCount != 0 {
      // -1 is forever.
      try c.encode(playback.repeatCount == MotionPlayback.forever ? -1 : playback.repeatCount, forKey: .repeat)
      try c.encode(playback.repeatType, forKey: .repeatType)
      if playback.repeatDelayMs != 0 { try c.encode(playback.repeatDelayMs, forKey: .repeatDelayMs) }
    }
  }
}
