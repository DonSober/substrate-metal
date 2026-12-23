import CoreGraphics
import Foundation

/// A value made of independent numbers (a point, a size, a rect), which Motion animates one
/// number at a time, each with its own velocity, as it does `x` and `y`.
public protocol MotionVectorConvertible: MotionMixable {
  init(motionComponents: [Double])
  var motionComponents: [Double] { get }
}

extension Double: MotionVectorConvertible {
  public init(motionComponents c: [Double]) { self = c[0] }
  public var motionComponents: [Double] { [self] }
}

extension CGFloat: MotionVectorConvertible {
  public init(motionComponents c: [Double]) { self = CGFloat(c[0]) }
  public var motionComponents: [Double] { [Double(self)] }
}

extension CGPoint: MotionVectorConvertible {
  public init(motionComponents c: [Double]) { self.init(x: c[0], y: c[1]) }
  public var motionComponents: [Double] { [x, y] }
}

extension CGSize: MotionVectorConvertible {
  public init(motionComponents c: [Double]) { self.init(width: c[0], height: c[1]) }
  public var motionComponents: [Double] { [width, height] }
}

extension CGRect: MotionVectorConvertible {
  public init(motionComponents c: [Double]) { self.init(x: c[0], y: c[1], width: c[2], height: c[3]) }
  public var motionComponents: [Double] { [origin.x, origin.y, size.width, size.height] }
}

extension SIMD2: MotionVectorConvertible where Scalar: BinaryFloatingPoint {
  public init(motionComponents c: [Double]) { self.init(Scalar(c[0]), Scalar(c[1])) }
  public var motionComponents: [Double] { [Double(x), Double(y)] }
}

extension SIMD3: MotionVectorConvertible where Scalar: BinaryFloatingPoint {
  public init(motionComponents c: [Double]) { self.init(Scalar(c[0]), Scalar(c[1]), Scalar(c[2])) }
  public var motionComponents: [Double] { [Double(x), Double(y), Double(z)] }
}

extension SIMD4: MotionVectorConvertible where Scalar: BinaryFloatingPoint {
  public init(motionComponents c: [Double]) { self.init(Scalar(c[0]), Scalar(c[1]), Scalar(c[2]), Scalar(c[3])) }
  public var motionComponents: [Double] { [Double(x), Double(y), Double(z), Double(w)] }
}

/// A point, size, rect or SIMD vector animated as `MotionValue`s, one per component: each keeps its
/// own velocity, so a frame retargeted mid-flight bends rather than kinks.
public struct MotionVector<Value: MotionVectorConvertible> {
  private var components: [MotionValue]

  public init(_ value: Value) {
    components = value.motionComponents.map { MotionValue($0) }
  }

  public var value: Value { Value(motionComponents: components.map(\.value)) }
  public var target: Value { Value(motionComponents: components.map(\.target)) }
  /// Per component, units per second.
  public var velocity: Value { Value(motionComponents: components.map(\.velocity)) }
  public var isAnimating: Bool { components.contains { $0.isAnimating } }

  public mutating func snap(to value: Value) {
    for (i, c) in value.motionComponents.enumerated() { components[i].snap(to: c) }
  }

  public mutating func stop() {
    for i in components.indices { components[i].stop() }
  }

  public mutating func animate(
    to target: Value, with transition: MotionTransition, playback: MotionPlayback = .once, holdsFirstFrame: Bool = true
  ) {
    for (i, c) in target.motionComponents.enumerated() {
      components[i].animate(to: c, with: transition, playback: playback, holdsFirstFrame: holdsFirstFrame)
    }
  }

  public mutating func animate(to target: Value, spec: MotionSpec, holdsFirstFrame: Bool = true) {
    animate(to: target, with: spec.transition, playback: spec.playback, holdsFirstFrame: holdsFirstFrame)
  }

