import Foundation
import SubstrateMotion

/// A scroll offset driven the way a standard `NSScrollView` drives it. Every scrollable area
/// keeps one of these and draws at `presented(scale:)`.
///
/// - Trackpad deltas (finger and the system's momentum alike) apply 1:1: macOS supplies the
///   inertia, so none is simulated. The canvas resamples them to the display first
///   (`ScrollResampler`), so each arrives once per frame, as that frame's share of the movement,
///   and may damp the momentum first (`MomentumFriction`).
/// - Wheel notches add to a target the offset eases toward with frame-rate-independent damping,
///   `value = lerp(value, target, 1 − e^(−λ·dt))`, so fast spins accumulate smoothly.
/// - Programmatic scrolls ride a spring; a new one keeps the current velocity, and any gesture
///   interrupts it where it is.
/// - With `bounces` (off by default), the edges are elastic, as in `NSScrollView`: a finger
///   dragging past one meets a rubber band, momentum that reaches one carries on past it and
///   springs back, and a finger lifting past one springs back. Without it the owner's `clamp`
///   holds the offset inside the range.
/// - The offset stays exact; only what's drawn is rounded to device pixels (no text shimmer, no
///   distance lost).
public struct ScrollPosition {
  /// Wheel damping λ, per second: about 95% of a notch lands in 120 ms.
  public static let wheelDamping = 25.0
  /// Programmatic scrolls: no bounce, settled in about 0.4 s.
  public static let spring = MotionTransition.springDuration(visual: 0.4, bounce: 0)
  /// Back to the edge after an overscroll: no bounce, settled in about 0.45 s.
  public static let bounceBack = MotionTransition.springDuration(visual: 0.45, bounce: 0)
  /// The rubber band's stiffness (UIScrollView's 0.55): the stretch shown for a finger `x` past
  /// the edge is `d · (1 − 1 / (x·c/d + 1))`, never reaching `d`, the viewport's height.
  public static let rubberBand = 0.55
  /// The fastest momentum carried past an edge, in points per second; faster flicks overshoot no
  /// further (about 70 pt with `bounceBack`).
  public static let maxBounceVelocity = 2200.0

  /// Elastic edges (see above).
  public var bounces = false
  /// The length the rubber band stretches against: the viewport's height, set by the owner.
  public var dimension = 800.0

  /// How a trackpad delta was made.
  public enum Phase {
    case finger, momentum
  }

  /// The exact offset, in points.
  public private(set) var value: Double
  /// Where wheel notches are heading, while they ease in.
  private var wheelTarget: Double?
  /// A programmatic scroll or a spring back from an edge, in flight.
  private var programmatic: MotionValue?
  /// Points per second, measured over the last frame (seeds a programmatic scroll started mid-motion).
  public private(set) var velocity = 0.0
  private var valueAtLastStep: Double
  /// The last frame's length in seconds (turns a momentum delta into a speed at an edge).
  private var lastDt = 1.0 / 120
  /// Where the offset may rest (set by `clamp`).
  public private(set) var range = -Double.infinity...Double.infinity
  /// A finger is on the trackpad, and where it would have the offset with no rubber band.
  private var dragging = false
  private var unbanded = 0.0
  /// The rest of this momentum is ignored: it met an edge, or the finger lifted past one.
  private var ignoresMomentum = false

  public init(_ value: Double = 0) {
    self.value = value
    valueAtLastStep = value
  }

  /// A trackpad delta: applied as is (rubber-banded past an edge while bouncing), stopping any
  /// easing or spring.
  public mutating func gesture(_ dy: Double, phase: Phase = .finger) {
    wheelTarget = nil
    guard bounces else {
      programmatic = nil
      value += dy
      return
    }
    switch phase {
    case .finger:
      programmatic = nil
      if !dragging {
        // Caught mid-bounce or at rest: carry on from what's shown.
        dragging = true
        ignoresMomentum = false
        unbanded = unband(value)
      }
      unbanded += dy
      value = band(unbanded)
    case .momentum:
      dragging = false
      guard !ignoresMomentum else { return }
      programmatic = nil
      if !range.contains(value) {
        // Lifted past an edge with no `release` first: spring back, and let the momentum go.
        springBack(velocity: 0)
        return
      }
      let next = value + dy
      guard !range.contains(next) else {
        value = next
        return
      }
      // The momentum meets the edge: it carries on past it at its speed, and springs back.
      let edge = min(max(next, range.lowerBound), range.upperBound)
      let speed = min(abs(dy) / max(lastDt, 1.0 / 240), Self.maxBounceVelocity)
      value = edge
      springBack(velocity: dy > 0 ? speed : -speed)
    }
  }

  /// The finger lifted (or the gesture ended): past an edge, spring back and ignore any momentum.
  public mutating func release() {
    guard dragging else { return }
    dragging = false
    if bounces, !range.contains(value) {
      springBack(velocity: 0)
    }
  }

