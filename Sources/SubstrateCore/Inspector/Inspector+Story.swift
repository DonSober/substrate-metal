import CoreGraphics
import ZeroKitCore
import ZeroKitMotion
import ZeroKitStyle
import ZeroKitUI

// What the panel holds for a piece of a screen the app draws by hand: what its story says it's made of. These are the app's
// saved values, the same ones the playground tunes.

extension Inspector {
  /// Which section a value of a story's own is in, so that each is in one.
  static func section(of token: Token) -> InspectorSection {
    switch CatalogGroup(token) {
    case .radius: .shape
    case .motion: .motion
    case .colors: .color
    case .type: .text
    default: .layout
    }
  }

  private func own(_ section: InspectorSection, _ story: any ComponentStory) -> [Token] { story.tokens.filter { Self.section(of: $0) == section } }

  /// How far and how late its pieces move, beside its transitions.
  func timingRows(_ form: InspectorForm, _ story: any ComponentStory) {
    for token in own(.motion, story) { form.token(token) }
  }

  func rows(_ form: InspectorForm, _ section: InspectorSection, _ story: any ComponentStory) {
    switch section {
    case .content: contentRows(form, story)
    case .layout:
      let tokens = own(.layout, story)
      for token in tokens { form.token(token) }
      if tokens.isEmpty { form.note("Its parts have the sizes.") }
      let parts = story.parts.compactMap(host.story)
      if !parts.isEmpty { form.b.caption("Made of") }
      for part in parts {
        form.listRow("part.\(part.info.id)", part.info.name, help: "Picks this part, to change its own values.",
                     covers: part.tokens.map { "token.\($0.name)" }) { [self] in pick(part: part) }
      }
    case .shape:
      let radii = own(.shape, story)
      for token in radii { form.token(token) }
      for surface in story.swaps.glass { glassRow(form, surface) }
      if radii.isEmpty, story.swaps.glass.isEmpty { form.note("It has no corners or glass of its own.") }
    case .color:
      for paint in story.paints { paintRow(form, paint) }
      for use in story.swaps.inks { inkRow(form, use) }
      let strengths = own(.color, story)
      for token in strengths { form.token(token) }
      if story.paints.isEmpty, story.swaps.inks.isEmpty, strengths.isEmpty { form.note("It has no colors of its own.") }
    case .text:
      let tokens = own(.text, story)
      textRows(form, story.styles)
      for token in tokens { form.token(token) }
      if story.styles.isEmpty, tokens.isEmpty { form.note("It has no text of its own.") }
    case .states:
      if story.states.isEmpty { form.note("It looks the same in every state.") }
      stateRows(form, story.states)
    default: break
    }
  }

  func textRows(_ form: InspectorForm, _ styles: [TextToken]) {
    for style in styles {
      group(form, "text.\(style.name)", style.label, detail: style.summary, help: style.help, covers: style.parts.map { "token.\($0.name)" }) {
        for part in style.parts { form.token(part, label: part.choices.isEmpty ? nil : "") }
      }
    }
  }

  /// The looks of its controls, state by state. `part`: one drawn in a look, to hold in the state picked.
  func stateRows(_ form: InspectorForm, _ states: [StateStyle], part: (StateStyle) -> PartRef? = { _ in nil }) {
    guard let style = states.first(where: { $0.id == storyState }) ?? states.first else { return }
    if states.count > 3 {
      for other in states {
        form.listRow("tuned.part.\(other.id)", other.name, isSelected: other === style, help: "Which of its controls to change.", covers: other.tokens.map { "token.\($0.name)" }) { [self] in
          storyState = other.id
        }
      }
      form.b.space(DialStyle.gap)
    } else if states.count > 1 {
      form.choice("tuned.part", nil, states.map(\.name), states.firstIndex { $0 === style } ?? 0, help: "Which of its controls to change.") { [self] in
        storyState = states[$0].id
      }
    }
    tunedRows(form, style, part: part(style))
  }

  private func paintRow(_ form: InspectorForm, _ paint: StoryPaint) {
    switch paint {
    case .strength(let token): form.token(token, label: paint.label)
    case .color(let color):
      group(form, "color.\(color.name)", color.label, detail: "", swatch: color.value, help: "\(color.help) A change shows everywhere it's used.",
            covers: color.parts.map { "token.\($0.name)" }) {
        colorRows(form, color)
      }
    }
  }

  func colorRows(_ form: InspectorForm, _ color: ColorToken) {
    let library = TokenLibrary.shared
    form.cover(color.parts.map { "token.\($0.name)" })
    form.color("color.\(color.name)", color.label, .init(l: color.l.value, c: color.c.value, h: color.h.value, alpha: color.alpha?.value ?? 1),
               hasAlpha: color.alpha != nil) { value, isAlphaOnly in
      if isAlphaOnly { return color.alpha.map { library.set(value.alpha, for: $0) } ?? () }
      for (token, value) in [(color.l, value.l), (color.c, value.c), (color.h, value.h)] where token.value != value { library.set(value, for: token) }
    }
  }

  private func inkRow(_ form: InspectorForm, _ use: InkUse) {
    let picked = use.picked
    group(form, "ink.\(use.name)", use.label, detail: use.inks.choices.first { $0.token == picked }?.label ?? "", swatch: use.color, help: use.help, covers: ["use.\(use.name)"]) {
      for choice in use.inks.choices {
        form.listRow("ink.\(use.name).\(choice.token)", choice.label, isSelected: choice.token == picked, help: "Draws it in this strength.") {
          TokenLibrary.shared.set(use: use, to: choice.token)
        }
      }
    }
  }

  private func glassRow(_ form: InspectorForm, _ surface: GlassSurface) {
    let library = GlassPresetLibrary.shared, picked = library.presetID(for: surface)
    group(form, "glass.\(surface.rawValue)", surface.label, detail: library.preset(picked)?.name ?? "",
          help: "Which glass this piece is made of.", covers: ["surface.\(surface.rawValue)"]) {
      for preset in library.presets {
        form.listRow("glass.\(surface.rawValue).\(preset.id)", preset.name, isSelected: preset.id == picked, help: "Draws it in this glass.") {
          library.assign(preset.id, to: surface)
        }
      }
      if let preset = library.preset(picked) {
        form.buttons([("glass.\(surface.rawValue).tune", "Tune \(preset.name)", "Opens this glass in the playground.", .plain, { [self] in host.open("glass/\(preset.id)") })])
      }
    }
  }
}
