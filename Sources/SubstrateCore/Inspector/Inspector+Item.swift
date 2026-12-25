import CoreGraphics
import ZeroKitCore
import ZeroKitMotion
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

// What the panel holds for the thing that's open by itself in the playground: only what it has, each section with something in it.

extension Inspector {
  func sections(for item: CatalogItem) -> [InspectorSection] {
    switch item.kind {
    case .color, .strength: return [.color]
    case .text: return [.text]
    case .size(let token): return [Self.section(of: token)]
    case .motion: return [.motion]
    case .icon: return [.content]
    case .glass: return [.lens, .frost, .color, .edge, .shadow, .behind, .used]
    case .primitive(let primitive):
      let kinds = Set(primitive.sizes.map(Self.section))
      return [.layout, .shape].filter(kinds.contains) + (primitive.texts.isEmpty ? [] : [.text]) + (primitive.states.isEmpty ? [] : [.states])
    case .story(let story):
      let kinds = Set(story.tokens.map(Self.section))
      var sections: [InspectorSection] = story.controls.isEmpty ? [] : [.content]
      if kinds.contains(.layout) || !story.parts.isEmpty { sections.append(.layout) }
      if kinds.contains(.shape) || !story.swaps.glass.isEmpty { sections.append(.shape) }
      if kinds.contains(.color) || !story.paints.isEmpty || !story.swaps.inks.isEmpty { sections.append(.color) }
      if kinds.contains(.text) || !story.styles.isEmpty { sections.append(.text) }
      if !story.states.isEmpty { sections.append(.states) }
      if kinds.contains(.motion) || !story.motions.isEmpty { sections.append(.motion) }
      return sections
    }
  }

  func rows(_ form: InspectorForm, _ section: InspectorSection, _ item: CatalogItem) {
    switch item.kind {
    case .color(let color):
      colorRows(form, color)
      form.token(color.l)
      form.token(color.c)
    case .strength(let token), .size(let token): form.token(token)
    case .text(let style):
      for part in style.parts { form.token(part, label: part.choices.isEmpty ? nil : "") }
    case .motion(let preset): motionRows(form, preset)
    case .icon(let icon):
      let preview = host.preview()
      form.slider("icon.size", "Size", preview.iconSize, 8...240, help: "How large it's shown here. The app draws it at its own size.") { preview.iconSize = $0 }
      form.choice("icon.ink", "Ink", preview.iconInks.map(\.name), preview.iconInk, help: "What it's shown in here. In the app it takes the ink of what it's in.") { preview.iconInk = $0 }
      form.readout("icon.own", "In the app", item.value, help: "The size the app draws it at.")
      form.readout("icon.file", "File", "\(icon.file).svg", help: "In Sources/Substrate/Resources/Icons.")
    case .glass(let id): glassRows(form, section, id)
    case .primitive(let primitive):
      switch section {
      case .text: textRows(form, primitive.texts)
      case .states: stateRows(form, primitive.states) { [self] in part(drawnAs: $0) }
      default: for token in primitive.sizes where Self.section(of: token) == section { form.token(token) }
      }
    case .story(let story): rows(form, section, story)
    }
  }

  /// A control of the open kit's that a state's values are for, to hold in it.
  private func part(drawnAs style: StateStyle) -> PartRef? {
    var first: PartRef?, found: PartRef?
    host.elements()?.tree?.roots.forEach {
      $0.forEach { node in
        guard let part = node.part else { return }
        first = first ?? part
        var states = node.button.map { $0.states ?? $0.kind.style }
        if case .style(let look) = node.look { states = look.tunedStates }
        if states === style { found = found ?? part }
      }
    }
    return found ?? first
  }

  // MARK: Motion

  private func motionRows(_ form: InspectorForm, _ preset: MotionPreset) {
    let preview = host.preview()
    presetRows(form, preset) { [self] in host.open("motion/\($0.name)") }
    form.b.caption("Here")
    form.slider("motion.speed", "Playback speed", preview.speed, 0.1...1, step: 0.05, help: "How fast this page plays. The app keeps its own speed.", format: { String(format: "%.2f×", $0) }) {
      preview.speed = $0
    }
    let followers = AppMotion.transitions.filter { $0.follows == preset.name }
    guard !followers.isEmpty else { return }
    form.b.caption("Followed by")
    for follower in followers {
      form.listRow("motion.open.\(follower.name)", "\(follower.group) · \(follower.label)", detail: follower.isException ? "Its own" : "", help: "Opens it.") { [self] in host.open("motion/\(follower.name)") }
    }
  }

  /// A transition's curve and timing, and whether it follows a token.
  func presetRows(_ form: InspectorForm, _ preset: MotionPreset, tune: @escaping (MotionPreset) -> Void) {
    form.cover(["motion.\(preset.name)"])
    if let token = MotionToken.followed(by: preset) {
      let follows = !preset.isException
      form.choice("motion.follow", nil, ["Follow \(token.label)", "Its own"], follows ? 0 : 1,
                  help: "Following, it moves as the token does, and tuning the token moves it. Its own starts from there.") {
        if $0 == 0 { MotionLibrary.shared.reset(preset) } else { MotionLibrary.shared.set(preset.spec, for: preset) }
      }
      if follows {
        return form.buttons([("motion.token", "Tune \(token.label)", "Opens the token, which moves everything that follows it.", .plain, { tune(token) })])
      }
    }
    form.transition(preset)
  }

  // MARK: What a component shows

  /// A story's own controls: what it shows, and in what state. None of it is saved.
  func contentRows(_ form: InspectorForm, _ story: any ComponentStory) {
    var buttons: [InspectorForm.Button] = []
    func flush() {
      if !buttons.isEmpty { form.buttons(buttons) }
      buttons = []
    }
    for control in story.controls {
      let key = "content.\(control.key)", set: (Double) -> Void = { story.set(control.key, to: $0) }
      switch control.kind {
      case .button: buttons.append((key, control.label, control.help, .plain, { set(1) }))
      case .slider(let range, let step, let format):
        flush()
        form.slider(key, control.label, control.value, range, step: step, help: control.help, format: format, set)
      case .choice(let options, let showsLabel):
        flush()
        form.choice(key, showsLabel ? control.label : nil, options, Int(control.value), help: control.help) { set(Double($0)) }
      }
    }
    flush()
    if let note = story.note { form.note(note) }
  }
}
