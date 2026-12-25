import CoreGraphics
import Foundation
import os
import ZeroKitCore

/// Every named style, and what's been changed in each while the app runs. The next frame draws it:
///
///     StyleLibrary.shared.set(.size(20), .radius, of: .chip)
///     StyleLibrary.shared.set(.paint(.accentSoft), .fill, in: .hover, of: .chip)
///     StyleLibrary.shared.reset(.chip)
///
/// A style made from another `with` a change follows that one: round a card's corners and those of what's made from it are
/// round too, unless they set their own. With nothing changed, a style costs what it did before.
@MainActor public final class StyleLibrary {
  public static let shared = StyleLibrary()
  /// Goes up with every change, and each style is made again when it's next read.
  public private(set) static var revision = 0

  /// A property of a style, at rest or in a state.
  public struct Field: Hashable, Sendable {
    public var property: StyleProperty
    public var states: Style.States

    public init(_ property: StyleProperty, in states: Style.States = []) { (self.property, self.states) = (property, states) }
  }

  public typealias Changes = [String: [Field: StyleValue]]
  /// What's been changed, by the style's name. To undo, `restore` an earlier one.
  public private(set) var changes: Changes = [:] {
    didSet { Self.revision += 1 }
  }
  /// The same, as last loaded or saved.
  public private(set) var saved: Changes = [:]

  private init() {}

  // MARK: The styles there are

  private struct Made {
    var style: Style?
    let file: String, line: Int
  }
  private nonisolated static let made = OSAllocatedUnfairLock(initialState: [String: Made]())

  /// A style's whole name. Nil if another in a file of that name has it: neither could be told from the other.
  nonisolated static func claim(_ short: String, _ file: String, _ line: Int) -> String? {
    let start = file.lastIndex(of: "/").map(file.index(after:)) ?? file.startIndex
    let name = "\(file[start...].prefix { $0 != "." }).\(short)"
    return made.withLock { made in
      if let found = made[name] { return found.file == file && found.line == line ? name : nil }
      made[name] = Made(style: nil, file: file, line: line)
      return name
    }
  }

  nonisolated static func add(_ style: Style, _ name: String) { made.withLock { $0[name]?.style = style } }

  /// Every named style that's been used so far, by name. Swift makes a `static let` when it's first read.
  public var styles: [Style] { Self.made.withLock { $0.values.compactMap(\.style) }.sorted { $0.name! < $1.name! } }

  public func style(named name: String) -> Style? { Self.made.withLock { $0[name]?.style } }

  // MARK: Changing one

  /// False if the style has no name to change it by, or the property doesn't take a value like that.
  @discardableResult public func set(_ value: StyleValue, _ property: StyleProperty, in states: Style.States = [], of style: Style) -> Bool {
    var draft = Style.Draft()
    guard let name = style.name, draft.set(property, to: value, in: states) else { return false }
    changes[name, default: [:]][Field(property, in: states)] = value
    return true
  }

  public func reset(_ property: StyleProperty, in states: Style.States = [], of style: Style) {
    guard let name = style.name, var fields = changes[name], fields.removeValue(forKey: Field(property, in: states)) != nil else { return }
    changes[name] = fields.isEmpty ? nil : fields
  }

  public func reset(_ style: Style) {
    if let name = style.name, changes[name] != nil { changes[name] = nil }
  }

  /// Puts every change back as it was then.
  public func restore(_ earlier: Changes) {
    if changes != earlier { changes = earlier }
  }

  func apply(_ name: String, to draft: inout Style.Draft) {
    for (field, value) in changes[name] ?? [:] { draft.set(field.property, to: value, in: field.states) }
  }

  // MARK: Saving

  /// The tokens a file may name.
  public struct Tokens {
    var sizes: [String: Token], colors: [String: ColorToken], texts: [String: TextToken]

    public init(sizes: [Token] = [], colors: [ColorToken] = [], texts: [TextToken] = []) {
      self.sizes = Dictionary(sizes.map { ($0.name, $0) }) { $1 }
      self.colors = Dictionary(colors.map { ($0.name, $0) }) { $1 }
      self.texts = Dictionary(texts.flatMap(\.kinds).map { ($0.key, $0) }) { first, _ in first }
    }
  }

  /// It's worked out as it's drawn, so there's nothing to write down.
  public struct CannotSave: Error, CustomStringConvertible {
    public let description: String
  }

