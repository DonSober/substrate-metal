import Foundation

/// Motion's keyframes generator (`animation/generators/keyframes.mjs`): values at offsets 0…1 of
/// `durationMs` (evenly spaced by default), with an easing per segment (`easeInOut` by default).
public final class MotionKeyframes: MotionGenerator {
  public let values: [Double]
  public let durationMs: Double
  private let interpolator: MotionInterpolator<Double>

  /// One easing for every segment.
  public convenience init(_ values: [Double], times: [Double]? = nil, ease: @escaping MotionEasingFunction = MotionEasings.easeInOut, durationMs: Double = 300) {
    self.init(values, times: times, eases: Array(repeating: ease, count: max(0, values.count - 1)), durationMs: durationMs)
  }

  /// An easing per segment; a missing one is linear, as in Motion.
  public init(_ values: [Double], times: [Double]? = nil, eases: [MotionEasingFunction?], durationMs: Double = 300) {
    precondition(!values.isEmpty, "Keyframes need at least one value")
    self.values = values
    self.durationMs = durationMs
    let offsets = times.flatMap { $0.count == values.count ? $0 : nil } ?? Self.defaultOffsets(values.count)
    interpolator = MotionInterpolator(offsets.map { $0 * durationMs }, values, eases: eases)
  }

  /// Motion's `defaultOffset`: evenly spaced from 0 to 1.
  public static func defaultOffsets(_ count: Int) -> [Double] {
    guard count > 1 else { return [0] }
    return (0..<count).map { Double($0) / Double(count - 1) }
  }

  public func next(_ t: Double) -> MotionState {
    MotionState(done: t >= durationMs, value: interpolator(t))
  }

  public var calculatedDuration: Double? { durationMs }
}

/// One animation as Motion plays it (`animation/track.mjs`): a generator behind a delay, repeated
/// as `playback` says. `sample(t)` is a pure function of the time since it was started.
public final class MotionTrack {
  public let playback: MotionPlayback
  /// The value it holds during the delay: the first keyframe.
  public let first: Double
  /// Where it ends: the last keyframe, or the first after an odd number of reverse / mirror repeats.
  public let final: Double
  private let generator: any MotionGenerator
  private let mirrored: (any MotionGenerator)?
  /// Inertia ends wherever it stops, not on a keyframe.
  private let endsOnGenerator: Bool
  private let resolvedDuration: Double
  private let totalDuration: Double
  private let hasFiniteDuration: Bool

  /// `make(false)` builds the generator; `make(true)` its mirror image (keyframes swapped,
  /// velocity negated), needed only for `.mirror` repeats.
  public init(
    playback: MotionPlayback = .once, first: Double, last: Double, endsOnGenerator: Bool = false,
    make: (_ mirrored: Bool) -> any MotionGenerator
  ) {
    self.playback = playback
    self.first = first
    self.endsOnGenerator = endsOnGenerator
    generator = make(false)
    let repeats = playback.repeatCount > 0
    mirrored = repeats && playback.repeatType == .mirror ? make(true) : nil
    // Endless repeats never end, so they keep the last (Motion's `Infinity % 2` is NaN, falsy).
    let useFirst = repeats && playback.repeatType != .loop && playback.repeatCount != MotionPlayback.forever
      && playback.repeatCount % 2 == 1
    final = useFirst ? first : last
    // Only repeats need the length of one play; a spring's is found by stepping it.
    let calculated = repeats ? (generator.calculatedDuration ?? motionGeneratorDuration(generator)) : (generator.calculatedDuration ?? .infinity)
    hasFiniteDuration = repeats && calculated.isFinite
    resolvedDuration = calculated + playback.repeatDelayMs
    totalDuration = resolvedDuration * (Double(playback.repeatCount) + 1) - playback.repeatDelayMs
  }

  /// Delay, all plays and the pauses between them, ms. Infinite for endless repeats or springs
  /// whose length isn't known until they settle.
  public var durationMs: Double { playback.delayMs + totalDuration }

  /// The state `t` ms after the animation was started, delay included.
  public func sample(_ t: Double) -> MotionState {
    let time = t - playback.delayMs
    if time < 0 { return MotionState(done: false, value: first) }
    var elapsed = time
    var frameGenerator = generator
    if playback.repeatCount > 0 {
      // Through all plays: 2.5 is midway through the third.
      let progress = min(time, totalDuration) / resolvedDuration
      var iteration = progress.rounded(.down)
      var iterationProgress = progress.truncatingRemainder(dividingBy: 1)
      // The end of one play counts as that play, not the start of the next.
      if iterationProgress == 0 && progress >= 1 { iterationProgress = 1 }
      if iterationProgress == 1 { iteration -= 1 }
      iteration = min(iteration, Double(playback.repeatCount) + 1)
      if iteration.truncatingRemainder(dividingBy: 2) != 0 {
        switch playback.repeatType {
        case .reverse:
          iterationProgress = 1 - iterationProgress
          if playback.repeatDelayMs != 0 { iterationProgress -= playback.repeatDelayMs / resolvedDuration }
        case .mirror:
          frameGenerator = mirrored ?? generator
        case .loop:
          break
        }
      }
      elapsed = motionClamp(0, 1, iterationProgress) * resolvedDuration
    }
    var state = frameGenerator.next(elapsed)
    // A repeating track ends on time; a single play ends when its generator settles (for a
    // physical spring, Motion's track runs on to the next 50 ms, by then already at rest).
    let done = hasFiniteDuration ? time >= totalDuration : state.done
    state.done = done
    if done && !endsOnGenerator { state.value = final }
    return state
  }

  /// The generator's exact velocity at `t` (delay included), when it has one and isn't repeating.
  public func analyticVelocity(at t: Double) -> Double? {
    let time = t - playback.delayMs
    guard time > 0, playback.repeatCount == 0 else { return nil }
    return generator.analyticVelocity(at: time)
  }
}
