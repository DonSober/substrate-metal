import Foundation

/// Progress in, eased progress out. 0 maps to 0 and 1 to 1; values in between may overshoot.
public typealias MotionEasingFunction = @Sendable (Double) -> Double

/// Motion's named easings and easing modifiers (`motion-utils`, `easing/*.mjs`), ported line for line.
public enum MotionEasings {
  public static let linear: MotionEasingFunction = { $0 }
  public static let easeIn = motionCubicBezier(0.42, 0, 1, 1)
  public static let easeOut = motionCubicBezier(0, 0, 0.58, 1)
  public static let easeInOut = motionCubicBezier(0.42, 0, 0.58, 1)
  public static let circIn: MotionEasingFunction = { 1 - sin(acos($0)) }
  public static let circOut = reverse(circIn)
  public static let circInOut = mirror(circIn)
  public static let backOut = motionCubicBezier(0.33, 1.53, 0.69, 0.99)
  public static let backIn = reverse(backOut)
  public static let backInOut = mirror(backIn)
  /// Pulls back like `backIn`, then shoots out on an exponential.
  public static let anticipate: MotionEasingFunction = { p in
    if p >= 1 { return 1 }
    let p2 = p * 2
    return p2 < 1 ? 0.5 * backIn(p2) : 0.5 * (2 - pow(2, -10 * (p2 - 1)))
  }

  /// Plays an ease forward for the first half and mirrored for the second: `easeIn` → `easeInOut`.
  public static func mirror(_ ease: @escaping MotionEasingFunction) -> MotionEasingFunction {
    { p in p <= 0.5 ? ease(2 * p) / 2 : (2 - ease(2 * (1 - p))) / 2 }
  }

  /// Plays an ease backwards: `easeIn` → `easeOut`.
  public static func reverse(_ ease: @escaping MotionEasingFunction) -> MotionEasingFunction {
    { p in 1 - ease(1 - p) }
  }

  /// `count` equal jumps, as CSS `steps()`: `.end` jumps at the end of each step, `.start` at its start.
  public static func steps(_ count: Int, _ direction: MotionStepDirection = .end) -> MotionEasingFunction {
    let n = Double(count)
    return { progress in
      let p = direction == .end ? min(progress, 0.999) : max(progress, 0.001)
      let expanded = p * n
      let rounded = direction == .end ? floor(expanded) : ceil(expanded)
      return motionClamp(0, 1, rounded / n)
    }
  }
}

public enum MotionStepDirection: String, Hashable, Sendable, Codable { case start, end }

/// An easing as data, so presets can be saved, compared and listed. `function` gives the curve.
public indirect enum MotionEase: Hashable, Sendable, Codable {
  case linear
  case easeIn, easeOut, easeInOut
  case circIn, circOut, circInOut
  case backIn, backOut, backInOut
  case anticipate
  case cubicBezier(Double, Double, Double, Double)
  case steps(Int, MotionStepDirection)
  /// `ease` forward for the first half, mirrored for the second.
  case mirrored(MotionEase)
  /// `ease` played backwards.
  case reversed(MotionEase)

  /// Every named easing Motion accepts as a string, in its order.
  public static let named: [MotionEase] = [
    .linear, .easeIn, .easeInOut, .easeOut, .circIn, .circInOut, .circOut, .backIn, .backInOut, .backOut, .anticipate,
  ]

  /// Motion's name for a named easing (`"easeInOut"`), or nil for the parameterised ones.
  public var name: String? {
    switch self {
    case .linear: "linear"
    case .easeIn: "easeIn"
    case .easeOut: "easeOut"
    case .easeInOut: "easeInOut"
    case .circIn: "circIn"
    case .circOut: "circOut"
    case .circInOut: "circInOut"
    case .backIn: "backIn"
    case .backOut: "backOut"
    case .backInOut: "backInOut"
    case .anticipate: "anticipate"
    case .cubicBezier, .steps, .mirrored, .reversed: nil
    }
  }

  public var function: MotionEasingFunction {
    switch self {
    case .linear: MotionEasings.linear
    case .easeIn: MotionEasings.easeIn
    case .easeOut: MotionEasings.easeOut
    case .easeInOut: MotionEasings.easeInOut
    case .circIn: MotionEasings.circIn
    case .circOut: MotionEasings.circOut
    case .circInOut: MotionEasings.circInOut
    case .backIn: MotionEasings.backIn
    case .backOut: MotionEasings.backOut
    case .backInOut: MotionEasings.backInOut
    case .anticipate: MotionEasings.anticipate
    case .cubicBezier(let x1, let y1, let x2, let y2): motionCubicBezier(x1, y1, x2, y2)
    case .steps(let count, let direction): MotionEasings.steps(count, direction)
    case .mirrored(let ease): MotionEasings.mirror(ease.function)
    case .reversed(let ease): MotionEasings.reverse(ease.function)
    }
  }
}

// MARK: Coding

/// As Motion writes an easing: a name (`"easeOut"`), a bezier (`[0.25, 1, 0.5, 1]`), or for the
/// rest an object (`{"steps": 4, "direction": "end"}`, `{"mirrored": …}`, `{"reversed": …}`).
extension MotionEase {
  private enum Keys: String, CodingKey { case steps, direction, mirrored, reversed }

  public init(from decoder: Decoder) throws {
    if let single = try? decoder.singleValueContainer() {
      if let name = try? single.decode(String.self) {
        guard let ease = MotionEase.named.first(where: { $0.name == name }) else {
          throw DecodingError.dataCorruptedError(in: single, debugDescription: "Unknown easing \(name)")
        }
        self = ease
        return
      }
      if let p = try? single.decode([Double].self) {
        guard p.count == 4 else { throw DecodingError.dataCorruptedError(in: single, debugDescription: "A bezier has four numbers") }
        self = .cubicBezier(p[0], p[1], p[2], p[3])
        return
      }
    }
    let c = try decoder.container(keyedBy: Keys.self)
    if let n = try c.decodeIfPresent(Int.self, forKey: .steps) {
      self = .steps(n, try c.decodeIfPresent(MotionStepDirection.self, forKey: .direction) ?? .end)
    } else if let e = try c.decodeIfPresent(MotionEase.self, forKey: .mirrored) {
      self = .mirrored(e)
    } else {
      self = .reversed(try c.decode(MotionEase.self, forKey: .reversed))
    }
  }

  public func encode(to encoder: Encoder) throws {
    switch self {
    case .cubicBezier(let a, let b, let c, let d):
      var single = encoder.singleValueContainer()
      try single.encode([a, b, c, d])
    case .steps(let n, let direction):
      var c = encoder.container(keyedBy: Keys.self)
      try c.encode(n, forKey: .steps)
      try c.encode(direction, forKey: .direction)
    case .mirrored(let e):
      var c = encoder.container(keyedBy: Keys.self)
      try c.encode(e, forKey: .mirrored)
    case .reversed(let e):
      var c = encoder.container(keyedBy: Keys.self)
      try c.encode(e, forKey: .reversed)
    default:
      var single = encoder.singleValueContainer()
      try single.encode(name!)
    }
  }
}
