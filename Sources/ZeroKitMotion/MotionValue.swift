import Foundation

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
  /// Units per second: analytical for springs, frame-to-frame otherwise.
  public private(set) var velocity: Double = 0
  public private(set) var isAnimating = false
  /// Where it's headed: the value itself at rest.
  public private(set) var target: Double

  private var track: MotionTrack?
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
    track = nil
  }

  /// Stops where it is, as Motion's `stop()`.
  public mutating func stop() { snap(to: value) }

  /// Starts animating to `target`. A value already at `target` and at rest stays put; one given a
  /// velocity (`init(_:velocity:)`) carries on past it and comes back, as Motion's spring does.
  public mutating func animate(
    to target: Double, with transition: MotionTransition, playback: MotionPlayback = .once, holdsFirstFrame: Bool = true
  ) {
    if case .instant = transition {
      snap(to: target)
      return
    }
    if !isAnimating && value == target && velocity == 0 { return }
    let from = value, v = velocity
    switch transition {
    case .inertia(let p):
      let inertia = p.generator(from: from, velocity: v)
      start(MotionTrack(playback: playback, first: from, last: inertia.target, endsOnGenerator: true) { mirrored in
        mirrored ? p.generator(from: from, velocity: -v) : inertia
      }, target: inertia.target, holdsFirstFrame: holdsFirstFrame)
    case .tween(let durationMs, let ease):
      velocity = 0
      start(MotionTrack(playback: playback, first: from, last: target) { mirrored in
        MotionTweenGenerator(MotionTween(from: mirrored ? target : from, to: mirrored ? from : target, durationMs: durationMs, ease: ease))
      }, target: target, holdsFirstFrame: holdsFirstFrame)
    default:
      let p = transition.springParameters!
      start(MotionTrack(playback: playback, first: from, last: target) { mirrored in
        MotionSpring(mirrored ? p.springOptions(from: target, to: from, velocity: -v) : p.springOptions(from: from, to: target, velocity: v))
      }, target: target, holdsFirstFrame: holdsFirstFrame)
    }
  }

  /// Starts the transition and playback a preset describes.
  public mutating func animate(to target: Double, spec: MotionSpec, holdsFirstFrame: Bool = true) {
    animate(to: target, with: spec.transition, playback: spec.playback, holdsFirstFrame: holdsFirstFrame)
  }

  /// Plays through `keyframes`. A nil keyframe holds the one before it; a nil first keyframe is the
  /// current value (Motion's wildcard keyframes). `times` are offsets 0…1 (evenly spaced if nil);
  /// `eases` has one easing per segment (one easing repeats for all).
  public mutating func animate(
    keyframes: [Double?], times: [Double]? = nil, eases: [MotionEasingFunction] = [MotionEasings.easeInOut],
    durationMs: Double = 800, playback: MotionPlayback = .once, holdsFirstFrame: Bool = true
  ) {
    guard !keyframes.isEmpty else { return }
    var values: [Double] = []
    for (i, k) in keyframes.enumerated() { values.append(k ?? (i == 0 ? value : values[i - 1])) }
    let segmentEases: [MotionEasingFunction?] = eases.count == 1
      ? Array(repeating: eases[0], count: max(0, values.count - 1))
      : eases
    velocity = 0
    start(MotionTrack(playback: playback, first: values[0], last: values[values.count - 1]) { mirrored in
      // Motion's mirror swaps the keyframes but keeps their times and easings.
      MotionKeyframes(mirrored ? values.reversed() : values, times: times, eases: segmentEases, durationMs: durationMs)
    }, target: values[values.count - 1], holdsFirstFrame: holdsFirstFrame)
  }

  /// Plays any track, such as one from a `MotionSequence`. Its first value should be this value.
  public mutating func play(_ track: MotionTrack, holdsFirstFrame: Bool = true) {
    start(track, target: track.final, holdsFirstFrame: holdsFirstFrame)
  }

  private mutating func start(_ track: MotionTrack, target: Double, holdsFirstFrame: Bool) {
    self.track = track
    self.target = target
    elapsed = 0
    isAnimating = true
    isStarting = holdsFirstFrame
  }

  /// Advances by `dtMs` and returns whether the value is still animating.
  @discardableResult
  public mutating func advance(dtMs: Double) -> Bool {
    guard isAnimating, let track else { return false }
    if isStarting {
      isStarting = false
      return true
    }
    elapsed += dtMs
    let previous = value
    let state = track.sample(elapsed)
    value = state.value
    if state.done {
      velocity = 0
      isAnimating = false
      target = value
      self.track = nil
    } else if let v = track.analyticVelocity(at: elapsed) {
      velocity = v
    } else {
      velocity = dtMs > 0 ? (value - previous) / dtMs * 1000 : 0
    }
    return isAnimating
  }
}
