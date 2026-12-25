import Foundation
import ZeroKitMotion
import ZeroKitComponents
import ZeroKitCore
import ZeroKitStyle

/// One value that differs between two tunings: what the list at Save shows, and how to put it back.
@MainActor
struct Change {
  /// Stable for one value: "token.docRow.height".
  let id: String
  /// What it is: "DocRow · Height".
  let title: String
  /// Its value in the older tuning and in the newer one, as the panels write them.
  let from: String
  let to: String
  /// Takes this one value from `source` into `target`.
  let take: (_ target: inout Tuning, _ source: Tuning) -> Void

  /// Puts this value back as `source` has it, leaving the rest as they are.
  func restore(from source: Tuning) {
    var now = Tuning.current
    take(&now, source)
    now.apply()
  }

  /// The list as text, to paste into a commit message or to an agent.
  static func text(_ changes: [Change]) -> String {
    changes.map { "\($0.title): \($0.from) → \($0.to)" }.joined(separator: "\n")
  }

  // MARK: Comparing

  /// Everything that differs from `old` to `new`. `names`: what each token is called, by its name.
  static func between(_ old: Tuning, _ new: Tuning, names: [String: String]) -> [Change] {
    tokens(old, new, names) + uses(old, new) + motion(old, new) + glass(old, new) + styles(old, new)
  }

  private static func tokens(_ old: Tuning, _ new: Tuning, _ names: [String: String]) -> [Change] {
    AppTokens.saved.compactMap { token in
      let name = token.name
      guard old.tokens[name] != new.tokens[name] else { return nil }
      return Change(id: "token.\(name)", title: names[name] ?? name,
                    from: token.formatted(old.tokens[name] ?? token.fallback),
                    to: token.formatted(new.tokens[name] ?? token.fallback)) { $0.tokens[name] = $1.tokens[name] }
    }
  }

  private static func uses(_ old: Tuning, _ new: Tuning) -> [Change] {
    func label(_ token: String) -> String { AppTokens.Inks.choices.first { $0.token == token }?.label ?? token }
    return AppTokens.Inks.all.compactMap { use in
      let name = use.name
      guard old.uses[name] != new.uses[name] else { return nil }
      return Change(id: "use.\(name)", title: "\(use.label) ink (\(name))", from: label(old.uses[name] ?? use.fallback),
                    to: label(new.uses[name] ?? use.fallback)) { $0.uses[name] = $1.uses[name] }
    }
  }

  private static func motion(_ old: Tuning, _ new: Tuning) -> [Change] {
    let names = Set(old.motion.keys).union(new.motion.keys).sorted()
    return names.compactMap { name in
      guard old.motion[name] != new.motion[name] else { return nil }
      let preset = AppMotion.all.first { $0.name == name }
      @MainActor func value(_ tuning: Tuning) -> String {
        if tuning.motion[name] == nil, let token = preset.flatMap(MotionToken.followed) { return token.label }
        return (tuning.motion[name] ?? preset?.fallback).map { MotionView.summary($0) } ?? "none"
      }
      return Change(id: "motion.\(name)", title: preset.map { "\($0.group) · \($0.label)" } ?? name,
                    from: value(old), to: value(new)) { $0.motion[name] = $1.motion[name] }
    }
  }

  // MARK: Styles

  /// The change of one property of a named style, whether or not there is one.
  static func id(_ property: StyleProperty, in states: Style.States = [], of style: String) -> String {
    ["style", style, states.name, property.rawValue].joined(separator: "/")
  }

