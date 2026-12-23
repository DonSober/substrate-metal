import Foundation
import os
import simd
import SubstrateMotion
import ZeroKitCore

/// One drop shadow under a piece of glass, as CSS states a `box-shadow`: offset and blur in points,
/// its colour in OKLCH.
public struct GlassShadow: Codable, Equatable, Sendable {
  public var x: Float
  public var y: Float
  public var blur: Float
  public var opacity: Float
  public var lightness: Float
  public var chroma: Float
  public var hue: Float
  /// The named colour it's cast in ("color.ink"), looked up as it's drawn. The three numbers above
  /// are its own, used with no name or a name that's gone.
  public var color: String?

  public init(x: Float = 0, y: Float, blur: Float, opacity: Float, lightness: Float = 0, chroma: Float = 0, hue: Float = 0,
              color: String? = nil) {
    self.color = color
    self.x = x
    self.y = y
    self.blur = blur
    self.opacity = opacity
    self.lightness = lightness
    self.chroma = chroma
    self.hue = hue
  }

  /// With any linked colour written into its own numbers, and no link.
  var unlinked: GlassShadow {
    var shadow = self
    if let token = AppTokens.color(named: color) {
      shadow.lightness = Float(token.l.value)
      shadow.chroma = Float(token.c.value)
      shadow.hue = Float(token.h.value)
    }
    shadow.color = nil
    return shadow
  }

  /// As ZeroKit's liquid field takes it, its opacity scaled by `strength`.
  func field(_ strength: Float) -> LiquidFieldShadow {
    var color = AppTokens.color(named: self.color)?.value
      ?? DisplayColor.oklch(Double(lightness), Double(chroma), Double(hue))
    color.w = opacity * strength
    return LiquidFieldShadow(color: color, offsetPt: SIMD2(x, y), blurPt: blur)
  }
}

/// Everything a preset decides about a piece of glass: its material, the shadows it casts and how
/// near two faces come before they flow together.
public struct GlassStyle: Codable, Equatable, Sendable {
  /// What a liquid field draws.
  public static let maxShadows = 2
  /// A preset's built-in merge: the pager's buttons, 3 pt apart, lean toward each other without
  /// merging at rest.
  public static let defaultMerge: Float = 5

  public var material: GlassMaterial
  public var shadows: [GlassShadow]
  /// The smooth-minimum radius between faces drawn as one group (pt). Two shapes join once their
  /// gap is under half of this.
  public var merge: Float
  /// The named colour its tint takes ("color.checked"). The tint's strength stays its own, and so do
  /// its red, green and blue, used with no name or a name that's gone.
  public var tintColor: String?

  public init(material: GlassMaterial, shadows: [GlassShadow] = [], merge: Float = GlassStyle.defaultMerge,
              tintColor: String? = nil) {
    self.tintColor = tintColor
    self.material = material
    self.shadows = shadows
    self.merge = merge
  }

  /// As it draws: with its linked tint looked up.
  var resolved: GlassStyle {
    guard let linked = AppTokens.color(named: tintColor)?.value else { return self }
    var style = self
    (style.material.tint.x, style.material.tint.y, style.material.tint.z) = (linked.x, linked.y, linked.z)
    return style
  }

  /// Back to its own tint, starting as the colour it was linked to.
  var unlinkedTint: GlassStyle {
    var style = resolved
    style.tintColor = nil
    return style
  }

  func fieldShadows(_ strength: Float = 1) -> [LiquidFieldShadow] {
    shadows.filter { $0.opacity * strength > 0.001 }.prefix(Self.maxShadows).map { $0.field(strength) }
  }

