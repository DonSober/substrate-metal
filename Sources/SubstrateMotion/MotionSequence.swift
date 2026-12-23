import Foundation

/// A timeline of animations over named values, as Motion's `animate(sequence)` builds one
/// (`framer-motion`, `animation/sequence/create.mjs`, ported line for line; times in ms).
///
/// Each step animates one or more keys, by default after the previous step ends. `at` moves a step:
/// to a time, to an offset from the previous step's end, alongside the previous step, or to a label.
/// The whole timeline resolves up front into one keyframe track per key, so sampling it is pure.
///
///     let seq = MotionSequence<String>([
///       .animate(["panel"], [0, 1], durationMs: 200),
///       .animate(["row0", "row1", "row2"], [0, 1], stagger: MotionStagger(eachMs: 40), at: .withPrevious(80)),
///     ])
///     seq.track(for: "row1", from: 0)  // a MotionTrack to play on a MotionValue
public struct MotionSequence<Key: Hashable> {
  /// Where a step starts.
  public enum Position: Hashable, Sendable {
    /// Ms from the start of the enclosing sequence.
    case at(Double)
    /// Ms after the previous step ends (negative overlaps it). Motion's `"+0.2"` / `"-0.2"`.
    case offset(Double)
    /// Ms after the previous step starts. Motion's `"<"` / `"<0.2"`.
    case withPrevious(Double = 0)
    /// Ms after a label. Motion's `"name"` / `"name+0.2"`. An unknown label is "after the previous step".
    case label(String, Double = 0)
  }

  /// One animation step's options (Motion's segment transition), times in ms.
  public struct Segment {
    public var keys: [Key]
    /// A nil keyframe holds the one before it; a single keyframe animates from wherever the key is.
    public var keyframes: [Double?]
    public var durationMs: Double?
    /// One easing, or one per segment between keyframes (wrapping). Defaults to the sequence's.
    public var ease: [MotionEase]?
    /// Offsets 0…1 of each keyframe.
    public var times: [Double]?
    public var delayMs: Double
    /// Delays each key by its place among `keys` (replaces `delayMs`).
    public var stagger: MotionStagger?
    /// Plays as a spring (two keyframes at most), turned into an easing over the time it takes.
    public var spring: MotionSpringParameters?
    /// At most 19 repeats; repeating forever belongs on the whole sequence's track.
    public var repeatCount: Int
    public var repeatType: MotionRepeatType
    public var repeatDelayMs: Double
    public var at: Position?

    public init(
      _ keys: [Key], _ keyframes: [Double?], durationMs: Double? = nil, ease: [MotionEase]? = nil, times: [Double]? = nil,
      delayMs: Double = 0, stagger: MotionStagger? = nil, spring: MotionSpringParameters? = nil, repeatCount: Int = 0,
      repeatType: MotionRepeatType = .loop, repeatDelayMs: Double = 0, at: Position? = nil
    ) {
      self.keys = keys
      self.keyframes = keyframes
      self.durationMs = durationMs
      self.ease = ease
      self.times = times
      self.delayMs = delayMs
      self.stagger = stagger
      self.spring = spring
      self.repeatCount = repeatCount
      self.repeatType = repeatType
      self.repeatDelayMs = repeatDelayMs
      self.at = at
    }
  }

  public indirect enum Step {
    /// Marks the current time (the end of the previous step).
    case label(String)
    /// Marks a time without moving the timeline.
    case labelAt(String, Position)
    case segment(Segment)
    /// A nested sequence: positions inside it count from its start, and the next step follows its end.
    case group([Step], at: Position?)

    public static func animate(
      _ keys: [Key], _ keyframes: [Double?], durationMs: Double? = nil, ease: MotionEase? = nil, delayMs: Double = 0,
      stagger: MotionStagger? = nil, spring: MotionSpringParameters? = nil, at: Position? = nil
    ) -> Step {
      .segment(Segment(keys, keyframes, durationMs: durationMs, ease: ease.map { [$0] }, delayMs: delayMs, stagger: stagger, spring: spring, at: at))
    }
  }

  /// A key's resolved track: keyframes (nil = hold the previous; a nil first is the current value),
  /// their offsets 0…1 of `durationMs`, and an easing per segment.
  public struct KeyTrack {
    public let keyframes: [Double?]
    public let times: [Double]
    public let eases: [MotionEasingFunction]
  }

  /// The whole timeline, ms.
  public let durationMs: Double
  /// Every label's time, ms.
  public let labels: [String: Double]
  public let tracks: [Key: KeyTrack]
  /// Keys in the order they first appear.
  public let keys: [Key]

  public init(
    _ steps: [Step], defaultDurationMs: Double = 300, defaultEase: MotionEase = .easeOut,
    defaultSpring: MotionSpringParameters? = nil
  ) {
    var builder = Builder(defaultDurationMs: defaultDurationMs, defaultEase: defaultEase, defaultSpring: defaultSpring)
    _ = builder.resolve(steps, base: 0)
    durationMs = builder.totalDuration
    labels = builder.labels
    keys = builder.order
    var tracks: [Key: KeyTrack] = [:]
    for key in builder.order {
      tracks[key] = builder.finish(builder.sequences[key]!, total: builder.totalDuration)
    }
    self.tracks = tracks
  }