  /// A wheel notch: added to the target, eased toward over the next frames.
  public mutating func wheel(_ dy: Double) {
    programmatic = nil
    dragging = false
    let from = wheelTarget ?? min(max(value, range.lowerBound), range.upperBound)
    wheelTarget = from + dy
    if bounces {
      // The wheel doesn't stretch the edges; past one it eases back inside.
      wheelTarget = min(max(wheelTarget!, range.lowerBound), range.upperBound)
    }
  }

  /// Scrolls to `target`: on a spring that keeps the current velocity, or at once.
  public mutating func scroll(to target: Double, animated: Bool) {
    wheelTarget = nil
    dragging = false
    guard animated else {
      programmatic = nil
      value = target
      return
    }
    var spring = programmatic ?? MotionValue(value, velocity: velocity)
    spring.animate(to: target, with: Self.spring, holdsFirstFrame: false)
    programmatic = spring
  }

  /// Sets where the offset may rest (the content resized, or every frame). Without `bounces` the
  /// offset is held inside; with it, an offset past an edge that nothing is moving springs back.
  /// Any motion's target is kept inside.
  public mutating func clamp(to range: ClosedRange<Double>) {
    self.range = range
    if !bounces { value = min(max(value, range.lowerBound), range.upperBound) }
    if let target = wheelTarget {
      let held = min(max(target, range.lowerBound), range.upperBound)
      wheelTarget = held == value ? nil : held
    }
    if let spring = programmatic, !range.contains(spring.target) {
      let target = min(max(spring.target, range.lowerBound), range.upperBound)
      if bounces { springBack(to: target, velocity: spring.velocity) } else { scroll(to: target, animated: true) }
    }
    if bounces, !dragging, programmatic == nil, wheelTarget == nil, !range.contains(value) {
      springBack(velocity: 0)
    }
  }

  /// Whether a wheel ease or a spring is still moving the offset.
  public var isMoving: Bool { wheelTarget != nil || programmatic != nil }

  /// The offset past the nearer edge (negative above the top), or 0 inside the range.
  public var overscroll: Double {
    if value < range.lowerBound { return value - range.lowerBound }
    if value > range.upperBound { return value - range.upperBound }
    return 0
  }

  /// The offset held inside the range: where it rests once any overscroll has sprung back.
  public var resting: Double { value - overscroll }

  /// Advances easing and springs by `dtMs`. Returns whether the offset still moves on its own.
  public mutating func step(dtMs: Double) -> Bool {
    let dt = max(0, dtMs) / 1000
    if dt > 0 { lastDt = dt }
    if let target = wheelTarget {
      value += (target - value) * (1 - exp(-Self.wheelDamping * dt))
      // Within a hundredth of a point: there.
      if abs(target - value) < 0.01 {
        value = target
        wheelTarget = nil
      }
    }
    if var spring = programmatic {
      let moving = spring.advance(dtMs: dtMs)
      value = spring.value
      programmatic = moving ? spring : nil
    }
    if dt > 0 {
      velocity = (value - valueAtLastStep) / dt
    }
    valueAtLastStep = value
    return isMoving
  }

  /// The offset to draw at: rounded to whole device pixels.
  public func presented(scale: Double) -> Double {
    (value * scale).rounded() / scale
  }

  // MARK: Edges

  private mutating func springBack(velocity: Double) {
    springBack(to: min(max(value, range.lowerBound), range.upperBound), velocity: velocity)
  }

  private mutating func springBack(to edge: Double, velocity: Double) {
    dragging = false
    ignoresMomentum = true
    wheelTarget = nil
    var spring = MotionValue(value, velocity: velocity)
    spring.animate(to: edge, with: Self.bounceBack, holdsFirstFrame: false)
    programmatic = spring.isAnimating ? spring : nil
  }

  /// The stretch shown for a finger `x` points past an edge.
  private func stretch(_ x: Double) -> Double {
    let d = max(dimension, 1)
    return d * (1 - 1 / (x * Self.rubberBand / d + 1))
  }

  /// The finger distance past an edge that shows a stretch of `y`.
  private func unstretch(_ y: Double) -> Double {
    let d = max(dimension, 1)
    let y = min(y, d * 0.999)
    return d / Self.rubberBand * (1 / (1 - y / d) - 1)
  }

  private func band(_ x: Double) -> Double {
    if x < range.lowerBound { return range.lowerBound - stretch(range.lowerBound - x) }
    if x > range.upperBound { return range.upperBound + stretch(x - range.upperBound) }
    return x
  }

  private func unband(_ y: Double) -> Double {
    if y < range.lowerBound { return range.lowerBound - unstretch(range.lowerBound - y) }
    if y > range.upperBound { return range.upperBound + unstretch(y - range.upperBound) }
    return y
  }
}
