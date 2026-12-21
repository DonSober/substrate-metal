import Foundation
import SubstrateMotion

/// The heat map's position through time, in weeks from home (negative: into the past), and
/// everything that moves it (`map-motion.ts`).
///
/// - Fingers on: the map follows them 1:1, rubber-banded past either end (UIScrollView's
///   `x·d·c / (d + c·x)`, with `d` capped at `stretch`). The canvas hands over the trackpad's
///   movement once per frame, resampled to the display, so the follow spring the web needs to
///   smooth out uneven wheel events isn't needed here.
/// - Fingers off: the map carries on from its own speed on friction, aimed by `modifyTarget` so
///   the whole glide is one deceleration onto a whole week (Motion's `inertia`). Past an end, its
///   edge spring sends it back. macOS's own momentum is ignored: the map coasts on its own.
/// - Slow throws, and throws whose nearest week would make the coast feel wrong, land on a
///   spring instead.
/// - A press on the gliding map brakes it: much stronger friction, onto the next week.
/// - The timeline's brush: held, the map follows it 1:1 (rubber-banded); let go, it coasts from
///   the drag's speed on the timeline's shorter friction. A click on the timeline seeks: a coast
///   that lands exactly on the week asked for, and dragging on from there builds on it.
public struct MapMotion {
  /// Apple's spring: `duration` the perceptual response in ms, `bounce` 0 for no overshoot.
  public struct Spring: Sendable {
    public let duration: Double
    public let bounce: Double
  }

  // `MAP_MOTION` in `heatmap.tsx`. Times in ms, distances in weeks.
  /// Timeline coasts (the brush let go, a seek): friction time constant. A throw at v weeks per ms
  /// travels v × this.
  static let coastMs = 80.0
  /// A press on the moving map: friction while braking.
  static let brakeMs = 25.0
  /// Throws slower than this (map points per ms) settle on the landing spring instead.
  static let landSpeedPt = 0.3
  static let landing = Spring(duration: 150, bounce: 0)
  /// Pushing back from past either end: stiff, so the overshoot is short and the return quick.
  static let edge = Spring(duration: 120, bounce: 0)
  /// Resistance past either end, and the most it can stretch.
  static let rubberBand = 0.55
  static let stretch = 3.0
  /// The farthest one throw can carry the map.
  static let maxThrow = 52.0
  /// Fingers off: friction time constant.
  static let frictionMs = 200.0
  /// Hover comes back once a glide slows below this (map points per ms).
  static let hoverSpeedPt = 0.3
  /// Input this much older than the lift means the fingers were held still: no throw.
  static let heldStillMs = 50.0
  /// The smallest visible difference, in weeks (a fifth of a point).
  static let precision = 0.01
  /// How far back the speed is measured.
  static let velocityWindowMs = 40.0

  private enum Driver {
    case inertia(MotionInertia)
    case spring(MotionSpring)
  }

  private enum Phase { case idle, swiping, tracking, gliding }

  /// Where the map is, in weeks from home.
  public private(set) var value: Double = 0
  /// Something is moving it, or it's moving on its own.
  public private(set) var isMoving = false
  /// Not moving, or a glide slowing to its end: the hover can show.
  public private(set) var isSlow = true
  public var limits: ClosedRange<Double> = 0...0
  /// The visible columns: the rubber band's `d` (capped by `stretch`).
  public var span = 1.0
  /// One week, in points: turns the point speeds above into weeks.
  public var weekPt = 22.0
  public var reduceMotion = false

  private var phase = Phase.idle
  private var driver: Driver?
  private var isCoasting = false
  private var elapsed = 0.0
  /// Where the running glide rests.
  private var target: Double?
  /// Fingers on, or the brush held: where they've taken the map, before resistance.
  private var input = 0.0
  /// A seek's destination, kept until it rests: dragging the brush meanwhile builds on it.
  private var seekTo: Double?
  /// The brush held after a seek: closing the gap to where the seek was heading on the landing
  /// spring, before following 1:1.
  private var catching = false
  private var clock = 0.0
  private var lastInput = -Double.infinity
  /// Recent positions, for the speed.
  private var samples: [(t: Double, x: Double)] = []
  private var lastSpeed = 0.0

  public init() {}

