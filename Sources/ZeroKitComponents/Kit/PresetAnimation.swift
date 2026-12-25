import ZeroKitMotion
import ZeroKitUI
import ZeroKitUIAdapter

/// A part's hover, press or focus on a named transition.
private struct PresetAnimation: PartAnimation {
  private var motion: MotionValue
  private let preset: MotionPreset

  init(_ value: Double, _ preset: MotionPreset) {
    motion = MotionValue(value)
    self.preset = preset
  }

  var value: Double { motion.value }
  mutating func animate(to target: Double) { motion.animate(to: target, spec: preset.spec) }
  mutating func snap(to target: Double) { motion.snap(to: target) }
  mutating func advance(by seconds: Double) -> Bool { motion.advance(dtMs: seconds * 1000) }
}

private struct AtOnce: PartAnimation {
  var value: Double
  mutating func animate(to target: Double) { value = target }
  mutating func snap(to target: Double) { value = target }
  mutating func advance(by seconds: Double) -> Bool { false }
}

extension ZeroKitRenderer {
  /// Moves its parts' hover, press and focus on named transitions, the shared ones unless you say. Call it before the first
  /// frame; a `Kit` does, if nothing has. `focus` nil: it's there at once.
  public func animates(hover: MotionPreset = MotionToken.fade, press: MotionPreset = MotionToken.press, focus: MotionPreset? = MotionToken.fade) {
    animation = { amount, value in
      switch amount {
      case .hover: PresetAnimation(value, hover)
      case .press: PresetAnimation(value, press)
      case .focus: if let focus { PresetAnimation(value, focus) } else { AtOnce(value: value) }
      }
    }
  }
}

extension Presence.Durations {
  /// As long as two transitions take, for a popup that only fades.
  public init(_ enter: MotionPreset, _ exit: MotionPreset) { self.init(enter: enter.spec.seconds, exit: exit.spec.seconds) }
}