  /// The key's keyframes as a generator over the whole timeline, starting from `current`.
  public func generator(for key: Key, from current: Double) -> MotionKeyframes? {
    guard let track = tracks[key] else { return nil }
    var values: [Double] = []
    for (i, k) in track.keyframes.enumerated() { values.append(k ?? (i == 0 ? current : values[i - 1])) }
    return MotionKeyframes(values, times: track.times, eases: track.eases, durationMs: durationMs)
  }

  /// The key's part of the timeline as a track to play on a `MotionValue`, with the whole
  /// sequence's delay and repeats in `playback`.
  public func track(for key: Key, from current: Double, playback: MotionPlayback = .once) -> MotionTrack? {
    guard let generator = generator(for: key, from: current) else { return nil }
    let values = generator.values
    return MotionTrack(playback: playback, first: values[0], last: values[values.count - 1]) { mirrored in
      mirrored ? MotionKeyframes(values.reversed(), times: tracks[key]!.times, eases: tracks[key]!.eases, durationMs: durationMs) : generator
    }
  }

  /// The key's value `t` ms into the timeline, from `current`.
  public func value(of key: Key, at t: Double, from current: Double) -> Double? {
    generator(for: key, from: current)?.next(t).value
  }

  // MARK: Building

  private enum Easing {
    case named(MotionEase)
    case function(MotionEasingFunction)

    var function: MotionEasingFunction {
      switch self {
      case .named(let e): e.function
      case .function(let f): f
      }
    }
  }

  private struct Entry {
    var value: Double?
    var at: Double
    var easing: Easing
  }

  private struct Builder {
    let defaultDurationMs: Double
    let defaultEase: MotionEase
    let defaultSpring: MotionSpringParameters?
    var sequences: [Key: [Entry]] = [:]
    var order: [Key] = []
    var labels: [String: Double] = [:]
    var prevTime = 0.0
    var currentTime = 0.0
    var totalDuration = 0.0

    static var maxRepeat: Int { 20 }

    init(defaultDurationMs: Double, defaultEase: MotionEase, defaultSpring: MotionSpringParameters?) {
      self.defaultDurationMs = defaultDurationMs
      self.defaultEase = defaultEase
      self.defaultSpring = defaultSpring
    }

    func time(_ position: Position, base: Double) -> Double {
      switch position {
      case .at(let ms): return base + ms
      case .offset(let ms): return max(0, currentTime + ms)
      case .withPrevious(let ms): return ms == 0 ? prevTime : max(0, prevTime + ms)
      case .label(let name, let ms):
        guard let t = labels[name] else { return currentTime }
        return ms == 0 ? t : max(0, t + ms)
      }
    }

    /// Resolves `steps` from `base`; returns when they end.
    mutating func resolve(_ steps: [Step], base: Double) -> Double {
      var sequenceEnd = base
      for step in steps {
        switch step {
        case .label(let name):
          labels[name] = currentTime
        case .labelAt(let name, let at):
          labels[name] = time(at, base: base)
        case .group(let nested, let at):
          let start = at.map { time($0, base: base) } ?? currentTime
          // Afterwards "<" points at its start, and the next step follows its end.
          prevTime = start
          currentTime = start
          currentTime = resolve(nested, base: start)
          prevTime = start
          sequenceEnd = max(sequenceEnd, currentTime)
        case .segment(let segment):
          if let at = segment.at { currentTime = time(at, base: base) }
          var maxDuration = 0.0
          let count = segment.keys.count
          let delays = segment.stagger?.delaysMs(count: count)
          for (index, key) in segment.keys.enumerated() {
            let delay = delays?[index] ?? segment.delayMs
            let length = add(segment, to: key, delay: delay)
            maxDuration = max(maxDuration, delay + length)
          }
          prevTime = currentTime
          currentTime += maxDuration
          sequenceEnd = max(sequenceEnd, currentTime)
        }
      }
      return sequenceEnd
    }

