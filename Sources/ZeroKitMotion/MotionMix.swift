import CoreGraphics
import Foundation

// Motion's value utilities (`motion-utils` clamp/progress/wrap, `motion-dom` mix and interpolate).

public func motionClamp(_ min: Double, _ max: Double, _ v: Double) -> Double {
  v > max ? max : v < min ? min : v
}

/// Where `value` sits between `from` and `to`, unclamped (0 at `from`, 1 at `to`). A zero range gives 1.
public func motionProgress(_ from: Double, _ to: Double, _ value: Double) -> Double {
  let range = to - from
  return range != 0 ? (value - from) / range : 1
}

/// `v` wrapped into `min ..< max`.
public func motionWrap(_ min: Double, _ max: Double, _ v: Double) -> Double {
  let size = max - min
  return ((v - min).truncatingRemainder(dividingBy: size) + size).truncatingRemainder(dividingBy: size) + min
}

public func motionMix(_ from: Double, _ to: Double, _ progress: Double) -> Double {
  from + (to - from) * progress
}

// MARK: Mixable values

/// A value that can be blended between two others: what keyframes, `MotionMixed` and
/// `MotionInterpolator` animate. `progress` may leave 0…1 (an overshooting ease or spring).
public protocol MotionMixable {
  static func motionMix(_ from: Self, _ to: Self, _ progress: Double) -> Self
}

extension Double: MotionMixable {
  public static func motionMix(_ from: Double, _ to: Double, _ p: Double) -> Double { from + (to - from) * p }
}

extension Float: MotionMixable {
  public static func motionMix(_ from: Float, _ to: Float, _ p: Double) -> Float { from + (to - from) * Float(p) }
}

extension CGFloat: MotionMixable {
  public static func motionMix(_ from: CGFloat, _ to: CGFloat, _ p: Double) -> CGFloat { from + (to - from) * CGFloat(p) }
}

extension CGPoint: MotionMixable {
  public static func motionMix(_ a: CGPoint, _ b: CGPoint, _ p: Double) -> CGPoint {
    CGPoint(x: .motionMix(a.x, b.x, p), y: .motionMix(a.y, b.y, p))
  }
}

extension CGSize: MotionMixable {
  public static func motionMix(_ a: CGSize, _ b: CGSize, _ p: Double) -> CGSize {
    CGSize(width: .motionMix(a.width, b.width, p), height: .motionMix(a.height, b.height, p))
  }
}

extension CGRect: MotionMixable {
  public static func motionMix(_ a: CGRect, _ b: CGRect, _ p: Double) -> CGRect {
    CGRect(origin: .motionMix(a.origin, b.origin, p), size: .motionMix(a.size, b.size, p))
  }
}

extension SIMD2: MotionMixable where Scalar: BinaryFloatingPoint {
  public static func motionMix(_ a: Self, _ b: Self, _ p: Double) -> Self { a + (b - a) * Scalar(p) }
}

extension SIMD3: MotionMixable where Scalar: BinaryFloatingPoint {
  public static func motionMix(_ a: Self, _ b: Self, _ p: Double) -> Self { a + (b - a) * Scalar(p) }
}

extension SIMD4: MotionMixable where Scalar: BinaryFloatingPoint {
  public static func motionMix(_ a: Self, _ b: Self, _ p: Double) -> Self { a + (b - a) * Scalar(p) }
}

// MARK: Colour

/// A colour as Motion blends one (`utils/mix/color.mjs`): channels 0…1, sRGB-encoded. Red, green
/// and blue mix as the square root of the mixed squares, a cheap stand-in for blending in linear
/// light that keeps the midpoint from going muddy; alpha mixes straight.
public struct MotionRGBA: Hashable, Sendable, Codable, MotionMixable {
  public var red: Double
  public var green: Double
  public var blue: Double
  public var alpha: Double

  public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
    self.red = red
    self.green = green
    self.blue = blue
    self.alpha = alpha
  }

  /// `0xRRGGBB` with a separate alpha.
  public init(hex: UInt32, alpha: Double = 1) {
    self.init(
      red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255,
      alpha: alpha
    )
  }

  public static func motionMix(_ a: MotionRGBA, _ b: MotionRGBA, _ p: Double) -> MotionRGBA {
    MotionRGBA(
      red: mixLinearChannel(a.red, b.red, p), green: mixLinearChannel(a.green, b.green, p),
      blue: mixLinearChannel(a.blue, b.blue, p), alpha: a.alpha + (b.alpha - a.alpha) * p
    )
  }

  /// Motion's `mixLinearColor`: scale-free, so 0…1 channels give Motion's 0…255 result / 255.
  public static func mixLinearChannel(_ from: Double, _ to: Double, _ v: Double) -> Double {
    let fromExpo = from * from
    let expo = v * (to * to - fromExpo) + fromExpo
    return expo < 0 ? 0 : expo.squareRoot()
  }
}

// MARK: Interpolate

/// Motion's `interpolate` (`utils/interpolate.mjs`): maps an input range onto an output range of any
/// mixable value. `input` runs either way; with `clamp`, inputs outside it hold the end values. Each
/// segment between two outputs can have its own easing; a missing one is linear.
///
///     let fade = MotionInterpolator([0, 100, 200], [0.0, 1, 0])
///     fade(50)  // 0.5
public struct MotionInterpolator<Value: MotionMixable> {
  private enum Form { case constant(Value), ranges }
  private let form: Form
  private let input: [Double]
  private let output: [Value]
  private let eases: [MotionEasingFunction?]
  private let clamps: Bool
  private let isZeroDeltaRange: Bool

  /// One easing for every segment.
  public init(_ input: [Double], _ output: [Value], clamp: Bool = true, ease: MotionEasingFunction?) {
    self.init(input, output, clamp: clamp, eases: Array(repeating: ease, count: max(0, output.count - 1)))
  }

  /// An easing per segment (`eases[i]` runs from `output[i]` to `output[i + 1]`).
  public init(_ input: [Double], _ output: [Value], clamp: Bool = true, eases: [MotionEasingFunction?] = []) {
    precondition(input.count == output.count && !input.isEmpty, "Both input and output ranges must be the same length")
    clamps = clamp
    isZeroDeltaRange = input.count > 1 && input[0] == input[1]
    if input.count == 1 {
      form = .constant(output[0])
    } else {
      form = .ranges
    }
    // Input running highest to lowest: reverse both.
    if input.count > 1 && input[0] > input[input.count - 1] {
      self.input = input.reversed()
      self.output = output.reversed()
    } else {
      self.input = input
      self.output = output
    }
    self.eases = (0..<max(0, output.count - 1)).map { $0 < eases.count ? eases[$0] : nil }
  }

  public func callAsFunction(_ v: Double) -> Value {
    if case .constant(let value) = form { return value }
    return interpolate(clamps ? motionClamp(input[0], input[input.count - 1], v) : v)
  }

  private func interpolate(_ v: Double) -> Value {
    if isZeroDeltaRange && v < input[0] { return output[0] }
    var i = 0
    if output.count - 1 > 1 {
      while i < input.count - 2 {
        if v < input[i + 1] { break }
        i += 1
      }
    }
    var p = motionProgress(input[i], input[i + 1], v)
    if let ease = eases[i] { p = ease(p) }
    return Value.motionMix(output[i], output[i + 1], p)
  }
}
