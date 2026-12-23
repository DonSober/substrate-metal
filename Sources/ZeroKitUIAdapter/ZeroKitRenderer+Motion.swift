import ZeroKitUI

/// How long a part takes to ease into hover, press and focus, and out again, in seconds. At 0 the value
/// snaps.
public struct MotionTimings: Hashable, Sendable {
  public var hover: Double
  public var press: Double
  public var focus: Double
  public init(hover: Double = 0.12, press: Double = 0.08, focus: Double = 0.12) {
    self.hover = hover
    self.press = press
    self.focus = focus
  }
  /// Everything snaps.
  public static let none = MotionTimings(hover: 0, press: 0, focus: 0)
}

/// A part's states as values to draw with, each 0 to 1. Only one that's read is animated, so a part
/// that ignores them costs no frames. With Reduce Motion on they snap.
extension PartVisuals {
  /// `isHovered`, eased.
  public var hover: Float { renderer.ease(ref, .hover, toward: isHovered ? 1 : 0, over: renderer.motion.hover) }
  /// `isPressed`, eased.
  public var press: Float { renderer.ease(ref, .press, toward: isPressed ? 1 : 0, over: renderer.motion.press) }
  /// `showsFocus`, eased: how much of a focus ring to draw.
  public var focus: Float { renderer.ease(ref, .focus, toward: showsFocus ? 1 : 0, over: renderer.motion.focus) }
  /// How far a popup or toast has appeared: from 0 up to 1 as it enters, back to 0 as it leaves, over
  /// the durations in its options. 1 for a part that only comes and goes.
  public var presence: Float {
    guard let transition else { return 1 }
    let isLeaving = transition.phase == .leaving || transition.phase == .hidden
    return renderer.ease(ref, .presence, toward: isLeaving ? 0 : 1,
                         over: isLeaving ? transition.durations.exit : transition.durations.enter,
                         from: transition.phase == .entering && transition.durations.enter > 0 ? 0 : nil)
  }
}

extension ZeroKitRenderer {
  struct EaseKey: Hashable {
    enum Value { case hover, press, focus, presence }
    var ref: PartRef
    var value: Value
  }

  struct Ease {
    var from: Float
    var to: Float
    var start: Double
    var duration: Double
    /// A frame has read the value it ends on.
    var isSettled = false
    var wasRead = true

    func value(at now: Double) -> Float {
      guard duration > 0 else { return to }
      let left = Float(1 - min(1, max(0, (now - start) / duration)))
      // Fast at first, then settling.
      return to - (to - from) * left * left * left
    }
  }

  /// Where a value is this frame, on its way to `target`. One asked for the first time is already
  /// there, unless it says where it comes `from`. A new target starts from wherever it has got to.
  func ease(_ ref: PartRef, _ value: EaseKey.Value, toward target: Float, over duration: Double,
            from initial: Float? = nil) -> Float {
    let key = EaseKey(ref: ref, value: value)
    let now = runtime.now
    let duration = runtime.reducesMotion ? 0 : duration
    var ease = eases[key] ?? Ease(from: initial ?? target, to: target, start: now, duration: duration)
    if ease.to != target {
      ease = Ease(from: ease.value(at: now), to: target, start: now, duration: duration)
    } else if duration == 0 {
      ease.duration = 0
    }
    let current = ease.value(at: now)
    ease.isSettled = current == ease.to
    ease.wasRead = true
    eases[key] = ease
    return current
  }

  /// Forgets what the frame didn't read, and asks for more frames while something is on its way. The
  /// callback ends once a frame has drawn the last value, so an idle canvas stays asleep.
  func keepEasing() {
    eases = eases.filter { $0.value.wasRead }
    for key in eases.keys { eases[key]?.wasRead = false }
    guard easing == nil, eases.values.contains(where: { !$0.isSettled }) else { return }
    easing = runtime.onFrame { [weak self] _ in
      guard let self else { return false }
      let isMoving = eases.values.contains { !$0.isSettled }
      if !isMoving { easing = nil }
      return isMoving
    }
  }
}