  /// What's been changed, and nothing else: `{"DesignLook.card": {"radius": 20, "hover": {"fill": {"palette": "subtle"}}}}`.
  public func encoded() throws -> Data {
    var file: [String: [String: Any]] = [:]
    for (name, fields) in changes {
      var written: [String: Any] = [:]
      for (field, value) in fields {
        guard let json = Self.json(value) else {
          throw CannotSave(description: "\(name)'s \(field.property.rawValue) is worked out in code. Give it a token or a value of its own.")
        }
        if field.states.isEmpty {
          written[field.property.rawValue] = json
        } else {
          var state = written[field.states.name] as? [String: Any] ?? [:]
          state[field.property.rawValue] = json
          written[field.states.name] = state
        }
      }
      file[name] = written
    }
    return try JSONSerialization.data(withJSONObject: file, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
  }

  /// Writes what's been changed to `url`, which is then what counts as saved.
  public func save(to url: URL) throws {
    var data = try encoded()
    data.append(0x0A)
    try data.write(to: url, options: .atomic)
    saved = changes
  }

  /// Replaces every change with the file's. Gives back what it couldn't use: a token or a property that's gone since.
  public func load(_ data: Data, tokens: Tokens) throws -> [String] {
    guard let file = try JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else { throw CocoaError(.fileReadCorruptFile) }
    var loaded: Changes = [:], unused: [String] = []
    func read(_ name: String, _ written: [String: Any], _ states: Style.States) {
      for (key, json) in written.sorted(by: { $0.key < $1.key }) {
        if let property = StyleProperty(rawValue: key) {
          var draft = Style.Draft()
          if let value = Self.value(json, property, tokens), draft.set(property, to: value, in: states) {
            loaded[name, default: [:]][Field(property, in: states)] = value
            continue
          }
        } else if states.isEmpty, let inner = Style.States(name: key), let written = json as? [String: Any] {
          read(name, written, inner)
          continue
        }
        unused.append(([name] + (states.isEmpty ? [] : [states.name]) + [key]).joined(separator: " "))
      }
    }
    for (name, written) in file.sorted(by: { $0.key < $1.key }) { read(name, written, []) }
    (changes, saved) = (loaded, loaded)
    return unused
  }

  nonisolated fileprivate static func json(_ value: StyleValue) -> Any? {
    func numbers(_ color: SIMD4<Float>) -> [Double] { (0..<4).map { rounded(color[$0]) } }
    func rounded(_ number: Float) -> Double { (Double(number) * 10_000).rounded() / 10_000 }
    switch value {
    case .unset: return NSNull()
    case .number(let number): return rounded(number)
    case .flag(let flag): return flag
    case .align(let align): return "\(align)"
    case .size(let size):
      switch size.source {
      case .fixed(let points): return points == .infinity ? "round" : Double(points)
      case .token(let token): return ["token": token.name]
      case .computed: return nil
      }
    case .paint(let paint):
      var json: [String: Any]
      switch paint.source {
      case .palette(let name): json = ["palette": name.rawValue]
      case .token(let token): json = ["token": token.name]
      case .fixed(let color): json = ["color": numbers(color)]
      case .computed: return nil
      }
      if paint.strength != 1 { json["opacity"] = rounded(paint.strength) }
      return json
    case .text(let text):
      if let token = text.token { return ["token": token.key] }
      let style = text.value
      return ["weight": "\(style.role)", "size": Double(style.size), "tracking": Double(style.features.trackingPt), "tabular": style.features.tabularFigures]
    case .shadows(let shadows):
      return shadows.map { ["color": numbers($0.color), "x": rounded($0.x), "y": rounded($0.y), "sigma": rounded($0.sigma)] as [String: Any] }
    }
  }

  private static func value(_ json: Any, _ property: StyleProperty, _ tokens: Tokens) -> StyleValue? {
    if json is NSNull { return .unset }
    let parts = json as? [String: Any] ?? [:], token = parts["token"] as? String
    func color(_ json: Any?) -> SIMD4<Float>? { (json as? [Double]).flatMap { $0.count == 4 ? SIMD4($0.map(Float.init)) : nil } }
    switch property.slot {
    case .look: return (json as? Double).map { .number(Float($0)) }
    case .flag, .maybeFlag: return (json as? Bool).map { .flag($0) }
    case .lookSize, .size, .maybeSize:
      if let token { return tokens.sizes[token].map { .size(Size($0)) } }
      return json as? String == "round" ? .size(.round) : (json as? Double).map { .size(Size(CGFloat($0))) }
    case .paint:
      let paint = token.map { tokens.colors[$0].map { Paint($0) } }
        ?? (parts["palette"] as? String).map { Paint.Name(rawValue: $0).map { Paint($0) } } ?? color(parts["color"]).map { Paint($0) }
      return paint.map { .paint($0.opacity(Float(parts["opacity"] as? Double ?? 1))) }
    case .align:
      return Style.Alignment.allCases.first { "\($0)" == json as? String }.map { .align($0) }
    case .text:
      if let token { return tokens.texts[token].map { .text(Lettering($0)) } }
      guard let role = FontRole.allCases.first(where: { "\($0)" == parts["weight"] as? String }), let size = parts["size"] as? Double else { return nil }
      return .text(Lettering(TextStyle(role, CGFloat(size), tracking: CGFloat(parts["tracking"] as? Double ?? 0), tabular: parts["tabular"] as? Bool ?? false)))
    case .shadows:
      guard let list = json as? [[String: Any]] else { return nil }
      let shadows = list.compactMap { shadow in
        color(shadow["color"]).map {
          Surface.Shadow($0, x: Float(shadow["x"] as? Double ?? 0), y: Float(shadow["y"] as? Double ?? 0), sigma: Float(shadow["sigma"] as? Double ?? 0))
        }
      }
      return shadows.count == list.count ? .shadows(shadows) : nil
    }
  }
}

/// As they'd be saved. Two that are worked out in code can't be told apart, and count as the same.
extension StyleValue: Equatable {
  public static func == (a: StyleValue, b: StyleValue) -> Bool {
    switch (StyleLibrary.json(a) as? NSObject, StyleLibrary.json(b) as? NSObject) {
    case (nil, nil): true
    case (let a?, let b?): a.isEqual(b)
    default: false
    }
  }
}
