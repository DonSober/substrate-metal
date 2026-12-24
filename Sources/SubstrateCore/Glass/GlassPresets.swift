import Foundation
import os
import simd
import SubstrateMotion
import ZeroKitCore

/// Glass linked to one of the app's colours takes it from `AppTokens`.
extension GlassShadow {
  var unlinked: GlassShadow { unlinked(AppTokens.color(named:)) }
}

extension GlassStyle {
  var resolved: GlassStyle { resolved(AppTokens.color(named:)) }
  var unlinkedTint: GlassStyle { unlinkedTint(AppTokens.color(named:)) }

  static func mix(_ a: GlassStyle, _ b: GlassStyle, _ t: Float) -> GlassStyle { mix(a, b, t, AppTokens.color(named:)) }
}

/// A named glass style. Surfaces are drawn in one by assignment (`GlassSurface`).
public struct GlassPreset: Equatable, Identifiable, Sendable {
  public let id: String
  public var name: String
  public var style: GlassStyle

  public init(id: String, name: String, style: GlassStyle) {
    self.id = id
    self.name = name
    self.style = style
  }

  /// The presets that are always there, as they are before any tuning. The **house** is the lower
  /// surface that holds pills, **floating** is a house over the page, and the **pill** is the raised
  /// one: a button face, or the highlighted row (`docs/zerokit/glass-material.md`).
  public static let builtIns: [GlassPreset] = [house, floating, pill]

  private static let houseMaterial = GlassMaterial.liquidField(frost: 1, tint: SIMD4(1, 1, 1, 0.2))

  public static let house = GlassPreset(id: "house", name: "House", style: GlassStyle(material: houseMaterial))

  /// The house's glass with `0 8px 24px` of ink at 12% under it.
  public static let floating = GlassPreset(
    id: "floating", name: "Floating",
    style: GlassStyle(material: houseMaterial, shadows: [GlassShadow(y: 8, blur: 24, opacity: 0.12, lightness: 0.3092, color: "color.ink")]))

  /// Clear, a 33% white tint, a little chromatic dispersion, and `0 1px 1px` and `1px 3px 4px` of
  /// ink at 2%.
  public static let pill: GlassPreset = {
    var m = GlassMaterial.liquidField(frost: Chrome.glassFrost, tint: Chrome.glassTint)
    m.innerRefraction.w = 0.06
    return GlassPreset(id: "pill", name: "Pill", style: GlassStyle(material: m, shadows: [
      GlassShadow(y: 1, blur: 1, opacity: 0.02, color: "color.ink"),
      GlassShadow(x: 1, y: 3, blur: 4, opacity: 0.02, color: "color.ink"),
    ]))
  }()

  public var isBuiltIn: Bool { Self.builtIns.contains { $0.id == id } }
}

extension GlassPreset: Codable {
  private enum Key: String, CodingKey { case id, name, material, shadows, merge, tintColor }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Key.self)
    self.init(id: try c.decode(String.self, forKey: .id), name: try c.decode(String.self, forKey: .name),
              style: GlassStyle(material: try c.decode(GlassMaterial.self, forKey: .material),
                                shadows: try c.decodeIfPresent([GlassShadow].self, forKey: .shadows) ?? [],
                                merge: try c.decodeIfPresent(Float.self, forKey: .merge) ?? GlassStyle.defaultMerge,
                                tintColor: try c.decodeIfPresent(String.self, forKey: .tintColor)))
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: Key.self)
    try c.encode(id, forKey: .id)
    try c.encode(name, forKey: .name)
    try c.encode(style.material, forKey: .material)
    try c.encode(style.shadows, forKey: .shadows)
    try c.encode(style.merge, forKey: .merge)
    try c.encodeIfPresent(style.tintColor, forKey: .tintColor)
  }
}

/// Every piece of glass the app draws. Which preset each is drawn in is set in its component's
/// story, and starts as `defaultPreset`.
public enum GlassSurface: String, CaseIterable, Sendable {
  /// The house under every row of elements, and every pill on one.
  case tray, pill
  case periodList
  case selectionBar, menuPanel, menuHighlight, heatmapTooltip

  public var label: String {
    switch self {
    case .tray: "Trays"
    case .pill: "Pills"
    case .periodList: "Period list"
    case .selectionBar: "Selection bar"
    case .menuPanel: "Menu panel"
    case .menuHighlight: "Menu highlight"
    case .heatmapTooltip: "Tooltip"
    }
  }

  public var defaultPreset: String {
    switch self {
    case .tray: GlassPreset.house.id
    case .periodList, .selectionBar, .menuPanel, .heatmapTooltip: GlassPreset.floating.id
    case .pill, .menuHighlight: GlassPreset.pill.id
    }
  }

  /// The style it's drawn in now.
  var style: GlassStyle { GlassPresetLibrary.shared.style(for: self) }
}

/// The presets and which surface uses which, loaded from `glass-presets.json` and changed live by
/// the playground. Read while drawing, so a read is an unfair lock and a short search.
public final class GlassPresetLibrary: Sendable {
  public static let shared = GlassPresetLibrary()

  /// What the file holds.
  struct Snapshot: Equatable, Codable {
    var presets = GlassPreset.builtIns
    /// Surface to preset id, for those not on their default.
    var assignments: [String: String] = [:]
  }

  private struct State {
    var current = Snapshot()
    /// As last loaded or saved.
    var saved = Snapshot()
    var revision = 0
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  public init() {}

  /// Bumped on every change.
  public var revision: Int { state.withLock { $0.revision } }
  public var presets: [GlassPreset] { state.withLock { $0.current.presets } }
  var snapshot: Snapshot { state.withLock { $0.current } }
  var saved: Snapshot { state.withLock { $0.saved } }

