import simd

/// One colour or ink strength a story draws with.
enum StoryPaint {
  /// A colour, opening into its sliders.
  case color(ColorToken)
  /// How strongly the ink (or white) shows, 0 to 1.
  case strength(Token)

  /// The name it's stored by.
  var name: String {
    switch self {
    case .color(let c): c.name
    case .strength(let t): t.name
    }
  }

  var label: String {
    switch self {
    case .color(let c): c.label
    case .strength(let t): t.label
    }
  }

  var help: String {
    switch self {
    case .color(let c): c.help
    case .strength(let t): t.help
    }
  }

  /// What it looks like: the colour, or the ink (or white) at its strength.
  @MainActor
  var swatch: SIMD4<Float> {
    switch self {
    case .color(let c): c.value
    case .strength(let t):
      AppTokens.Palette.whites.contains(t) ? Theme.white(t) : Theme.ink(Float(t.value))
    }
  }

  var tokens: [Token] {
    switch self {
    case .color(let c): c.parts
    case .strength(let t): [t]
    }
  }
}
