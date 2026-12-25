import CoreGraphics
import Foundation
import os
import simd
import ZeroKitCore

/// A named design value a component reads (a size, a gap, a radius), with the constant it falls
/// back to and the range a tuning panel offers: CSS's custom property. Reading `value` goes through
/// `TokenLibrary.shared`, so a value tuned live, or loaded from the app's file, is what the next
/// frame draws.
public struct Token: Hashable, Sendable {
  /// Stable key in the file: "row.height".
  public let name: String
  /// Its label in a panel: "Height".
  public let label: String
  public let fallback: Double
  public let range: ClosedRange<Double>
  public let step: Double
  /// Shown after the value: "pt".
  public let unit: String
  /// The only values it can take, shown side by side instead of as a slider. Empty: any in `range`.
  public let choices: [Double]
  /// It may be left unset, for what's under it to show through: a control's look in one state
  /// (`StateStyle`). Its value is then `unset`.
  public let isOverride: Bool
  /// What it changes, for the panel's help mode and VoiceOver.
  public let help: String

  /// Below every range, so no slider lands on it. The file has `null` for it.
  public static let unset = -1.0

  public init(_ name: String, _ label: String, _ fallback: Double, _ range: ClosedRange<Double>, step: Double = 1,
              unit: String = "pt", choices: [Double] = [], isOverride: Bool = false, help: String) {
    self.name = name
    self.label = label
    self.fallback = fallback
    self.range = range
    self.step = step
    self.unit = unit
    self.choices = choices
    self.isOverride = isOverride
    self.help = help
  }

  public var value: Double { TokenLibrary.shared.value(self) }
  public var cg: CGFloat { CGFloat(value) }

  /// A typed value as it can be used: in range, and whole for a count of things.
  public func usable(_ v: Double) -> Double {
    let v = min(range.upperBound, max(range.lowerBound, v))
    return unit == "rows" || unit == "weeks" ? v.rounded() : v
  }

  /// A value as the panel shows it, to the step's own precision: "52 pt", "0.12", "240°".
  public func formatted(_ v: Double) -> String {
    if isOverride, v == Self.unset { return "Not set" }
    let digits = step >= 1 ? 0 : step >= 0.1 ? 1 : step >= 0.01 ? 2 : 3
    return String(format: "%.\(digits)f", v) + (unit.isEmpty ? "" : unit == "°" ? unit : " \(unit)")
  }
}

/// Where an app keeps its tuned values. The app names it: nothing here knows where that is.
public struct TokenFile: Sendable {
  /// Read first, and where Save writes: the file checked in with the sources, say.
  public let url: URL
  /// Read when there's nothing at `url`: the copy built into the app.
  public let bundled: URL?

  public init(_ url: URL, bundled: URL? = nil) {
    self.url = url
    self.bundled = bundled
  }
}

/// The app's tuned design values: overrides of each token's fallback, loaded from the app's
/// `TokenFile` and changed live by whatever tunes them. Read from layout and
/// drawing many times a frame, so a read is an unfair lock and a dictionary lookup, and nothing
/// when no token is overridden.
public final class TokenLibrary: Sendable {
  public static let shared = TokenLibrary()

  private struct State {
    var values: [String: Double] = [:] {
      didSet {
        revision += 1
        colors = [:]
        styles = [:]
      }
    }
    /// The overrides as last loaded or saved.
    var saved: [String: Double] = [:]
    /// Which of the palette's values each swapped role takes, by name: now, and as last loaded or saved.
    var uses: [String: String] = [:] {
      didSet {
        revision += 1
        colors = [:]
      }
    }
    var savedUses: [String: String] = [:]
    var revision = 0
    /// Colours and text styles made from `values` and `uses`, kept until they change.
    var colors: [String: SIMD4<Float>] = [:]
    var styles: [String: TextStyle] = [:]

    func value(_ token: Token) -> Double { values[token.name] ?? token.fallback }

    mutating func color(_ token: ColorToken) -> SIMD4<Float> {
      if values.isEmpty { return token.fallback }
      if let made = colors[token.name] { return made }
      let made = token.parts.allSatisfy { value($0) == $0.fallback }
        ? token.fallback
        : DisplayColor.oklch(value(token.l), value(token.c), value(token.h), alpha: Float(token.alpha.map(value) ?? 1))
      colors[token.name] = made
      return made
    }
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  public init() {}

  /// Bumped on every change, so layout cached from the old values can be rebuilt.
  public var revision: Int { state.withLock { $0.revision } }

  public func value(_ token: Token) -> Double {
    state.withLock { $0.values.isEmpty ? nil : $0.values[token.name] } ?? token.fallback
  }

  /// The saved or tuned value, if any (nil: the fallback).
  public func override(_ token: Token) -> Double? {
    state.withLock { $0.values[token.name] }
  }