  public func preset(_ id: String) -> GlassPreset? { presets.first { $0.id == id } }

  /// The id of the preset a surface is drawn in.
  public func presetID(for surface: GlassSurface) -> String {
    state.withLock { $0.current.assignments[surface.rawValue] } ?? surface.defaultPreset
  }

  public func style(for surface: GlassSurface) -> GlassStyle { stored(for: surface).resolved }

  private func stored(for surface: GlassSurface) -> GlassStyle {
    state.withLock { state in
      let presets = state.current.presets
      let id = state.current.assignments[surface.rawValue] ?? surface.defaultPreset
      return (presets.first { $0.id == id } ?? presets.first { $0.id == surface.defaultPreset })?.style
        ?? GlassPreset.house.style
    }
  }

  private func change(_ body: (inout Snapshot) -> Void) {
    state.withLockUnchecked {
      var next = $0.current
      body(&next)
      guard next != $0.current else { return }
      $0.current = next
      $0.revision += 1
    }
  }

  public func assign(_ id: String, to surface: GlassSurface) {
    change {
      guard $0.presets.contains(where: { $0.id == id }) else { return }
      $0.assignments[surface.rawValue] = id == surface.defaultPreset ? nil : id
    }
  }

  /// Changes one preset's style.
  public func update(_ id: String, _ body: (inout GlassStyle) -> Void) {
    change {
      guard let i = $0.presets.firstIndex(where: { $0.id == id }) else { return }
      body(&$0.presets[i].style)
    }
  }

  public func rename(_ id: String, to name: String) {
    guard !GlassPreset.builtIns.contains(where: { $0.id == id }) else { return }
    change {
      guard let i = $0.presets.firstIndex(where: { $0.id == id }) else { return }
      $0.presets[i].name = name
    }
  }

  /// A new preset starting as a copy of `id`. Returns its id.
  public func duplicate(_ id: String) -> String? {
    guard let source = preset(id) else { return nil }
    let taken = Set((presets + saved.presets).map(\.id))
    let new = (1...).lazy.map { "preset-\($0)" }.first { !taken.contains($0) }!
    let copy = GlassPreset(id: new, name: "\(source.name) copy", style: source.style)
    change { $0.presets.append(copy) }
    return new
  }

  /// Removes a preset of your own; the surfaces that had it go back to their default.
  public func delete(_ id: String) {
    guard !GlassPreset.builtIns.contains(where: { $0.id == id }) else { return }
    change {
      $0.presets.removeAll { $0.id == id }
      $0.assignments = $0.assignments.filter { $0.value != id }
    }
  }

  // MARK: Saved values

  /// Replaces everything at once (undo, and the browser's look at the saved values).
  func restore(_ snapshot: Snapshot) {
    change { $0 = snapshot }
  }

  /// Whether the preset isn't what the file holds.
  public func isUnsaved(_ id: String) -> Bool {
    preset(id) != saved.presets.first { $0.id == id }
  }

  public func isUnsaved(_ surface: GlassSurface) -> Bool {
    presetID(for: surface) != saved.assignments[surface.rawValue] ?? surface.defaultPreset
  }

  public var hasUnsaved: Bool { state.withLock { $0.current != $0.saved } }

  // MARK: The presets file

  /// The checked-in file, when running from the source tree; Save writes here.
  public static let sourceURL: URL = PresetFile.url(checkedIn: URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Resources/glass-presets.json"))

  /// The copy bundled with the build, for runs away from the source tree.
  public static var bundledURL: URL? { Bundle.module.url(forResource: "glass-presets", withExtension: "json") }

  /// Loads the source tree's file if it's there, else the bundled one.
  public func loadDefaultFile() {
    let url = FileManager.default.fileExists(atPath: Self.sourceURL.path) ? Self.sourceURL : Self.bundledURL
    guard let url, let data = try? Data(contentsOf: url) else { return }
    try? load(data)
  }

  /// A built-in preset the file doesn't name keeps its built-in values.
  public func load(_ data: Data) throws {
    var file = try JSONDecoder().decode(Snapshot.self, from: data)
    let builtIns = GlassPreset.builtIns.map { builtIn in file.presets.first { $0.id == builtIn.id } ?? builtIn }
    file.presets = builtIns + file.presets.filter { !$0.isBuiltIn }
    let ids = Set(file.presets.map(\.id))
    file.assignments = file.assignments.filter { GlassSurface(rawValue: $0.key) != nil && ids.contains($0.value) }
    let loaded = file
    state.withLock {
      $0.current = loaded
      $0.saved = loaded
      $0.revision += 1
    }
  }

  public func encoded() throws -> Data { try Self.encoded(snapshot) }

  private static func encoded(_ snapshot: Snapshot) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return try encoder.encode(snapshot)
  }

  private func write(_ snapshot: Snapshot, to url: URL) throws {
    var data = try Self.encoded(snapshot)
    data.append(0x0A)
    try data.write(to: url, options: .atomic)
    state.withLock {
      $0.saved = snapshot
      $0.revision += 1
    }
  }

  public func save(to url: URL = GlassPresetLibrary.sourceURL) throws {
    try write(snapshot, to: url)
  }

  /// Which colour each preset's tint and shadows are linked to.
  private static func links(_ preset: GlassPreset?) -> [String?] {
    guard let preset else { return [] }
    return [preset.style.tintColor] + preset.style.shadows.map(\.color)
  }

  public var hasUnsavedLinks: Bool {
    let (current, saved) = (presets, saved.presets)
    return saved.contains { s in Self.links(current.first { $0.id == s.id } ?? s) != Self.links(s) }
  }
}
