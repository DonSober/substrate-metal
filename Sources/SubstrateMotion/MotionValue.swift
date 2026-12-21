import Foundation

/// How a value gets from where it is to a target.
public enum MotionTransition: Sendable {
  case spring(stiffness: Double, damping: Double, mass: Double)
  case springDuration(visual: Double, bounce: Double) // seconds
  case tween(durationMs: Double, ease: @Sendable (Double) -> Double)
}

/// A number animated the way Motion animates a motion value: starting a new animation takes the
/// current value as its origin and the current velocity (units per second) as its initial velocity.
/// Step it with `advance(dtMs:)` each frame; it reports whether it is still moving.
///
/// A new animation can show its origin on the first frame after it starts, as a CSS transition
/// does: it takes its start time from the first frame that styles the change, so the input that
/// starts one only moves things a frame later. Motion's `animate` anchors at the moment it's
/// called instead, so its animations move on the first frame (`holdsFirstFrame: false`).
///
/// Not `Sendable`: a running spring is a reference (`MotionSpring` keeps Motion's mutable generator
/// state), so copies share it. Keep each value on one actor and don't copy one mid-animation.
public struct MotionValue {
  public private(set) var value: Double
  /// Units per second: analytical for springs, frame-to-frame for tweens.
  public private(set) var velocity: Double = 0
  public private(set) var isAnimating = false
  /// Where it's headed: the value itself at rest.
  public private(set) var target: Double

  private enum Driver {
    case none
    case spring(MotionSpring)
    case tween(MotionTween)
  }
  private var driver: Driver = .none
  private var elapsed = 0.0
  /// The next `advance` is the frame the animation starts on: it holds the origin.
  private var isStarting = false

  public init(_ value: Double) {
    self.value = value
    target = value
  }

  /// A value already moving at `velocity` (units per second), which the next `animate` carries on.
  public init(_ value: Double, velocity: Double) {
    self.init(value)
    self.velocity = velocity
  }

  /// Jumps to `value` with no motion.
  public mutating func snap(to value: Double) {
    self.value = value
    target = value
    velocity = 0
    isAnimating = false
    isStarting = false
    driver = .none
  }

  /// Starts animating to `target`. A value already at `target` and at rest stays put; one given a
  /// velocity (`init(_:velocity:)`) carries on past it and comes back, as Motion's spring does.
  public mutating func animate(to target: Double, with transition: MotionTransition, holdsFirstFrame: Bool = true) {
    if !isAnimating && value == target && velocity == 0 { return }
    self.target = target
    elapsed = 0
    isAnimating = true
    isStarting = holdsFirstFrame
    switch transition {
    case .spring(let k, let c, let m):
      driver = .spring(MotionSpring(MotionSpringOptions(from: value, to: target, stiffness: k, damping: c, mass: m, velocity: velocity)))
    case .springDuration(let visual, let bounce):
      driver = .spring(MotionSpring(MotionSpringOptions(from: value, to: target, bounce: bounce, visualDuration: visual, velocity: velocity)))
    case .tween(let durationMs, let ease):
      driver = .tween(MotionTween(from: value, to: target, durationMs: durationMs, ease: ease))
      velocity = 0
    }
  }

  /// Advances by `dtMs` and returns whether the value is still animating.
  @discardableResult
  public mutating func advance(dtMs: Double) -> Bool {
    guard isAnimating else { return false }
    if isStarting {
      isStarting = false
      return true
    }
    elapsed += dtMs
    let previous = value
    switch driver {
    case .none:
      isAnimating = false
    case .spring(let spring):
      let state = spring.next(elapsed)
      value = state.value
      velocity = state.done ? 0 : spring.velocity(at: elapsed)
      isAnimating = !state.done
    case .tween(let tween):
      let state = tween.next(elapsed)
      value = state.value
      velocity = state.done || dtMs <= 0 ? 0 : (value - previous) / dtMs * 1000
      isAnimating = !state.done
    }
    if !isAnimating { driver = .none }
    return isAnimating
  }
}
