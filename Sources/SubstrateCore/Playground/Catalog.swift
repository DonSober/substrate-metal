import Foundation
import ZeroKitComponents
import ZeroKitCore
import ZeroKitMotion
import ZeroKitStyle

/// The playground's categories, in its sidebar's order.
enum CatalogGroup: String, CaseIterable {
  case colors, type, spacing, sizes, radius, glass, motion, icons, primitives, components

  static let foundations: [CatalogGroup] = [.colors, .type, .spacing, .sizes, .radius, .glass, .motion, .icons]
  static let parts: [CatalogGroup] = [.primitives, .components]

  var name: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

  var about: String {
    switch self {
    case .colors: "Every color, and how strongly ink and white show in each place."
    case .type: "Every text style, and how paragraphs break into lines."
    case .spacing: "The space between things, and between an edge and what's in it."
    case .sizes: "How tall and wide things are, and how many are shown."
    case .radius: "Every corner."
    case .glass: "The named glass styles, and what each piece of glass is drawn in."
    case .motion: "The eight ways things move, the transitions that follow them, and how far and how late things go."
    case .icons: "Every icon the app draws."
    case .primitives: "ZeroKit's ready-made controls."
    case .components: "What the app is made of."
    }
  }

  /// The one a token is in, by its unit and its name.
  init(_ token: Token) {
    let name = token.name, last = name.split(separator: ".").last.map { $0.lowercased() } ?? ""
    func has(_ words: [String]) -> Bool { words.contains { last.contains($0) } }
    if name.hasPrefix("wrap.") || last == "textsize" {
      self = .type
    } else if ["ms", "×"].contains(token.unit) || has(["stagger", "spread", "drift", "travel"]) {
      self = .motion
    } else if token.unit.isEmpty {
      self = .colors
    } else if token.unit != "pt" {
      self = .sizes
    } else if has(["radius"]) {
      self = .radius
    } else if has(["gap", "inset", "outset", "padding", "offset", "centre"]) {
      self = .spacing
    } else {
      self = .sizes
    }
  }
}

/// One thing of the design system, which the playground shows alone.
@MainActor
struct CatalogItem {
  enum Kind {
    case color(ColorToken), strength(Token), text(TextToken), size(Token)
    case motion(MotionPreset), icon(CatalogIcon), glass(String)
    case primitive(Primitive), story(any ComponentStory)
  }

  let id: String
  let name: String
  let group: CatalogGroup
  /// What it's listed under.
  fileprivate(set) var heading: String
  /// The component a size belongs to.
  fileprivate(set) var owner: String?
  /// What it's for.
  let about: String
  let kind: Kind

  init(_ kind: Kind, id: String, name: String, in group: CatalogGroup, under heading: String, about: String) {
    (self.kind, self.id, self.name, self.group, self.heading, self.about) = (kind, id, name, group, heading, about)
  }

  /// What it is now, in a few characters.
  var value: String {
    switch kind {
    case .color(let color): Self.hex(color.value)
    case .strength(let token): "\(Int((token.value * 100).rounded()))%"
    case .text(let style): style.summary
    case .size(let token): token.formatted(token.value).replacingOccurrences(of: ".0 ", with: " ")
    case .motion(let preset): Self.timing(preset)
    case .icon(let icon): String(format: "%g pt", (Double(icon.size) * 10).rounded() / 10)
    case .glass(let id):
      switch GlassSurface.allCases.count(where: { GlassPresetLibrary.shared.presetID(for: $0) == id }) {
      case 0: "Not used"
      case 1: "1 surface"
      case let count: "\(count) surfaces"
      }
    case .primitive(let primitive): primitive.madeOf
    case .story:
      switch changes.count {
      case 0: "Only its parts' values"
      case 1: "1 value"
      case let count: "\(count) values"
      }
    }
  }

  /// Its value, after the component it belongs to if it isn't listed under it.
  func detail(namesOwner: Bool) -> String { owner.map { namesOwner && $0 != name ? "\($0) · \(value)" : value } ?? value }

  /// "0.25 s", "0.18 s, bounce 0.25", or what it follows.
  private static func timing(_ preset: MotionPreset) -> String {
    guard preset.follows == nil || preset.isException, case .spring(let p) = preset.spec.kind, let duration = p.visualDuration else { return preset.detail }
    let bounce = p.bounce ?? 0
    return String(format: "%.2f s", duration) + (bounce > 0 ? String(format: ", bounce %.2f", bounce) : "")
  }

  static func hex(_ color: SIMD4<Float>) -> String {
    func byte(_ v: Float) -> Int { Int((max(0, min(1, v)) * 255).rounded()) }
    let solid = String(format: "#%02X%02X%02X", byte(color.x), byte(color.y), byte(color.z))
    return color.w < 0.999 ? "\(solid) \(Int((color.w * 100).rounded()))%" : solid
  }

  /// Whether anything of it is among `changes`, which are `Change.id`s.
  func isChanged(in changes: Set<String>) -> Bool {
    guard !changes.isEmpty else { return false }
    if case .glass(let id) = kind { return changes.contains { $0 == "glass.\(id)" || $0.hasPrefix("glass.\(id).") } }
    return self.changes.contains(where: changes.contains)
  }

