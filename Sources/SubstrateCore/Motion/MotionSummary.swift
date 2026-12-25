import ZeroKitMotion

// How panels write and draw a transition.

extension MotionPreset {
  /// What it follows, or its own timing.
  var detail: String { isException || follows == nil ? spec.summary : MotionToken.followed(by: self)?.label ?? "" }
}

extension MotionSpec {
  /// In a few characters: "305/35", "0.20s b0.20", "200 ms".
  var summary: String {
    switch kind {
    case .spring(let p):
      if let duration = p.visualDuration { return String(format: "%.2fs b%.2f", duration, p.bounce ?? 0) }
      return "\(Int(p.stiffness ?? 100))/\(Int(p.damping ?? 10))"
    case .tween(let duration, _): return "\(Int(duration)) ms"
    case .inertia: return "inertia"
    case .instant: return "instant"
    }
  }
}

extension MotionEase {
  /// The control points of an easing a bezier can express, Motion's named curves included.
  var bezier: (Double, Double, Double, Double)? {
    switch self {
    case .cubicBezier(let a, let b, let c, let d): (a, b, c, d)
    case .easeIn: (0.42, 0, 1, 1)
    case .easeOut: (0, 0, 0.58, 1)
    case .easeInOut: (0.42, 0, 0.58, 1)
    case .linear: (0, 0, 1, 1)
    default: nil
    }
  }
}

extension MotionSpringParameters {
  /// The spring's way from 0 to 1, sampled across its settling time (at most 4 s).
  var curve: (samples: [Double], durationMs: Double) {
    let spring = MotionSpring(springOptions(from: 0, to: 1, velocity: 0)), settle = motionGeneratorDuration(spring)
    let span = settle.isFinite ? max(100, settle) : 4000, count = 120
    return ((0...count).map { spring.next(span * Double($0) / Double(count)).value }, span)
  }
}
