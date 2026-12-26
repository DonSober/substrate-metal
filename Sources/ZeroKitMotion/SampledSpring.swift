import Foundation

/// A spring turned into a CSS `linear()` easing and the time it takes to settle, as the web's
/// letter morph does it (`letter-morph.ts` `springEasing`): the spring's analytic curve from 0
/// to 1, sampled at 32 to 100 evenly spaced points (rounded to 4 places) and played back as a
/// piecewise-linear curve over `durationMs`.
public struct SampledSpring: Sendable {
  public let durationMs: Double
  private let points: [Double]

  private static let precision = 0.001
  private static let holdMs = 100.0
  private static let limitMs = 10_000.0

  public init(stiffness: Double, damping: Double, mass: Double) {
    // No stiffness or no mass is no spring: the curve would be all NaN, over no time. It arrives at once instead.
    guard stiffness > 0, mass > 0, damping >= 0, stiffness.isFinite, mass.isFinite, damping.isFinite else {
      points = [0, 1]
      durationMs = 1
      return
    }
    let omega = (stiffness / mass).squareRoot()
    let zeta = damping / (2 * (stiffness * mass).squareRoot())
    var settledFor = 0.0
    var duration = Self.limitMs
    var ms = 0.0
    while ms < Self.limitMs {
      let off = abs(Self.at(ms / 1000, omega, zeta) - 1)
      settledFor = off > Self.precision ? 0 : settledFor + 1
      if settledFor > Self.holdMs {
        duration = ms - Self.holdMs
        break
      }
      ms += 1
    }
    let count = min(100, max(32, Int((duration / 15).rounded())))
    points = (0..<count).map { i in
      let at = i == count - 1 ? 1 : Self.at(Double(i) / Double(count - 1) * duration / 1000, omega, zeta)
      return (at * 10_000).rounded() / 10_000
    }
    durationMs = duration
  }

  /// The curve of any preset, 0 to 1: a spring given by stiffness and damping as above, one given
  /// by its duration from Motion's own generator, and a tween by its ease.
  public init(_ spec: MotionSpec) {
    switch spec.kind {
    case .spring(let p):
      if let stiffness = p.stiffness, let damping = p.damping {
        self.init(stiffness: stiffness, damping: damping, mass: p.mass ?? 1)
        return
      }
      let spring = MotionSpring(p.springOptions(from: 0, to: 1, velocity: 0))
      var duration = 0.0
      while duration < Self.limitMs, !spring.next(duration).done { duration += 1 }
      self.init(durationMs: max(1, duration)) { spring.next($0 * duration).value }
    case .tween(let duration, let ease):
      self.init(durationMs: max(1, duration), ease.function)
    case .inertia, .instant:
      self.init(durationMs: 1) { $0 }
    }
  }

  private init(durationMs: Double, _ curve: (Double) -> Double) {
    let count = 100
    points = (0..<count).map { $0 == count - 1 ? 1 : curve(Double($0) / Double(count - 1)) }
    self.durationMs = durationMs
  }

  /// Where a spring released from 0 is at `t` seconds (it ends at 1).
  static func at(_ t: Double, _ omega: Double, _ zeta: Double) -> Double {
    if zeta < 1 {
      let wd = omega * (1 - zeta * zeta).squareRoot()
      return 1 - exp(-zeta * omega * t) * (cos(wd * t) + zeta * omega / wd * sin(wd * t))
    }
    if zeta == 1 { return 1 - exp(-omega * t) * (1 + omega * t) }
    let root = (zeta * zeta - 1).squareRoot()
    let r1 = -omega * (zeta + root), r2 = -omega * (zeta - root)
    let c2 = -r1 / (r2 - r1)
    return 1 - (1 - c2) * exp(r1 * t) - c2 * exp(r2 * t)
  }

  /// The eased value at progress `p` (0 … 1), as CSS `linear()` interpolates its stops.
  public func ease(_ p: Double) -> Double {
    guard p > 0 else { return points.first ?? 0 }
    guard p < 1 else { return points.last ?? 1 }
    let x = p * Double(points.count - 1)
    let i = Int(x)
    return points[i] + (points[i + 1] - points[i]) * (x - Double(i))
  }
}
