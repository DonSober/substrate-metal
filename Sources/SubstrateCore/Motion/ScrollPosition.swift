import Foundation
import SubstrateMotion

/// A scroll offset driven the way a standard `NSScrollView` drives it. Every scrollable area
/// keeps one of these and draws at `presented(scale:)`.
///
/// - Trackpad deltas (finger and the system's momentum alike) apply 1:1 as they arrive: macOS
///   supplies the inertia, so none is simulated.
/// - Wheel notches add to a target the offset eases toward with frame-rate-independent damping,
///   `value = lerp(value, target, 1 − e^(−λ·dt))`, so fast spins accumulate smoothly.
/// - Programmatic scrolls ride a spring; a new one keeps the current velocity, and any gesture
///   interrupts it where it is.
/// - The offset stays exact; only what's drawn is rounded to device pixels (no text shimmer, no
///   distance lost).
public struct ScrollPosition {
  /// Wheel damping λ, per second: about 95% of a notch lands in 120 ms.
  public static let wheelDamping = 25.0
  /// Programmatic scrolls: no bounce, settled in about 0.4 s.
  public static let spring = MotionTransition.springDuration(visual: 0.4, bounce: 0)

  /// The exact offset, in points.
  public private(set) var value: Double
  /// Where wheel notches are heading, while they ease in.
  private var wheelTarget: Double?
  /// A programmatic scroll in flight.
  private var programmatic: MotionValue?
  /// Points per second, measured over the last frame (seeds a programmatic scroll started mid-motion).
  public private(set) var velocity = 0.0
  private var valueAtLastStep: Double

  public init(_ value: Double = 0) {
    self.value = value
    valueAtLastStep = value
  }

  /// A trackpad delta (finger or momentum): applied as is, stopping any easing or spring.
  public mutating func gesture(_ dy: Double) {
    wheelTarget = nil
    programmatic = nil
    value += dy
  }

  /// A wheel notch: added to the target, eased toward over the next frames.
  public mutating func wheel(_ dy: Double) {
    programmatic = nil
    wheelTarget = (wheelTarget ?? value) + dy
  }

  /// Scrolls to `target`: on a spring that keeps the current velocity, or at once.
  public mutating func scroll(to target: Double, animated: Bool) {
    wheelTarget = nil
    guard animated else {
      programmatic = nil
      value = target
      return
    }
    var spring = programmatic ?? MotionValue(value, velocity: velocity)
    spring.animate(to: target, with: Self.spring, holdsFirstFrame: false)
    programmatic = spring
  }

  /// Sets the offset outright (content resized), keeping any motion's target inside `range`.
  public mutating func clamp(to range: ClosedRange<Double>) {
    value = min(max(value, range.lowerBound), range.upperBound)
    if let target = wheelTarget {
      let held = min(max(target, range.lowerBound), range.upperBound)
      wheelTarget = held == value ? nil : held
    }
    if let spring = programmatic, !range.contains(spring.target) {
      scroll(to: min(max(spring.target, range.lowerBound), range.upperBound), animated: true)
    }
  }

  /// Whether a wheel ease or a spring is still moving the offset.
  public var isMoving: Bool { wheelTarget != nil || programmatic != nil }

  /// Advances easing and springs by `dtMs`. Returns whether the offset still moves on its own.
  public mutating func step(dtMs: Double) -> Bool {
    let dt = max(0, dtMs) / 1000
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
}