  @MainActor private static func styles(_ old: Tuning, _ new: Tuning) -> [Change] {
    Set(old.styles.keys).union(new.styles.keys).sorted().flatMap { name in
      let a = old.styles[name] ?? [:], b = new.styles[name] ?? [:]
      let fields = Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }
      let style = StyleLibrary.shared.style(named: name)
      let changes = fields.map { @MainActor field -> Change in
        @MainActor func text(_ value: StyleValue?) -> String {
          let value = value ?? style?.written(field.property, in: field.states)
          return value?.summary ?? "Not set"
        }
        var title: [String] = [Self.title(ofStyle: name)]
        if !field.states.isEmpty { title.append(field.states.title) }
        title.append(field.property.label)
        return Change(id: id(field.property, in: field.states, of: name), title: title.joined(separator: " · "), from: text(a[field]),
                      to: text(b[field])) { target, source in
          target.styles[name, default: [:]][field] = source.styles[name]?[field]
          if target.styles[name]?.isEmpty == true { target.styles[name] = nil }
        }
      }
      return changes.sorted { $0.id < $1.id }
    }
  }

  /// "DesignLook.navItem" as "Nav item".
  static func title(ofStyle name: String) -> String {
    let short = name.split(separator: ".").last.map(String.init) ?? name
    let isKits = short.hasPrefix("kit") && short.dropFirst(3).first?.isUppercase == true
    var words = ""
    for letter in isKits ? short.dropFirst(3) : short[...] {
      if letter.isUppercase, !words.isEmpty { words += " " }
      words += letter.lowercased()
    }
    return words.prefix(1).uppercased() + words.dropFirst()
  }

  // MARK: Glass

  private static func glass(_ old: Tuning, _ new: Tuning) -> [Change] {
    var changes: [Change] = []
    let ids = new.glass.presets.map(\.id) + old.glass.presets.map(\.id).filter { id in
      !new.glass.presets.contains { $0.id == id }
    }
    for id in ids {
      let a = old.glass.presets.first { $0.id == id }, b = new.glass.presets.first { $0.id == id }
      if let a, let b {
        changes += preset(a, b)
      } else {
        changes.append(Change(id: "glass.\(id)", title: "Preset \((b ?? a)!.name)", from: a == nil ? "none" : "there",
                              to: b == nil ? "removed" : "new") { target, source in
          target.glass.presets.removeAll { $0.id == id }
          if let kept = source.glass.presets.first(where: { $0.id == id }) {
            target.glass.presets.append(kept)
          } else {
            target.glass.assignments = target.glass.assignments.filter { $0.value != id }
          }
        })
      }
    }
    for surface in GlassSurface.allCases {
      let key = surface.rawValue
      guard old.glass.assignments[key] != new.glass.assignments[key] else { continue }
      func name(_ tuning: Tuning) -> String {
        let id = tuning.glass.assignments[key] ?? surface.defaultPreset
        return tuning.glass.presets.first { $0.id == id }?.name ?? id
      }
      changes.append(Change(id: "surface.\(key)", title: "\(surface.label) glass", from: name(old), to: name(new)) {
        $0.glass.assignments[key] = $1.glass.assignments[key]
      })
    }
    return changes
  }

  /// One line for each value of a preset that differs.
  private static func preset(_ a: GlassPreset, _ b: GlassPreset) -> [Change] {
    guard a != b else { return [] }
    let id = a.id
    var changes: [Change] = []
    func add(_ key: String, _ title: String, _ from: String, _ to: String,
             _ copy: @escaping (inout GlassPreset, GlassPreset) -> Void) {
      changes.append(Change(id: "glass.\(id).\(key)", title: "\(b.name) · \(title)", from: from, to: to) { target, source in
        guard let i = target.glass.presets.firstIndex(where: { $0.id == id }),
              let kept = source.glass.presets.first(where: { $0.id == id }) else { return }
        copy(&target.glass.presets[i], kept)
      })
    }
    func number(_ v: Float) -> String { String(format: "%g", (Double(v) * 1000).rounded() / 1000) }
    func link(_ name: String?) -> String { AppTokens.color(named: name)?.label ?? "its own" }

    if a.name != b.name { add("name", "Name", a.name, b.name) { $0.name = $1.name } }
    if a.style.tintColor != b.style.tintColor {
      add("tintColor", "Tint color", link(a.style.tintColor), link(b.style.tintColor)) {
        $0.style.tintColor = $1.style.tintColor
      }
    }
    var matched = a.style.material
    for stage in MaterialStage.all {
      for knob in stage.knobs {
        let (row, lane) = (knob.row, knob.lane)
        let (from, to) = (a.style.material[keyPath: row][lane], b.style.material[keyPath: row][lane])
        guard from != to else { continue }
        matched[keyPath: row][lane] = to
        add(knob.id, "\(stage.title) · \(knob.label)", number(from), number(to)) {
          $0.style.material[keyPath: row][lane] = $1.style.material[keyPath: row][lane]
        }
      }
    }
    // What has no slider of its own (the light's direction, the dispersion's style) moves together.
    if matched != b.style.material {
      add("material", "Other material values", "saved", "changed") { $0.style.material = $1.style.material }
    }
    if a.style.merge != b.style.merge {
      add("merge", "Merge", number(a.style.merge), number(b.style.merge)) { $0.style.merge = $1.style.merge }
    }
    if a.style.shadows.count != b.style.shadows.count {
      add("shadows", "Shadows", "\(a.style.shadows.count)", "\(b.style.shadows.count)") {
        $0.style.shadows = $1.style.shadows
      }
    } else {
      for (i, (from, to)) in zip(a.style.shadows, b.style.shadows).enumerated() {
        for knob in ShadowKnob.all where from[keyPath: knob.path] != to[keyPath: knob.path] {
          let path = knob.path
          add("shadow\(i).\(knob.key)", "Shadow \(i + 1) · \(knob.label)", number(from[keyPath: path]), number(to[keyPath: path])) {
            guard $0.style.shadows.indices.contains(i), $1.style.shadows.indices.contains(i) else { return }
            $0.style.shadows[i][keyPath: path] = $1.style.shadows[i][keyPath: path]
          }
        }
        if from.color != to.color {
          add("shadow\(i).color", "Shadow \(i + 1) · Color", link(from.color), link(to.color)) {
            guard $0.style.shadows.indices.contains(i), $1.style.shadows.indices.contains(i) else { return }
            $0.style.shadows[i].color = $1.style.shadows[i].color
          }
        }
      }
    }
    return changes
  }
}

