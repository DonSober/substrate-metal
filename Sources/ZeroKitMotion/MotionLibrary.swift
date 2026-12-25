import Foundation

/// A named transition, with the value it falls back to. Reading `spec` or `transition` goes through
/// `MotionLibrary.shared`, so one tuned while the app runs, or saved in its presets file, is what the next animation uses.
public struct MotionPreset: Hashable, Sendable {
  /// Its key in the presets file: "headerTab.follow".
  public let name: String
  /// The playground folder it appears in: "Header tab".
  public let group: String
  /// Its label there: "Follow".
  public let label: String
  public let fallback: MotionSpec
  /// The name of the token it moves as, until it's given a value of its own.
  public let follows: String?

  public init(_ name: String, group: String, label: String, _ fallback: MotionSpec) {
    self.name = name
    self.group = group
    self.label = label
    self.fallback = fallback
    follows = nil
  }

  /// One that moves as `token` does (`MotionToken`), tuned or not. Setting it makes it an exception; `reset` ends that.
  public init(_ name: String, group: String, label: String, follows token: MotionPreset) {
    self.name = name
    self.group = group
    self.label = label
    fallback = token.fallback
    follows = token.name
  }

  public var spec: MotionSpec { MotionLibrary.shared.spec(for: self) }
  public var transition: MotionTransition { spec.transition }
  /// It has a token to follow, and a value of its own in its place.
  public var isException: Bool { follows != nil && MotionLibrary.shared.override(named: name) != nil }
}

/// An app's tuned transitions: overrides of each preset's fallback, loaded from a file of its own
/// and changed while it runs. Thread-safe; reads are a lock and a
/// dictionary lookup, made when an animation starts.
public final class MotionLibrary: @unchecked Sendable {
  public static let shared = MotionLibrary()

  private let lock = NSLock()
  private var specs: [String: MotionSpec] = [:]
  private var savedSpecs: [String: MotionSpec] = [:]
  private var _revision = 0

  public init() {}

  /// Bumped on every change, so a view can tell its copy is stale.
  public var revision: Int { lock.withLock { _revision } }

  public func spec(for preset: MotionPreset) -> MotionSpec {
    lock.withLock { specs[preset.name] ?? preset.follows.flatMap { specs[$0] } } ?? preset.fallback
  }

  /// The saved or tuned value, if any (nil: the preset's fallback).
  public func override(named name: String) -> MotionSpec? {
    lock.withLock { specs[name] }
  }

  public func set(_ spec: MotionSpec, for preset: MotionPreset) {
    lock.withLock {
      specs[preset.name] = spec
      _revision += 1
    }
  }

  public func reset(_ preset: MotionPreset) {
    reset(named: preset.name)
  }

  public func reset(named name: String) {
    lock.withLock {
      specs[name] = nil
      _revision += 1
    }
  }

  public func set(_ spec: MotionSpec, named name: String) {
    lock.withLock {
      specs[name] = spec
      _revision += 1
    }
  }

  /// Every saved or tuned name starting with `prefix`, sorted: the playground's own patterns
  /// ("pattern.3"), which no code declares.
  public func names(withPrefix prefix: String) -> [String] {
    lock.withLock { specs.keys.filter { $0.hasPrefix(prefix) } }
      .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
  }

  // MARK: Saved values

  /// Every override now, and as last loaded or saved.
  public var overrides: [String: MotionSpec] { lock.withLock { specs } }
  public var saved: [String: MotionSpec] { lock.withLock { savedSpecs } }

  /// Replaces every override at once (the playground's undo, and its look at the saved values).
  public func restore(_ specs: [String: MotionSpec]) {
    lock.withLock {
      guard self.specs != specs else { return }
      self.specs = specs
      _revision += 1
    }
  }

  /// Whether a preset, or a playground pattern, isn't what the file holds. One that follows a token isn't changed by the
  /// token's changing.
  public func isUnsaved(_ preset: MotionPreset, isPattern: Bool = false) -> Bool {
    lock.withLock {
      let fallback = isPattern || preset.follows != nil ? nil : preset.fallback
      return specs[preset.name] ?? fallback != savedSpecs[preset.name] ?? fallback
    }
  }

  // MARK: The presets file

  /// `{"presets": {"headerTab.follow": {"type": "spring", …}}}`
  private struct File: Codable {
    var presets: [String: MotionSpec]
  }

  /// Replaces every override with a file's.
  public func load(_ data: Data) throws {
    let file = try JSONDecoder().decode(File.self, from: data)
    lock.withLock {
      specs = file.presets
      savedSpecs = file.presets
      _revision += 1
    }
  }

  /// Every preset's current value, plus any other tuned name (a playground pattern), as the file
  /// stores them (sorted, readable). One that follows its token isn't written, so it goes on following.
  public func encoded(_ presets: [MotionPreset]) throws -> Data {
    var current = lock.withLock { specs }
    for preset in presets where current[preset.name] == nil && preset.follows == nil { current[preset.name] = preset.fallback }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(File(presets: current))
  }

  /// Writes every preset's current value to `url`.
  public func save(_ presets: [MotionPreset], to url: URL) throws {
    var data = try encoded(presets)
    data.append(0x0A)
    try data.write(to: url, options: .atomic)
    lock.withLock {
      savedSpecs = specs
      _revision += 1
    }
  }
}