  /// The values it's made of, by `Change.id`.
  var changes: [String] {
    func ids(_ tokens: [Token]) -> [String] { tokens.map { "token.\($0.name)" } }
    return switch kind {
    case .color(let color): ids(color.parts)
    case .strength(let token), .size(let token): ids([token])
    case .text(let style): ids(style.parts)
    case .motion(let preset): ["motion.\(preset.name)"]
    case .icon, .glass: []
    case .primitive(let primitive): ids(primitive.sizes + primitive.states.flatMap(\.tokens))
    case .story(let story):
      ids(story.tokens + story.states.flatMap(\.tokens)) + story.swaps.inks.map { "use.\($0.name)" } + story.swaps.glass.map { "surface.\($0.rawValue)" }
    }
  }
}

/// Everything in the app's design system, found in the values it saves, the icons it has and the stories it tells. A new
/// token, text style, transition, preset or story is here without a line of its own.
@MainActor
final class Catalog {
  let shelf: StoryShelf
  /// All but the glass, whose presets come and go.
  private let fixed: [CatalogItem]
  private var glass: (revision: Int, items: [CatalogItem])?

  init(_ shelf: StoryShelf) {
    self.shelf = shelf
    fixed = Self.colors + Self.texts + Self.motions + Self.sizes(shelf) + Self.icons
      + Primitive.all.map { CatalogItem(.primitive($0), id: "primitives/\($0.id)", name: $0.name, in: .primitives, under: $0.heading, about: $0.about) }
      + StoryTier.allCases.flatMap { tier in
        shelf.listed.filter { $0.info.tier == tier }.map {
          CatalogItem(.story($0), id: "components/\($0.info.id)", name: $0.info.name.asWords, in: .components, under: Self.tiers[tier] ?? tier.rawValue, about: $0.info.description)
        }
      }
  }

  var items: [CatalogItem] {
    CatalogGroup.allCases.flatMap(items)
  }

  func items(in group: CatalogGroup) -> [CatalogItem] { group == .glass ? presets : fixed.filter { $0.group == group } }
  func item(_ id: String) -> CatalogItem? { fixed.first { $0.id == id } ?? presets.first { $0.id == id } }
  func item(for story: any ComponentStory) -> CatalogItem? { item("components/\(story.info.id)") }

  /// Those whose name, value or place has every word typed.
  func found(_ typed: String) -> [CatalogItem] {
    let words = typed.lowercased().split(whereSeparator: \.isWhitespace)
    return items.filter { item in
      var all = "\(item.name) \(item.id) \(item.heading) \(item.owner ?? "") \(item.value)"
      if case .story(let story) = item.kind { all += " \(story.info.name) " + story.info.covers.joined(separator: " ") }
      all = all.lowercased()
      return words.allSatisfy(all.contains)
    }
  }

  // MARK: What uses what

  /// What it can be seen at work in, the best to see it in first.
  func users(of item: CatalogItem) -> [CatalogItem] {
    switch item.kind {
    case .color(let color): stories { $0.paints.contains { $0.name == color.name } }
    case .strength(let token): stories { $0.paints.contains { $0.name == token.name } || $0.swaps.inks.contains { $0.picked == token.name } }
    case .text(let style): stories { $0.styles.contains { $0.name == style.name } } + primitives { $0.texts.contains { $0.name == style.name } }
    case .size(let token): stories { $0.tokens.contains(token) } + primitives { $0.sizes.contains(token) }
    case .motion(let preset): shelf.players(of: preset).compactMap { self.item(for: $0.story) }
    case .glass(let id): shelf.held.filter { $0.swaps.glass.contains { GlassPresetLibrary.shared.presetID(for: $0) == id } }.map {
        CatalogItem(.story($0), id: "held/\($0.info.id)", name: $0.info.name.asWords, in: .components, under: "", about: $0.info.description)
      } + stories { $0.swaps.glass.contains { GlassPresetLibrary.shared.presetID(for: $0) == id } }
    case .icon, .primitive, .story: []
    }
  }

  private func stories(_ isUser: (any ComponentStory) -> Bool) -> [CatalogItem] { shelf.listed.filter(isUser).compactMap(item) }
  private func primitives(_ isUser: (Primitive) -> Bool) -> [CatalogItem] { Primitive.all.filter(isUser).compactMap { item("primitives/\($0.id)") } }

  // MARK: Finding them

  private static let tiers: [StoryTier: String] = [.primitive: "Small parts", .component: "Components", .composite: "Made of components"]

  private static let colors: [CatalogItem] = {
    typealias P = AppTokens.Palette
    typealias H = AppTokens.HeatPalette
    @MainActor func colors(_ all: [ColorToken], _ heading: String) -> [CatalogItem] {
      all.map { CatalogItem(.color($0), id: "colors/\($0.name)", name: $0.label, in: .colors, under: heading, about: $0.help) }
    }
    @MainActor func strengths(_ all: [Token], _ heading: String) -> [CatalogItem] {
      all.map { CatalogItem(.strength($0), id: "colors/\($0.name)", name: $0.label, in: .colors, under: heading, about: $0.help) }
    }
    return colors(P.colors, "Colors") + colors(H.colors, "Heat map") + strengths(P.strengths, "Ink and white, by strength") + strengths(H.strengths, "Heat map ink")
  }()