  /// Plays through `keyframes`; a nil first keyframe is the current value.
  public mutating func animate(
    keyframes: [Value?], times: [Double]? = nil, eases: [MotionEasingFunction] = [MotionEasings.easeInOut],
    durationMs: Double = 800, playback: MotionPlayback = .once, holdsFirstFrame: Bool = true
  ) {
    let split = keyframes.map { $0?.motionComponents }
    for i in components.indices {
      components[i].animate(
        keyframes: split.map { $0?[i] }, times: times, eases: eases, durationMs: durationMs, playback: playback,
        holdsFirstFrame: holdsFirstFrame
      )
    }
  }

  @discardableResult
  public mutating func advance(dtMs: Double) -> Bool {
    var moving = false
    for i in components.indices { moving = components[i].advance(dtMs: dtMs) || moving }
    return moving
  }
}

/// A value that only blends, such as a colour, animated as Motion animates one: a progress from
/// 0 to 100 on the transition, mixed between where it was and where it's going. A retarget
/// mid-flight starts from the colour on screen, without velocity.
public struct MotionMixed<Value: MotionMixable> {
  private enum Path {
    case pair(from: Value, to: Value)
    case keyframes(MotionInterpolator<Value>)
  }

  public private(set) var value: Value
  public private(set) var target: Value
  private var path: Path
  private var progress = MotionValue(100)

  public init(_ value: Value) {
    self.value = value
    target = value
    path = .pair(from: value, to: value)
  }

  public var isAnimating: Bool { progress.isAnimating }

  public mutating func snap(to value: Value) {
    self.value = value
    target = value
    path = .pair(from: value, to: value)
    progress.snap(to: 100)
  }

  public mutating func stop() { snap(to: value) }

  /// Inertia doesn't apply to blended values; it jumps like `.instant`.
  public mutating func animate(
    to target: Value, with transition: MotionTransition, playback: MotionPlayback = .once, holdsFirstFrame: Bool = true
  ) {
    switch transition {
    case .instant, .inertia:
      snap(to: target)
      return
    default:
      break
    }
    path = .pair(from: value, to: target)
    self.target = target
    progress.snap(to: 0)
    progress.animate(to: 100, with: transition, playback: playback, holdsFirstFrame: holdsFirstFrame)
    if !progress.isAnimating { snap(to: target) }
  }

  public mutating func animate(to target: Value, spec: MotionSpec, holdsFirstFrame: Bool = true) {
    animate(to: target, with: spec.transition, playback: spec.playback, holdsFirstFrame: holdsFirstFrame)
  }

  /// Plays through `keyframes`; a nil first keyframe is the current value, a later nil holds the one before.
  public mutating func animate(
    keyframes: [Value?], times: [Double]? = nil, eases: [MotionEasingFunction] = [MotionEasings.easeInOut],
    durationMs: Double = 800, playback: MotionPlayback = .once, holdsFirstFrame: Bool = true
  ) {
    guard !keyframes.isEmpty else { return }
    var values: [Value] = []
    for (i, k) in keyframes.enumerated() { values.append(k ?? (i == 0 ? value : values[i - 1])) }
    let offsets = times.flatMap { $0.count == values.count ? $0 : nil } ?? MotionKeyframes.defaultOffsets(values.count)
    let segmentEases: [MotionEasingFunction?] = eases.count == 1 ? Array(repeating: eases[0], count: max(0, values.count - 1)) : eases
    path = .keyframes(MotionInterpolator(offsets.map { $0 * 100 }, values, eases: segmentEases))
    let useFirst = playback.repeatCount > 0 && playback.repeatType != .loop && playback.repeatCount != MotionPlayback.forever
      && playback.repeatCount % 2 == 1
    target = useFirst ? values[0] : values[values.count - 1]
    progress.snap(to: 0)
    progress.animate(to: 100, with: .tween(durationMs: durationMs, ease: MotionEasings.linear), playback: playback, holdsFirstFrame: holdsFirstFrame)
  }

  @discardableResult
  public mutating func advance(dtMs: Double) -> Bool {
    guard progress.isAnimating else { return false }
    let moving = progress.advance(dtMs: dtMs)
    switch path {
    case .pair(let from, let to): value = Value.motionMix(from, to, progress.value / 100)
    case .keyframes(let interpolate): value = interpolate(progress.value)
    }
    if !moving { value = target }
    return moving
  }
}