extension Tuning {
  /// Every value as it is built into the app. Presets of your own have no built-in value, so they
  /// stay as `keeping` has them.
  static func builtIn(keeping: Tuning) -> Tuning {
    var glass = GlassPresetLibrary.Snapshot()
    glass.presets += keeping.glass.presets.filter { !$0.isBuiltIn }
    return Tuning(tokens: [:], motion: [:], glass: glass)
  }

  /// Writes the files that hold something unsaved, and only those. Returns their names.
  @MainActor
  static func save() throws -> [String] {
    let now = current, file = saved
    var written: [String] = []
    if now.tokens != file.tokens || now.uses != file.uses {
      try TokenLibrary.shared.save(AppTokens.saved, to: AppTokens.file.url)
      written.append("component-tokens.json")
    }
    if now.motion != file.motion {
      try MotionLibrary.shared.save(AppMotion.all, to: MotionLibrary.sourceURL)
      written.append("motion-presets.json")
    }
    if now.glass != file.glass {
      try GlassPresetLibrary.shared.save()
      written.append("glass-presets.json")
    }
    if now.styles != file.styles {
      try StyleLibrary.shared.save(to: StyleFile.url)
      written.append("styles.json")
    }
    return written
  }
}

/// Where what's been changed in named styles is kept: `Resources/styles.json`.
enum StyleFile {
  static let url = PresetFile.url(checkedIn: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Resources/styles.json"))

  /// The checked-in file, else the one built in. A style or a token that's gone since is left out.
  @MainActor static func load() {
    let found = FileManager.default.fileExists(atPath: url.path) ? url : Bundle.module.url(forResource: "styles", withExtension: "json")
    guard let found, let data = try? Data(contentsOf: found) else { return }
    _ = try? load(data)
  }

  /// Returns what it couldn't use.
  @MainActor static func load(_ data: Data) throws -> [String] {
    try StyleLibrary.shared.load(data, tokens: .init(sizes: AppTokens.saved, colors: AppTokens.namedColors, texts: AppTokens.Text.all + KitTokens.texts))
  }
}