  private static let texts: [CatalogItem] = [("The app", AppTokens.Text.all), ("Kit controls", KitTokens.texts)].flatMap { heading, styles in
    styles.map { CatalogItem(.text($0), id: "type/\($0.name)", name: $0.label, in: .type, under: heading, about: $0.help) }
  }

  /// Every other token, each under the component it belongs to.
  private static func sizes(_ shelf: StoryShelf) -> [CatalogItem] {
    let owners = Dictionary(shelf.listed.flatMap { story in story.tokens.map { ($0.name, story.info.name.asWords) } }) { first, _ in first }
    let all = AppTokens.sizes.map { ($0, owners[$0.name] ?? "Page") } + AppTokens.Wrapping.all.map { ($0, "Line breaks") }
      + KitTokens.sizes.map { ($0, "Kit controls") }
    let items = all.map { token, heading in
      let group = CatalogGroup(token)
      var item = CatalogItem(.size(token), id: "\(group.rawValue)/\(token.name)", name: token.label, in: group, under: heading, about: token.help)
      item.owner = heading
      return item
    }
    // A component's are together, wherever its story is listed. One with only a few has no heading to itself.
    return CatalogGroup.allCases.flatMap { group in
      let own = items.filter { $0.group == group }
      let byOwner = own.map(\.heading).uniqued.map { heading in own.filter { $0.heading == heading } }
      return byOwner.filter { $0.count > 2 }.flatMap(\.self) + byOwner.filter { $0.count <= 2 }.flatMap(\.self).map { item in
        var item = item
        item.heading = "Others"
        return item
      }
    }
  }

  private static let motions: [CatalogItem] = MotionToken.all.map {
    CatalogItem(.motion($0), id: "motion/\($0.name)", name: $0.label, in: .motion, under: "Tokens", about: "Moves everything that follows it.")
  } + MotionToken.all.flatMap { token in
    AppMotion.transitions.filter { $0.follows == token.name }.map {
      CatalogItem(.motion($0), id: "motion/\($0.name)", name: "\($0.group) · \($0.label)", in: .motion, under: "Follow \(token.label)",
                  about: "Moves as \(token.label) does, unless it's given a timing of its own.")
    }
  }

  private static let icons: [CatalogItem] = CatalogIcon.all.map(\.family).uniqued.flatMap { family in
    CatalogIcon.all.filter { $0.family == family }.map {
      CatalogItem(.icon($0), id: "icons/\($0.file)", name: $0.name, in: .icons, under: family, about: "Drawn from \($0.file).svg, tinted like text.")
    }
  }

  private var presets: [CatalogItem] {
    let library = GlassPresetLibrary.shared
    if let glass, glass.revision == library.revision { return glass.items }
    let items = library.presets.map {
      CatalogItem(.glass($0.id), id: "glass/\($0.id)", name: $0.name, in: .glass, under: $0.isBuiltIn ? "Built in" : "Yours",
                  about: "Every surface drawn in it changes with it.")
    }
    glass = (library.revision, items)
    return items
  }

  // MARK: Names

  /// What each token is called in the list of changes, by its name.
  private(set) lazy var names: [String: String] = {
    var names: [String: String] = [:]
    for story in shelf.listed {
      for token in story.tokens { names[token.name] = "\(story.info.name.asWords) · \(token.label)" }
      for style in story.states {
        for token in style.tokens { names[token.name] = "\(story.info.name.asWords) · \(style.title(of: token))" }
      }
    }
    for color in AppTokens.namedColors {
      for part in color.parts { names[part.name] = "\(color.label) · \(part.label)" }
    }
    for strength in AppTokens.strengths { names[strength.name] = "\(strength.label) · Strength" }
    for style in AppTokens.Text.all + KitTokens.texts {
      for part in style.parts { names[part.name] = "\(style.label) · \(part.label)" }
    }
    for token in AppTokens.Page.all where names[token.name] == nil { names[token.name] = "Page · \(token.label)" }
    for token in KitTokens.sizes { names[token.name] = "Kit · \(token.label)" }
    for style in KitTokens.States.all {
      for token in style.tokens { names[token.name] = "Kit · \(style.title(of: token))" }
    }
    return names
  }()
}

extension String {
  /// A type's name as words: "DocRow" is "Doc row".
  var asWords: String {
    var words = "", last: Character?
    for letter in self {
      if letter.isUppercase, last?.isLowercase == true { words += " " + letter.lowercased() } else { words.append(letter) }
      last = letter
    }
    return words
  }
}

extension Array where Element: Hashable {
  /// Each once, where it first was.
  var uniqued: [Element] {
    var seen = Set<Element>()
    return filter { seen.insert($0).inserted }
  }
}
