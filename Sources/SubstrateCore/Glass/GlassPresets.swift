import Foundation
import SubstrateMotion
import os
import ZeroKitCore

/// The app's Liquid Glass materials, named by elevation (`docs/zerokit/glass-material.md`, the
/// two-surface rule): the **house** is the lower surface that holds pills and opens into a panel
/// of rows, the **pill** the raised one (a button face, or the highlighted row). A material is
/// picked by elevation, never by size.
///
/// Each falls back to a material in Swift; `glass-presets.json` (written by the Liquid Glass
/// story's Save) overrides it, as `component-tokens.json` does for tokens.
public enum GlassPreset: String, CaseIterable, Sendable {
  case house
  case pill

  public var label: String {
    switch self {
    case .house: "House"
    case .pill: "Pill"
    }
  }

  /// The material before any tuning. The pill is the first button glass (`Chrome.glassFaces`: clear,
  /// a 33% white tint) with a little chromatic dispersion; the house starts as regular frosted glass with a lighter white tint, a
  /// starting point to tune rather than a decided look.
  public var fallback: GlassMaterial {
    switch self {
    case .house: .liquidField(frost: 1, tint: SIMD4(1, 1, 1, 0.2))
    case .pill:
      {
        var m = GlassMaterial.liquidField(frost: Chrome.glassFrost, tint: Chrome.glassTint)
        m.innerRefraction.w = 0.06
        return m
      }()
    }
  }

  /// The current material: the saved or tuned one, else the fallback.
  public var material: GlassMaterial { GlassPresetLibrary.shared.material(self) }
}

/// Tuned glass materials: overrides of each preset's fallback, loaded from `glass-presets.json`
/// and changed live by the Liquid Glass story. Read while drawing, so a read is an unfair lock and
/// a dictionary lookup.
public final class GlassPresetLibrary: Sendable {
  public static let shared = GlassPresetLibrary()

  private struct State {
    var materials: [String: GlassMaterial] = [:]
    /// As last loaded or saved.
    var saved: [String: GlassMaterial] = [:]
    var revision = 0
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  public init() {}

  /// Bumped on every change.
  public var revision: Int { state.withLock { $0.revision } }

  public func material(_ preset: GlassPreset) -> GlassMaterial {
    state.withLock { $0.materials[preset.rawValue] } ?? preset.fallback
  }

  /// Whether the preset differs from its fallback.
  public func isModified(_ preset: GlassPreset) -> Bool {
    material(preset) != preset.fallback
  }

  public func set(_ material: GlassMaterial, for preset: GlassPreset) {
    state.withLock {
      $0.materials[preset.rawValue] = material
      $0.revision += 1
    }
  }

  /// Changes one value of a preset's material.
  public func update(_ preset: GlassPreset, _ change: (inout GlassMaterial) -> Void) {
    var m = material(preset)
    change(&m)
    set(m, for: preset)
  }

  public func reset(_ preset: GlassPreset) {
    state.withLock {
      $0.materials[preset.rawValue] = nil
      $0.revision += 1
    }
  }

  // MARK: Saved values

  var materials: [String: GlassMaterial] { state.withLock { $0.materials } }
  var saved: [String: GlassMaterial] { state.withLock { $0.saved } }

  /// Replaces every override at once (undo, and the browser's look at the saved values).
  func restore(_ materials: [String: GlassMaterial]) {
    state.withLock {
      guard $0.materials != materials else { return }
      $0.materials = materials
      $0.revision += 1
    }
  }

  /// Whether the preset isn't what the file holds.
  public func isUnsaved(_ preset: GlassPreset) -> Bool {
    material(preset) != saved[preset.rawValue] ?? preset.fallback
  }

  // MARK: The presets file

  /// `{"presets": {"house": {"innerRefraction": [-60, 20, 1, 0], …}, …}}`. A preset the file
  /// doesn't name keeps its fallback.
  private struct File: Codable {
    var presets: [String: GlassMaterial]
  }

  /// The checked-in file, when running from the source tree; Save writes here.
  public static let sourceURL: URL = PresetFile.url(checkedIn: URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Resources/glass-presets.json"))

  /// The copy bundled with the build, for runs away from the source tree.
  public static var bundledURL: URL? { Bundle.module.url(forResource: "glass-presets", withExtension: "json") }

  /// Loads the source tree's file if it's there, else the bundled one. Replaces every override.
  public func loadDefaultFile() {
    let url = FileManager.default.fileExists(atPath: Self.sourceURL.path) ? Self.sourceURL : Self.bundledURL
    guard let url, let data = try? Data(contentsOf: url) else { return }
    try? load(data)
  }

  public func load(_ data: Data) throws {
    let file = try JSONDecoder().decode(File.self, from: data)
    state.withLock {
      $0.materials = file.presets.filter { GlassPreset(rawValue: $0.key) != nil }
      $0.saved = $0.materials
      $0.revision += 1
    }
  }

  /// Every preset's current material, as the file stores them.
  public func encoded(_ presets: [GlassPreset] = GlassPreset.allCases) throws -> Data {
    let all = Dictionary(uniqueKeysWithValues: presets.map { ($0.rawValue, material($0)) })
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return try encoder.encode(File(presets: all))
  }

  public func save(to url: URL = GlassPresetLibrary.sourceURL) throws {
    var data = try encoded()
    data.append(0x0A)
    try data.write(to: url, options: .atomic)
    state.withLock {
      $0.saved = $0.materials
      $0.revision += 1
    }
  }
}
