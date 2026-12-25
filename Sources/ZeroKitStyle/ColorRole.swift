import Foundation
import simd
import ZeroKitCore

/// One value of a palette: a hue, as solid as its number says. `palette.black.50` is black at 50%.
public struct Swatch: Hashable, Sendable {
  public let hue: ColorToken
  public let percent: Int

  init(_ hue: ColorToken, _ percent: Int) {
    self.hue = hue
    self.percent = percent
  }

  public var name: String { "\(hue.name).\(percent)" }
  public var label: String { "\(hue.label) \(percent)" }
  public var color: SIMD4<Float> { solid(hue.value) }

  func solid(_ hue: SIMD4<Float>) -> SIMD4<Float> { SIMD4(hue.x, hue.y, hue.z, hue.w * Float(percent) / 100) }

  public static func == (a: Swatch, b: Swatch) -> Bool { a.percent == b.percent && a.hue.name == b.hue.name }
  public func hash(into hasher: inout Hasher) { hasher.combine(name) }
}

/// Every colour value an app has: its hues, and how solid each comes. They're named for what they are, never for where they go,
/// which is a `ColorRole`'s to say.
public struct Palette: Sendable {
  public let hues: [ColorToken]
  public let swatches: [Swatch]
  private let named: [String: Swatch]

  public init(_ scales: [(hue: ColorToken, percents: [Int])]) {
    hues = scales.map(\.hue)
    swatches = scales.flatMap { scale in scale.percents.map { Swatch(scale.hue, $0) } }
    named = Dictionary(uniqueKeysWithValues: swatches.map { ($0.name, $0) })
  }

  public subscript(name: String) -> Swatch? { named[name] }

  /// One it has. Any other is a mistake in the app, which stops there rather than draw a colour of its own.
  public func swatch(_ hue: ColorToken, _ percent: Int) -> Swatch {
    guard let swatch = named["\(hue.name).\(percent)"] else { preconditionFailure("The palette has no \(hue.label) \(percent)") }
    return swatch
  }

  /// What a role of `swatch` can take instead. A black or a white gives way to more or less of itself, since what's drawn in it
  /// may fade it; a hue to any other.
  func choices(for swatch: Swatch) -> [Swatch] {
    func isGrey(_ swatch: Swatch) -> Bool { swatch.hue.c.fallback == 0 }
    return swatches.filter { isGrey(swatch) ? $0.hue.name == swatch.hue.name : !isGrey($0) }
  }
}

/// A colour by what it's for: `color.data.text.primary`. It takes one of a palette's values, and which one is saved by name.
/// What it is under the pointer, or picked, is a role of its own where that differs.
public final class ColorRole: Hashable, Sendable {
  public let name: String
  public let help: String
  public let fallback: Swatch
  /// What it can take.
  public let choices: [Swatch]
  private let named: [String: Swatch]
  private let hovered, picked: ColorRole?

  public init(_ name: String, _ fallback: Swatch, hover: Swatch? = nil, selected: Swatch? = nil, in palette: Palette,
              help: String) {
    self.name = name
    self.help = help
    self.fallback = fallback
    choices = palette.choices(for: fallback)
    named = Dictionary(uniqueKeysWithValues: choices.map { ($0.name, $0) })
    func state(_ state: String, _ swatch: Swatch?, _ when: String) -> ColorRole? {
      swatch.map { ColorRole("\(name).\(state)", $0, in: palette, help: "\(help) \(when)") }
    }
    hovered = state("hover", hover, "Under the pointer.")
    picked = state("selected", selected, "Selected.")
  }

  /// Itself where it has none for that state.
  public var hover: ColorRole { hovered ?? self }
  public var selected: ColorRole { picked ?? self }
  /// It, and it in each state that has one.
  public var all: [ColorRole] { [self] + [hovered, picked].compactMap(\.self) }

  public static func == (a: ColorRole, b: ColorRole) -> Bool { a.name == b.name }
  public func hash(into hasher: inout Hasher) { hasher.combine(name) }

  /// The value it takes now. A name no longer known is the default.
  public var swatch: Swatch { swatch(named: TokenLibrary.shared.use(name)) }
  func swatch(named name: String?) -> Swatch { name.flatMap { named[$0] } ?? fallback }

  public var color: SIMD4<Float> { TokenLibrary.shared.color(self) }
  /// How solid it is, 0 to 1.
  public var alpha: Float { color.w }
}
