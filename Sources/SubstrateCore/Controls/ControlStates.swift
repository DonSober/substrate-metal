import SubstrateMotion
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// What state each control is in, for the scenes to draw it by. A scene asks before it renders the
/// control's part, since the glass several of them share is drawn first.
///
/// The page has one and each story its own, which its panel can hold in a state.
@MainActor
final class ControlStates {
  private let ui: ZeroKitRenderer
  /// The state every control of a style is kept in, by the style's id: the panel's State picker.
  var held: [String: PartPhase] = [:]
  /// The one control a transition's run has the pointer on.
  private var pointed: (ref: PartRef, phase: PartPhase)?

  init(ui: ZeroKitRenderer) { self.ui = ui }

  /// `hover`: how far into its hover the control is where something of the page's own moves that, as a
  /// menu's highlight does.
  func state(_ style: StateStyle, _ ref: PartRef, isOn: Bool = false, isDisabled: Bool = false, hover: Float? = nil) -> PartState {
    let phase = held[style.id] ?? (pointed?.ref == ref ? pointed?.phase : nil)
    ui.hold(phase, on: ref)
    var state = ui.state(of: ref, isOn: isOn, isDisabled: isDisabled)
    if let hover, phase == nil { state.hover = hover }
    return state
  }

  /// Puts a stand-in pointer on a control, off the last one.
  func point(at ref: PartRef?, _ phase: PartPhase = .hover) {
    if let old = pointed?.ref { ui.hold(nil, on: old) }
    pointed = ref.map { ($0, phase) }
    if let ref { ui.hold(phase, on: ref) }
  }
}

/// A control's hover or press on the app's own transition.
private struct FadeAnimation: PartAnimation {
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

/// Focus is there at once: whoever pressed Tab is looking for it.
private struct AtOnce: PartAnimation {
  var value: Double
  mutating func animate(to target: Double) { value = target }
  mutating func snap(to target: Double) { value = target }
  mutating func advance(by seconds: Double) -> Bool { false }
}

extension ZeroKitRenderer {
  /// Moves its parts on the app's transitions.
  func usesAppMotion() {
    animation = { amount, value in
      switch amount {
      case .hover: FadeAnimation(value, AppMotion.hoverFade)
      case .press: FadeAnimation(value, AppMotion.pressFade)
      case .focus: AtOnce(value: value)
      }
    }
  }
}
