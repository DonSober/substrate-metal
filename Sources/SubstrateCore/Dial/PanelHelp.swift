/// What the rows of a transition's editor do, by id: shown while H is held, and read by VoiceOver.
@MainActor
enum PanelHelp {
  static func motion(_ id: String) -> String? { motion[id] }

  private static let motion: [String: String] = [
    "mo.type": "Easing: a curve over a set time.\nTime: a spring set by duration and bounce.\nPhysics: a spring set by stiffness, damping and mass.",
    "mo.curve": "Progress over time. Drag the two handles to reshape the curve.",
    "mo.ease": "The curve's four control points, or its name.",
    "mo.easeName": "Sets the curve to a common shape.",
    "mo.duration": "How long the transition takes.",
    "mo.visualDuration": "How long the spring takes to look finished. Any bounce comes after.",
    "mo.bounce": "How much the spring overshoots. 0 doesn't.",
    "mo.stiffness": "How hard the spring pulls. Higher is faster.",
    "mo.damping": "How strongly the spring is slowed. Lower bounces longer.",
    "mo.mass": "How heavy the moving thing is. Higher is slower to start and stop.",
    "mo.delay": "The wait before it starts.",
    "mo.repeat": "How many extra times it plays. ∞ never stops.",
    "mo.repeatType": "Loop: starts over each time.\nReverse: plays back to the start, the easing reversed too.\nMirror: plays back to the start on the same easing.",
    "mo.repeatDelay": "The wait between repeats.",
  ]
}
