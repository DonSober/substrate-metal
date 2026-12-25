import CoreGraphics
import ZeroKitCore
import ZeroKitMotion

// What the panel holds for a piece of a screen the app draws by hand: what its story says it's made of. These are the app's
// saved values, the same ones the component browser tunes.

extension Inspector {
  /// Which section a value of a story's own is in, so that each is in one.
  static func section(of token: Token) -> InspectorSection {
    if ShapeKind(token) == .radius { return .shape }
    if ["ms", "×"].contains(token.unit) || ["Stagger", "Spread"].contains(where: token.name.hasSuffix) { return .motion }
    return token.unit.isEmpty ? .color : .layout
  }

  private func own(_ section: InspectorSection, _ story: any ComponentStory) -> [Token] { story.tokens.filter { Self.section(of: $0) == section } }

  /// How far and how late its pieces move, beside its transitions.
  func timingRows(_ form: InspectorForm, _ story: any ComponentStory) {
    for token in own(.motion, story) { form.token(token) }
  }

  func rows(_ form: InspectorForm, _ section: InspectorSection, _ story: any ComponentStory) {
    switch section {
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
      for style in story.styles {
        group(form, "text.\(style.name)", style.label, detail: style.summary, help: style.help, covers: style.parts.map { "token.\($0.name)" }) {
          for part in style.parts { form.token(part, label: part.choices.isEmpty ? nil : "") }
        }
      }
      if story.styles.isEmpty { form.note("It has no text of its own.") }
    case .states:
      guard let style = story.states.first(where: { $0.id == storyState }) ?? story.states.first else { return form.note("It looks the same in every state.") }
      if story.states.count > 3 {
        for other in story.states {
          form.listRow("tuned.part.\(other.id)", other.name, isSelected: other === style, help: "Which of its controls to change.", covers: other.tokens.map { "token.\($0.name)" }) { [self] in
            storyState = other.id
          }
        }
        form.b.space(DialStyle.gap)
      } else if story.states.count > 1 {
        form.choice("tuned.part", nil, story.states.map(\.name), story.states.firstIndex { $0 === style } ?? 0, help: "Which of its controls to change.") { [self] in
          storyState = story.states[$0].id
        }
      }
      tunedRows(form, style)
    case .motion, .changes: break
    }
  }

  private func paintRow(_ form: InspectorForm, _ paint: StoryPaint) {
    switch paint {
    case .strength(let token): form.token(token, label: paint.label)
    case .color(let color):
      group(form, "color.\(color.name)", color.label, detail: "", swatch: color.value, help: "\(color.help) A change shows everywhere it's used.",
            covers: color.parts.map { "token.\($0.name)" }) {
        let library = TokenLibrary.shared
        form.color("color.\(color.name)", color.label, .init(l: color.l.value, c: color.c.value, h: color.h.value, alpha: color.alpha?.value ?? 1),
                   hasAlpha: color.alpha != nil) { value, isAlphaOnly in
          if isAlphaOnly { return color.alpha.map { library.set(value.alpha, for: $0) } ?? () }
          for (token, value) in [(color.l, value.l), (color.c, value.c), (color.h, value.h)] where token.value != value { library.set(value, for: token) }
        }
      }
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
          help: "Which glass this piece is made of. Material, in the component browser, tunes each.", covers: ["surface.\(surface.rawValue)"]) {
      for preset in library.presets {
        form.listRow("glass.\(surface.rawValue).\(preset.id)", preset.name, isSelected: preset.id == picked, help: "Draws it in this glass.") {
          library.assign(preset.id, to: surface)
        }
      }
    }
  }
}