  /// Weeks per ms, over the last few frames.
  public var velocity: Double {
    guard let last = samples.last, let first = samples.first(where: { last.t - $0.t <= Self.velocityWindowMs }),
          last.t > first.t else { return 0 }
    return (last.x - first.x) / (last.t - first.t)
  }

  /// Under the fingers or the brush.
  public var isTracking: Bool { phase == .swiping || phase == .tracking }

  /// Where it will come to rest.
  public var destination: Double {
    if let seekTo { return seekTo }
    switch phase {
    case .tracking: return value
    case .swiping: return clampToLimits(input.rounded())
    case .gliding: return target ?? value
    case .idle: return value
    }
  }

  // MARK: Swipes

  /// Fingers land: catch the map where it is.
  public mutating func touch() {
    if phase != .swiping {
      driver = nil
      target = nil
      seekTo = nil
      catching = false
      phase = .swiping
      input = value
    }
    start()
  }

  /// The fingers moved by `delta` weeks.
  public mutating func feed(_ delta: Double) {
    if phase != .swiping { touch() }
    input += delta
    lastInput = clock
    value = resist(input)
  }

  /// Fingers lift: the map carries on from its own speed, onto a week.
  public mutating func lift() {
    guard phase == .swiping else { return }
    let speed = clock - lastInput <= Self.heldStillMs ? velocity : 0
    let max = Self.maxThrow / Self.frictionMs
    coast(min(max, Swift.max(-max, speed)), tauMs: Self.frictionMs)
  }

  /// A press on the moving map: a much shorter slide onto the next week. Returns whether it braked.
  @discardableResult
  public mutating func brake() -> Bool {
    guard phase == .gliding, isCoasting else { return false }
    seekTo = nil
    coast(velocity, tauMs: Self.brakeMs)
    return true
  }

  // MARK: The timeline

  /// The brush is grabbed: stop where it is and follow it.
  public mutating func grab() {
    driver = nil
    target = nil
    seekTo = nil
    catching = false
    phase = .tracking
    input = value
    start()
  }

  /// The brush moved by `delta` weeks: 1:1. A seek under way is built on, not dropped.
  public mutating func track(_ delta: Double) {
    if phase != .tracking {
      let from = seekTo
      grab()
      if let from {
        input = from
        catching = true
      }
    }
    input += delta
    lastInput = clock
    let to = resist(input)
    guard catching, !reduceMotion else {
      catching = false
      driver = nil
      value = to
      return
    }
    // Close the gap on the landing spring, retargeted every move.
    driver = .spring(spring(to, Self.landing))
    elapsed = 0
  }

  /// The brush let go: throw from its speed, or land where it is if it was held still.
  public mutating func release() {
    guard phase == .tracking else { return }
    catching = false
    let speed = clock - lastInput <= Self.heldStillMs ? velocity : 0
    let max = Self.maxThrow / Self.coastMs
    coast(min(max, Swift.max(-max, speed)), tauMs: Self.coastMs)
  }

  /// Goes to `weeks` (a click on the timeline) on the same friction a throw slows down with,
  /// landing exactly on that week.
  public mutating func seek(to weeks: Double) {
    let dest = clampToLimits(weeks.rounded())
    catching = false
    seekTo = dest
    guard !reduceMotion else { return settle(at: dest) }
    coast((dest - value) / Self.coastMs, tauMs: Self.coastMs, fixed: dest)
  }

  /// Puts the map at `value` at once (a resize, or reduced motion).
  public mutating func jump(to value: Double) {
    settle(at: value)
  }

  // MARK: Frames

  /// Advances by `dtMs`. Returns whether it's still moving.
  @discardableResult
  public mutating func advance(dtMs: Double) -> Bool {
    clock += dtMs
    if phase == .tracking, let driver {
      // Catching up with the brush after a seek.
      elapsed += dtMs
      let state: MotionState
      switch driver {
      case .inertia(let inertia): state = inertia.next(elapsed)
      case .spring(let spring): state = spring.next(elapsed)
      }
      value = state.value
      if state.done {
        self.driver = nil
        catching = false
      }
    } else if phase == .gliding, let driver {
      elapsed += dtMs
      let state: MotionState
      switch driver {
      case .inertia(let inertia): state = inertia.next(elapsed)
      case .spring(let spring): state = spring.next(elapsed)
      }
      value = state.value
      if state.done {
        record()
        settle(at: target ?? value)
        return false
      }
    }
    record()
    if phase == .gliding && !isSlow {
      // A glide drifting the last short way, inside the ends: the hover can come back.
      let speed = abs(velocity)
      if speed < Self.hoverSpeedPt / weekPt, speed <= lastSpeed, limits.contains(value) {
        isSlow = true
      }
      lastSpeed = speed
    }
    return isMoving
  }

