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
  public init(_ name: String, _ label: String, _ l: Double, _ c: Double, _ h: Double, alpha: Double? = nil,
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

/// A named text style: its weight and size, each an ordinary token. Its letters are spaced as the font has them.
/// `body.tabular` and `body.strong` are the same style, with figures of one width or heavier.
public struct TextToken: Sendable {
  public let name: String
  public let label: String
  public let weight: Token
  public let size: Token
  public private(set) var fallback: TextStyle
  public let help: String
  /// Heavier than its own weight.
  public private(set) var isStrong = false

  /// The weights Geist is drawn at, as CSS numbers.
  public static let weights: [(number: Double, role: FontRole)] = [
    (400, .regular), (450, .book), (500, .medium), (600, .semibold), (700, .bold),
  ]

  public init(_ name: String, _ label: String, _ fallback: TextStyle, help: String) {
    self.name = name
    self.label = label
    self.fallback = fallback
    self.help = help
    let number = Self.weights.first { $0.role == fallback.role }?.number ?? 500
    weight = Token("\(name).weight", "Weight", number, 400...700, step: 50, unit: "", choices: Self.weights.map(\.number),
                   help: "How heavy the letters are.")
    size = Token("\(name).size", "Size", Double(fallback.size), 7...28, step: 0.5, help: "The text's size.")
  }

  /// With figures all one width, for amounts and dates that change in place.
  public var tabular: TextToken {
    var token = self
    token.fallback = TextStyle(fallback.role, fallback.size, tracking: fallback.features.trackingPt, tabular: true)
    return token
  }

  /// Semibold.
  public var strong: TextToken {
    var token = self
    token.isStrong = true
    token.fallback = TextStyle(.semibold, fallback.size, tracking: fallback.features.trackingPt, tabular: fallback.features.tabularFigures)
    return token
  }

  /// Which of its kinds it is, as a file names it: "text.body.tabular".
  public var key: String { name + (isStrong ? ".strong" : "") + (fallback.features.tabularFigures ? ".tabular" : "") }
  /// It, and it with each modifier.
  var kinds: [TextToken] { [self, tabular, strong, strong.tabular] }

  public var parts: [Token] { [weight, size] }
  /// "500  13 pt".
  public var summary: String { String(format: "%.0f  %g pt", weight.value, size.value) }
  public var value: TextStyle { TokenLibrary.shared.style(self) }

  public static func role(weight: Double) -> FontRole {
    weights.min { abs($0.number - weight) < abs($1.number - weight) }!.role
  }
}
