/// The few ways things move, each named by what it's for. Every other transition `follows` one, so tuning a token
/// moves all that do the same job, and an interface feels like one thing.
///
///     static let menuMorph = MotionPreset("menu.morph", group: "Menus", label: "Morph", follows: MotionToken.morph)
///
/// Pick by the job, not by which number is closest. What leaves is quicker than what comes in.
public enum MotionToken {
  /// Answering a press.
  public static let press = token("press", "Press", .tween(90, .easeOut))
  /// Colour, ink and highlights coming and going, with nothing changing place.
  public static let fade = token("fade", "Fade", .tween(150, .easeOut))
  /// A highlight or a handle going from one thing to the next.
  public static let follow = token("follow", "Follow", .spring(visualDuration: 0.2))
  /// One shape becoming another: a button its menu, a bar a wider one.
  public static let morph = token("morph", "Morph", .spring(visualDuration: 0.32))
  /// Something new arriving.
  public static let enter = token("enter", "Enter", .spring(visualDuration: 0.25))
  /// Something leaving.
  public static let exit = token("exit", "Exit", .tween(150, .easeIn))
  /// Layout and scrolling coming to rest: sections folding, columns fitting.
  public static let settle = token("settle", "Settle", .spring(visualDuration: 0.4))
  /// A small thing that wants noticing, with a little bounce.
  public static let pop = token("pop", "Pop", .spring(visualDuration: 0.18, bounce: 0.25))

  public static let all = [press, fade, follow, morph, enter, exit, settle, pop]

  /// The token a transition follows, whether or not it has a value of its own just now.
  public static func followed(by preset: MotionPreset) -> MotionPreset? { all.first { $0.name == preset.follows } }

  private static func token(_ name: String, _ label: String, _ spec: MotionSpec) -> MotionPreset {
    MotionPreset("motion.\(name)", group: "Tokens", label: label, spec)
  }
}