  private mutating func record() {
    samples.append((clock, value))
    samples.removeAll { clock - $0.t > Self.velocityWindowMs * 2 }
  }

  // MARK: Glides

  private mutating func start() {
    isMoving = true
    isSlow = false
    lastSpeed = abs(velocity)
  }

  private mutating func settle(at value: Double) {
    driver = nil
    phase = .idle
    target = nil
    seekTo = nil
    catching = false
    isCoasting = false
    self.value = value
    samples = [(clock, value)]
    isMoving = false
    isSlow = true
  }

  private var rest: (delta: Double, speed: Double) { (Self.precision / 10, Self.precision) }

  /// A spring landing on `to`, starting from the map's current speed.
  private mutating func land(_ to: Double, _ spring: Spring = Self.landing) {
    guard !reduceMotion else { return settle(at: to) }
    run(to, coasting: false, .spring(self.spring(to, spring)))
  }

  /// A spring from where the map is, at its current speed, to `to`.
  private func spring(_ to: Double, _ spring: Spring) -> MotionSpring {
    MotionSpring(MotionSpringOptions(
      from: value, to: to, bounce: spring.bounce, visualDuration: spring.duration / 1000,
      velocity: velocity * 1000, restSpeed: rest.speed, restDelta: rest.delta))
  }

  /// Coasts from `speed` (weeks per ms) on friction `tauMs` onto `fixed` (a seek's week), else the
  /// week nearest where friction alone would stop it.
  private mutating func coast(_ speed: Double, tauMs: Double, fixed: Double? = nil) {
    // Let go while stretched past an end: push back.
    guard limits.contains(value) else { return land(clampToLimits(value), Self.edge) }
    // Not clamped: a throw past an end runs into it and the edge spring sends it back.
    let dest = fixed ?? (value + speed * tauMs).rounded()
    guard !reduceMotion else { return settle(at: clampToLimits(dest)) }
    let ratio = (dest - value) / (speed * tauMs)
    let aimable = fixed != nil || !limits.contains(dest) || (ratio >= 0.5 && ratio <= 2)
    // Too slow to coast, or a week that would make the coast feel wrong: the spring lands it.
    guard abs(speed) >= Self.landSpeedPt / weekPt, aimable else { return land(clampToLimits(dest)) }
    let seconds = Self.edge.duration / 1000
    run(clampToLimits(dest), coasting: true, .inertia(MotionInertia(
      from: value, velocity: speed * 1000, power: tauMs / 1000, timeConstant: tauMs,
      bounceDamping: 4 * .pi * (1 - Self.edge.bounce) / seconds,
      bounceStiffness: pow(2 * .pi / seconds, 2), modifyTarget: { _ in dest },
      min: limits.lowerBound, max: limits.upperBound, restDelta: rest.delta, restSpeed: rest.speed)))
  }

  private mutating func run(_ to: Double, coasting: Bool, _ driver: Driver) {
    self.driver = driver
    phase = .gliding
    isCoasting = coasting
    target = to
    elapsed = 0
    start()
  }

  private func clampToLimits(_ x: Double) -> Double {
    min(limits.upperBound, max(limits.lowerBound, x))
  }

  /// Past either end, the map follows a shrinking share of the fingers.
  private func resist(_ x: Double) -> Double {
    let d = max(1e-6, min(span, Self.stretch))
    let c = Self.rubberBand
    func band(_ over: Double) -> Double { over * d * c / (d + c * over) }
    if x > limits.upperBound { return limits.upperBound + band(x - limits.upperBound) }
    if x < limits.lowerBound { return limits.lowerBound - band(limits.lowerBound - x) }
    return x
  }
}