  /// `a` to `b` at `t`, for a surface that morphs between two presets (a select opening).
  static func mix(_ a: GlassStyle, _ b: GlassStyle, _ t: Float) -> GlassStyle {
    if t <= 0 { return a }
    if t >= 1 { return b }
    var material = a.material
    let rows: [WritableKeyPath<GlassMaterial, SIMD4<Float>>] = [
      \.lens, \.innerRefraction, \.outerRefraction, \.frost, \.blurProfile, \.faceDark, \.faceLight, \.faceLightFill,
      \.edgeBleed, \.bleedDark, \.bleedLight, \.ringShadow, \.tint, \.tintModel, \.specular, \.diffuse, \.bevel,
      \.bevelAxis, \.reducedDark, \.reducedLight,
    ]
    for row in rows { material[keyPath: row] = simd_mix(a.material[keyPath: row], b.material[keyPath: row], SIMD4(repeating: t)) }
    if t > 0.5 { material.dispersionStyle = b.material.dispersionStyle }
    // A shadow only one side has fades in place.
    func faded(_ s: GlassShadow) -> GlassShadow {
      var s = s
      s.opacity = 0
      return s
    }
    let shadows = (0..<max(a.shadows.count, b.shadows.count)).map { i in
      let from = i < a.shadows.count ? a.shadows[i] : faded(b.shadows[i])
      let to = i < b.shadows.count ? b.shadows[i] : faded(a.shadows[i])
      let (start, end) = (from.unlinked, to.unlinked)
      func lerp(_ x: Float, _ y: Float) -> Float { x + (y - x) * t }
      return GlassShadow(x: lerp(from.x, to.x), y: lerp(from.y, to.y), blur: lerp(from.blur, to.blur),
                         opacity: lerp(from.opacity, to.opacity), lightness: lerp(start.lightness, end.lightness),
                         chroma: lerp(start.chroma, end.chroma), hue: lerp(start.hue, end.hue))
    }
    return GlassStyle(material: material, shadows: shadows, merge: a.merge + (b.merge - a.merge) * t)
  }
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
  case periodPanel, periodList, periodPill, dateTray, dateButtons, pagerTray, pagerButtons, filterTray, filterButtons
  case layoutTray, layoutIndicator, searchField
  case selectionBar, selectionButtons, menuPanel, menuHighlight, heatmapTooltip

  public var label: String {
    switch self {
    case .periodPanel: "Trigger, closed"
    case .periodList: "Trigger, open"
    case .periodPill: "Unit pill"
    case .dateTray: "Date tray"
    case .dateButtons: "Date pills"
    case .pagerTray: "Pager tray"
    case .filterTray: "Filter tray"
    case .layoutTray: "Layout tray"
    case .pagerButtons: "Pager buttons"
    case .filterButtons: "Filter button and chips"
    case .layoutIndicator: "Layout indicator"
    case .searchField: "Search field"
    case .selectionBar: "Selection bar"
    case .selectionButtons: "Selection buttons"
    case .menuPanel: "Menu panel"
    case .menuHighlight: "Menu highlight"
    case .heatmapTooltip: "Tooltip"
    }
  }

  public var defaultPreset: String {
    switch self {
    case .periodPanel, .dateTray, .pagerTray, .filterTray, .layoutTray, .searchField: GlassPreset.house.id
    case .periodList, .selectionBar, .menuPanel, .heatmapTooltip: GlassPreset.floating.id
    case .periodPill, .dateButtons, .pagerButtons, .filterButtons, .layoutIndicator, .selectionButtons, .menuHighlight: GlassPreset.pill.id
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

  /// Back to the built-in values, or to the saved ones for a preset of your own.
  public func reset(_ id: String) {
    guard let original = GlassPreset.builtIns.first(where: { $0.id == id }) ?? saved.presets.first(where: { $0.id == id })
    else { return }
    update(id) { $0 = original.style }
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

  /// Color's Save: which colour each saved preset is linked to, leaving unsaved tuning unsaved.
  public func saveLinks(to url: URL = GlassPresetLibrary.sourceURL) throws {
    guard hasUnsavedLinks else { return }
    var file = saved
    for (i, preset) in file.presets.enumerated() {
      guard let current = self.preset(preset.id) else { continue }
      file.presets[i].style.tintColor = current.style.tintColor
      for (j, shadow) in current.style.shadows.enumerated() where file.presets[i].style.shadows.indices.contains(j) {
        file.presets[i].style.shadows[j].color = shadow.color
      }
    }
    try write(file, to: url)
  }

  /// A component story's Save: which surface uses which preset, leaving unsaved tuning unsaved. A
  /// preset not in the file yet goes in with the surface that uses it.
  public func saveAssignments(to url: URL = GlassPresetLibrary.sourceURL) throws {
    let current = snapshot
    var file = saved
    file.assignments = current.assignments
    let used = Set(current.assignments.values).subtracting(file.presets.map(\.id))
    file.presets += current.presets.filter { used.contains($0.id) }
    try write(file, to: url)
  }
}
