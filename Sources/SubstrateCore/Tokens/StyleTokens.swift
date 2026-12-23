import CoreGraphics
import Foundation
import simd
import ZeroKitCore

/// A named colour, tuned in OKLCH. It is made of ordinary tokens (`color.ink.l`, `.c`, `.h`, and
/// `.alpha` when it has one), so it saves, resets and undoes as any other value does. While every
/// part is at its fallback it is exactly `fallback`, never a round trip through OKLCH.
public struct ColorToken: Sendable {
  public let name: String
  public let label: String
  public let l: Token
  public let c: Token
  public let h: Token
  public let alpha: Token?
  public let fallback: SIMD4<Float>
  public let help: String

  /// `exact`: the fallback's own components, when they were measured rather than written in OKLCH.
  init(_ name: String, _ label: String, _ l: Double, _ c: Double, _ h: Double, alpha: Double? = nil,
       exact: SIMD4<Float>? = nil, help: String) {
    self.name = name
    self.label = label
    self.help = help
    self.l = Token("\(name).l", "Lightness", l, 0...1, step: 0.01, unit: "", help: "How light it is. 0 is black, 1 is white.")
    self.c = Token("\(name).c", "Chroma", c, 0...0.37, step: 0.005, unit: "",
                   help: "How vivid it is. 0 is grey. Past what the display can show, it stops changing.")
    self.h = Token("\(name).h", "Hue", h, 0...360, unit: "°", help: "Its hue, in degrees. It shows once chroma is above 0.")
    self.alpha = alpha.map {
      Token("\(name).alpha", "Opacity", $0, 0...1, step: 0.01, unit: "", help: "How solid it is.")
    }
    fallback = exact ?? DisplayColor.oklch(l, c, h, alpha: Float(alpha ?? 1))
  }

  public var parts: [Token] { [l, c, h] + (alpha.map { [$0] } ?? []) }
  public var value: SIMD4<Float> { TokenLibrary.shared.color(self) }
}

/// A named text style: weight, size and letter spacing, each an ordinary token.
public struct TextToken: Sendable {
  public let name: String
  public let label: String
  public let weight: Token
  public let size: Token
  public let tracking: Token
  public let fallback: TextStyle
  public let help: String

  /// The weights Geist is drawn at, as CSS numbers.
  static let weights: [(number: Double, role: FontRole)] = [
    (400, .regular), (450, .book), (500, .medium), (600, .semibold), (700, .bold),
  ]

  init(_ name: String, _ label: String, _ fallback: TextStyle, help: String) {
    self.name = name
    self.label = label
    self.fallback = fallback
    self.help = help
    let number = Self.weights.first { $0.role == fallback.role }?.number ?? 500
    weight = Token("\(name).weight", "Weight", number, 400...700, step: 50, unit: "", choices: Self.weights.map(\.number),
                   help: "How heavy the letters are.")
    size = Token("\(name).size", "Size", Double(fallback.size), 7...28, step: 0.5, help: "The text's size.")
    tracking = Token("\(name).tracking", "Tracking", Double(fallback.features.trackingPt), -0.5...1.5, step: 0.01,
                     help: "The extra space after each letter.")
  }

  public var parts: [Token] { [weight, size, tracking] }
  /// "500  13 pt".
  var summary: String { String(format: "%.0f  %g pt", weight.value, size.value) }
  public var value: TextStyle { TokenLibrary.shared.style(self) }

  static func role(weight: Double) -> FontRole {
    weights.min { abs($0.number - weight) < abs($1.number - weight) }!.role
  }
}

/// An ink a text or an icon can be drawn in: full ink, or one of the strengths.
public struct InkChoice: Sendable {
  public let token: String
  public let label: String
  let strength: Token?
}

/// The ink one piece of text or an icon is drawn in. Which strength it takes is stored by name, so
/// tuning that strength later still reaches it.
public struct InkUse: Hashable, Sendable {
  public let name: String
  public let label: String
  public let fallback: String
  public let help: String

  /// The strength picked, by its token's name. A name no longer known is the default.
  public var picked: String {
    guard let name = TokenLibrary.shared.use(self.name),
          AppTokens.Inks.choices.contains(where: { $0.token == name }) else { return fallback }
    return name
  }

  /// How strongly it shows, 0 to 1.
  public var alpha: Float {
    let picked = picked
    return Float(AppTokens.Inks.choices.first { $0.token == picked }?.strength?.value ?? 1)
  }
  public var color: SIMD4<Float> { Theme.ink(alpha) }
  /// `alpha`, and `step` more by `hover` (0 to 1), as an icon darkens under the pointer.
  func alpha(hover: Float, by step: Token) -> Float { min(1, alpha + Float(step.value) * hover) }
}

/// One colour or ink strength a story draws with.
enum Paint {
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