    /// Adds one key's keyframes for `segment`; returns their duration.
    mutating func add(_ segment: Segment, to key: Key, delay: Double) -> Double {
      var keyframes = segment.keyframes
      var times = segment.times ?? MotionKeyframes.defaultOffsets(keyframes.count)
      var ease: [Easing] = (segment.ease ?? [defaultEase]).map { .named($0) }
      var duration = segment.durationMs
      let numKeyframes = keyframes.count
      let spring = segment.spring ?? defaultSpring
      if numKeyframes <= 2, var params = spring {
        // The spring's thresholds are set by the real distance where there is one, else 0…100.
        var absoluteDelta = 100.0
        if numKeyframes == 2, let a = keyframes[0], let b = keyframes[1] { absoluteDelta = abs(b - a) }
        if let duration { params.durationMs = duration }
        let easing = MotionGeneratorEasing(spring: params, scale: absoluteDelta)
        ease = [.function(easing.ease)]
        duration = easing.durationMs
      }
      var length = duration ?? defaultDurationMs
      let startTime = currentTime + delay
      if times.count == 1 && times[0] == 0 { times.append(1) }
      // Fewer offsets than keyframes: spread the rest evenly up to 1 (Motion's `fillOffset`).
      if times.count < keyframes.count {
        let remaining = keyframes.count - times.count
        let lower = times.last ?? 0
        for i in 1...remaining { times.append(motionMix(lower, 1, Double(i) / Double(remaining))) }
      }
      // A lone keyframe animates from wherever the key is.
      if keyframes.count == 1 { keyframes.insert(nil, at: 0) }
      if segment.repeatCount > 0 && segment.repeatCount < Self.maxRepeat {
        let repeatCount = segment.repeatCount
        let repeatDelayUnits = length > 0 ? segment.repeatDelayMs / length : 0
        length = length * Double(repeatCount + 1) + segment.repeatDelayMs * Double(repeatCount)
        let originalKeyframes = keyframes
        let originalTimes = times
        let originalEase = ease
        let isFlipping = segment.repeatType == .reverse || segment.repeatType == .mirror
        let flippedKeyframes = isFlipping ? Array(originalKeyframes.reversed()) : originalKeyframes
        var flippedEases = originalEase
        if segment.repeatType == .reverse {
          // Easing functions (a spring's) play backwards; named easings stay as they are, as in Motion.
          flippedEases = originalEase.reversed().map {
            if case .function(let f) = $0 { return .function(MotionEasings.reverse(f)) }
            return $0
          }
        }
        for repeatIndex in 0..<repeatCount {
          let isFlipped = isFlipping && repeatIndex % 2 == 0
          let iterKeyframes = isFlipped ? flippedKeyframes : originalKeyframes
          let iterEase = isFlipped ? flippedEases : originalEase
          let iterStartOffset = Double(repeatIndex + 1) * (1 + repeatDelayUnits)
          // Holds the last value through the repeat delay.
          if repeatDelayUnits > 0 {
            keyframes.append(keyframes[keyframes.count - 1])
            times.append(iterStartOffset)
            ease.append(.named(.linear))
          }
          keyframes.append(contentsOf: iterKeyframes)
          for keyframeIndex in iterKeyframes.indices {
            times.append(originalTimes[keyframeIndex] + iterStartOffset)
            ease.append(keyframeIndex == 0 ? .named(.linear) : Self.easing(iterEase, keyframeIndex - 1))
          }
        }
        let totalUnits = Double(repeatCount + 1) + Double(repeatCount) * repeatDelayUnits
        times = times.map { $0 / totalUnits }
      }
      let targetTime = startTime + length
      addKeyframes(key, keyframes, ease, times, startTime, targetTime)
      totalDuration = max(targetTime, totalDuration)
      return length
    }

    /// Motion's `getEasingForSegment`: an array wraps.
    static func easing(_ ease: [Easing], _ i: Int) -> Easing {
      ease.count == 1 ? ease[0] : ease[Int(motionWrap(0, Double(ease.count), Double(i)))]
    }

    /// Splices keyframes into the key's track, replacing any between `start` and `end`.
    mutating func addKeyframes(_ key: Key, _ keyframes: [Double?], _ ease: [Easing], _ offsets: [Double], _ start: Double, _ end: Double) {
      if sequences[key] == nil {
        sequences[key] = []
        order.append(key)
      }
      let latest = sequences[key]!.map(\.at).max() ?? -.infinity
      if latest > start { sequences[key]!.removeAll { $0.at > start && $0.at < end } }
      for i in keyframes.indices {
        sequences[key]!.append(Entry(value: keyframes[i], at: motionMix(start, end, offsets[i]), easing: Self.easing(ease, i)))
      }
    }

    /// Sorts a key's entries and turns their times into offsets of the whole timeline.
    func finish(_ entries: [Entry], total: Double) -> KeyTrack {
      // Stable, with a held (nil) keyframe after a value at the same time.
      let sorted = entries.enumerated().sorted { a, b in
        if a.element.at != b.element.at { return a.element.at < b.element.at }
        let an = a.element.value == nil ? 1 : 0, bn = b.element.value == nil ? 1 : 0
        return an != bn ? an < bn : a.offset < b.offset
      }.map(\.element)
      var keyframes = sorted.map(\.value)
      var offsets = sorted.map { motionProgress(0, total, $0.at) }
      var eases = sorted.map(\.easing.function)
      // Starts on its first keyframe and holds its last to the end.
      if offsets.first != 0 {
        offsets.insert(0, at: 0)
        keyframes.insert(keyframes[0], at: 0)
        eases.insert(MotionEasings.easeInOut, at: 0)
      }
      if offsets.last != 1 {
        offsets.append(1)
        keyframes.append(nil)
      }
      return KeyTrack(keyframes: keyframes, times: offsets, eases: eases)
    }
  }
}