  public func set(_ value: Double, for token: Token) {
    state.withLock {
      $0.values[token.name] = value
    }
  }

  public func reset(_ token: Token) {
    state.withLock {
      $0.values[token.name] = nil
    }
  }

  // MARK: Uses

  /// The name a role was swapped to, or nil for its default.
  public func use(_ name: String) -> String? { state.withLock { $0.uses.isEmpty ? nil : $0.uses[name] } }

  /// Only a name that differs from the default is kept.
  public func set(_ role: ColorRole, to swatch: Swatch) {
    state.withLock { $0.uses[role.name] = swatch == role.fallback ? nil : swatch.name }
  }

  public var uses: [String: String] { state.withLock { $0.uses } }
  public var savedUses: [String: String] { state.withLock { $0.savedUses } }

  public func restore(uses: [String: String]) {
    state.withLock { if $0.uses != uses { $0.uses = uses } }
  }

  public func isUnsaved(_ role: ColorRole) -> Bool {
    state.withLock { $0.uses[role.name] != $0.savedUses[role.name] }
  }

  public func color(_ token: ColorToken) -> SIMD4<Float> { state.withLock { $0.color(token) } }

  public func color(_ role: ColorRole) -> SIMD4<Float> {
    state.withLock { s in
      if let made = s.colors[role.name] { return made }
      let swatch = role.swatch(named: s.uses[role.name]), made = swatch.solid(s.color(swatch.hue))
      s.colors[role.name] = made
      return made
    }
  }

  public func style(_ token: TextToken) -> TextStyle {
    state.withLock { s in
      if s.values.isEmpty { return token.fallback }
      let key = token.key
      if let made = s.styles[key] { return made }
      let made = token.parts.allSatisfy { s.value($0) == $0.fallback }
        ? token.fallback
        : TextStyle(token.isStrong ? .semibold : TextToken.role(weight: s.value(token.weight)), CGFloat(s.value(token.size)),
                    tracking: token.fallback.features.trackingPt, tabular: token.fallback.features.tabularFigures)
      s.styles[key] = made
      return made
    }
  }

  // MARK: Saved values

  /// Every override now, and as last loaded or saved.
  public var values: [String: Double] { state.withLock { $0.values } }
  public var saved: [String: Double] { state.withLock { $0.saved } }

  /// Replaces every override at once (undo, and a look at the saved values).
  public func restore(_ values: [String: Double]) {
    state.withLock { if $0.values != values { $0.values = values } }
  }

  /// Whether a token isn't what the file holds.
  public func isUnsaved(_ token: Token) -> Bool {
    state.withLock { $0.value(token) != $0.saved[token.name] ?? token.fallback }
  }

  // MARK: The tokens file

  /// `{"tokens": {"docRow.height": 52, …}, "uses": {"color.heading.text.tertiary": "palette.black.50"}}`
  /// `null` is a state's value taken away where the app is built with one.
  private struct File: Codable {
    var tokens: [String: Double?]
    var uses: [String: String]?
  }

  /// Loads the file at `url` if it's there, else the bundled one. Replaces every override. With neither,
  /// nothing changes: an app that has tuned nothing has no file yet.
  public func load(_ file: TokenFile) throws {
    let found = FileManager.default.fileExists(atPath: file.url.path) ? file.url : file.bundled
    if let found { try load(Data(contentsOf: found)) }
  }

  public func load(_ data: Data) throws {
    let file = try JSONDecoder().decode(File.self, from: data)
    let tokens = file.tokens.mapValues { $0 ?? Token.unset }
    state.withLock {
      $0.values = tokens
      $0.saved = tokens
      $0.uses = file.uses ?? [:]
      $0.savedUses = file.uses ?? [:]
    }
  }

  /// Every token's current value, as the file stores them (sorted, readable). Overrides of names
  /// no token declares are kept. A state's value that nothing sets isn't written: a number in its place
  /// would stop following Rest.
  public func encoded(_ tokens: [Token]) throws -> Data {
    var current: [String: Double?] = state.withLock { $0.values }
    for token in tokens {
      let value = value(token)
      if value != Token.unset || !token.isOverride {
        current[token.name] = value
      } else if token.fallback == Token.unset {
        current.removeValue(forKey: token.name)
      } else {
        current[token.name] = .some(nil)
      }
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let uses = self.uses
    return try encoder.encode(File(tokens: current, uses: uses.isEmpty ? nil : uses))
  }

  /// Writes every token's value to `url`, which is then what counts as saved.
  public func save(_ tokens: [Token], to url: URL) throws {
    var data = try encoded(tokens)
    data.append(0x0A)
    try data.write(to: url, options: .atomic)
    state.withLock {
      $0.saved = $0.values
      $0.savedUses = $0.uses
      $0.revision += 1
    }
  }
}
