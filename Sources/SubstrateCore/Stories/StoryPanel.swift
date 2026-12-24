import CoreGraphics
import Foundation
import SubstrateMotion
import ZeroKitCore
import ZeroKitUIAdapter

/// Part of a story's panel: a folder, or rows that are always there.
@MainActor
struct PanelSection {
  /// The folder's hit id ("cb.folder.tokens"); nil for rows outside a folder.
  var folder: String? = nil
  var title = ""
  let rows: (DialBuilder) -> Void
}

/// What a story's panel asked for, after the browser has taken what's its own.
enum PanelEvent {
  /// A button or a row.
  case press(String)
  /// One of a row's options, by index.
  case choose(String, Int)
  /// A slider being dragged.
  case set(String, Double)
  /// A slider's value, typed.
  case typed(String, Double)
  /// A dragged slider let go.
  case commit(String)
}

/// What a story chooses among named things, each with its default.
struct Swaps {
  /// The pieces of glass it draws, whose presets its panel picks.
  var glass: [GlassSurface] = []
  /// The text and icons whose ink strength its panel picks.
  var inks: [InkUse] = []
}

/// What the browser lends every story: the state its panels share.
@MainActor
final class StoryHost {
  let settings: StageSettings
  let panel: PanelControls
  /// Whether the stage reduces motion: as set in its Stage folder, else as the system does.
  let reduceMotion: () -> Bool
  /// The colours and text styles showing their parts, and surfaces showing their presets, by name.
  var openRows: Set<String> = []
  /// What each story's States folder has picked, by story.
  var picks: [String: StatePick] = [:]
  /// The last thing a component's panel did.
  var status: String?
  /// The stage's playback speed.
  var speed = 1.0
  /// Hands text to the clipboard (set by the platform layer).
  var copy: ((String) -> Void)?
  /// The panel's visible box, for a row that draws its own control in it.
  var clip: CGRect = .zero
  /// Opens Type on a text style, with the story that asked on its canvas.
  var showText: (String) -> Void = { _ in }
  /// Opens Color on a colour or ink strength, with the story that asked on its canvas.
  var showColor: (String) -> Void = { _ in }
  /// Opens a transition by name in the Motion story.
  var showMotion: (String) -> Void = { _ in }
  /// Opens Material on the piece that draws a piece of glass.
  var showMaterial: (GlassSurface) -> Void = { _ in }
  /// The story with an id, and going to it.
  var storyNamed: (String) -> (any ComponentStory)? = { _ in nil }
  var showStory: (String) -> Void = { _ in }
  /// Opens a folder of the panel, for a value picked outside it.
  var openFolder: (String) -> Void = { _ in }

  init(settings: StageSettings, panel: PanelControls, reduceMotion: @escaping () -> Bool) {
    self.settings = settings
    self.panel = panel
    self.reduceMotion = reduceMotion
  }
}

/// Where a story draws this frame.
@MainActor
struct StoryFrame {
  /// Everything right of the sidebar.
  let area: CGRect
  /// Where the browser puts the story's panel.
  let panel: CGRect
  let zoom: StageZoom
  /// Where the pointer is on the canvas.
  let pointer: CGPoint?
  /// The hit under it, from the last frame.
  let hovered: String?
}

// MARK: - A component on a stage

/// What every story that's one component on a stage does: its heading and stage, and a panel built
/// from what it declares.
extension ComponentStory {
  var panelID: String { "cb.panel" }
  var followsPlaybackSpeed: Bool { true }
  var pressedControl: String? { nil }
  var selection: String? { nil }

  var hasUnsaved: Bool {
    tokens.contains(where: TokenLibrary.shared.isUnsaved)
      || states.contains { $0.tokens.contains(where: TokenLibrary.shared.isUnsaved) }
      || swaps.glass.contains(where: GlassPresetLibrary.shared.isUnsaved)
      || swaps.inks.contains(where: TokenLibrary.shared.isUnsaved)
  }

  /// The glass its panel picks presets for: what it draws, less what its parts do, whose panels do.
  func ownGlass(_ part: (String) -> (any ComponentStory)?) -> [GlassSurface] {
    let theirs = Set(parts.compactMap(part).flatMap(\.swaps.glass))
    return swaps.glass.filter { !theirs.contains($0) }
  }

  func restore(selection: String, _ host: StoryHost) {}
  func shown() {}
  func endTextEditing() {}
  func beginMove(at point: CGPoint, zoom: StageZoom) -> Bool { false }

  func drawStage(_ ctx: RenderContext, _ frame: StoryFrame, _ host: StoryHost) -> [DialHit] {
    let area = frame.area
    let stage = CGRect(x: area.minX + 24, y: area.minY + 16, width: max(120, frame.panel.minX - area.minX - 48),
                       height: area.height - 32)
    drawHeading(ctx, stage)
    let canvas = stage.insetBy(dx: 0, dy: 40).offsetBy(dx: 0, dy: 20)
    frame.zoom.draw(ctx, in: canvas) {
      let narrow = host.settings.stage(in: canvas)
      if narrow.width < canvas.width {
        for x in [narrow.minX - 1, narrow.maxX] {
          ctx.addRect(CGRect(x: x, y: narrow.minY, width: 1, height: narrow.height), fill: DialStyle.border)
        }
      }
      host.settings.draw(ctx) { draw(in: ctx, stage: narrow, pointer: frame.zoom.stagePoint(frame.pointer)) }
    }
    drawNote(ctx, canvas)
    return []
  }

  private func drawHeading(_ ctx: RenderContext, _ stage: CGRect) {
    let scale = CGFloat(ctx.scale)
    _ = ctx.drawText(info.name, xPt: Float(stage.minX), yPt: DialStyle.top(centringCapsOn: stage.minY + 14, size: 15, scale: scale),
                     role: .systemSemibold, sizePt: 15, color: DialStyle.textPrimary)
    _ = ctx.drawText(info.description, xPt: Float(stage.minX),
                     yPt: DialStyle.top(centringCapsOn: stage.minY + 36, size: 13, scale: scale),
                     role: .systemMedium, sizePt: 13, color: DialStyle.textLabel, maxWidthPt: stage.width)
  }

  private func drawNote(_ ctx: RenderContext, _ canvas: CGRect) {
    guard let note else { return }
    let width = ctx.atlas.measureWidth(text: note, role: .systemMedium, sizePt: 12)
    _ = ctx.drawText(note, xPt: Float((canvas.midX - width / 2).rounded()),
                     yPt: DialStyle.top(centringCapsOn: canvas.maxY - 26, size: 12, scale: CGFloat(ctx.scale)),
                     role: .systemMedium, sizePt: 12, color: DialStyle.textSecondary)
  }

  // MARK: Input

  func canvasPointerMoved(to point: CGPoint?, overSidebar: Bool, zoom: StageZoom) {
    pointerMoved(to: zoom.stagePoint(point))
  }

  /// Returns whether the story holds the press, so it hears of the drag and the release.
  func canvasPress(at point: CGPoint, in area: CGRect, zoom: StageZoom, hits: [DialHit]) -> Bool {
    guard let p = zoom.stagePoint(point) else { return false }
    press(at: p)
    return true
  }

  func canvasDragged(to point: CGPoint, held: Bool, zoom: StageZoom, hits: [DialHit]) {
    if held { dragged(to: zoom.content(point)) }
  }

  func canvasReleased(at point: CGPoint, held: Bool) {
    if held { released() }
  }

  // MARK: Panel

  func sections(_ ctx: RenderContext, _ host: StoryHost) -> [PanelSection] {
    let controls = controls, tokens = tokens, motions = motions, paints = paints, styles = styles
    let surfaces = ownGlass(host.storyNamed), inks = swaps.inks
    var sections = [PanelSection { [self] b in
      b.title(info.name, note: info.tier.rawValue)
      if !tokens.isEmpty || !states.isEmpty {
        b.buttons([(id: "cb.copy", label: "Copy", style: .plain)])
        if let status = host.status { b.note(status) }
      }
    }]
    if !controls.isEmpty {
      sections.append(PanelSection(folder: "cb.folder.content", title: "Content") { b in
        for (i, c) in controls.enumerated() {
          switch c.kind {
          case .button:
            // The first of a run draws the whole row.
            if i > 0, case .button = controls[i - 1].kind { continue }
            let run = controls[i...].prefix { if case .button = $0.kind { true } else { false } }
            b.buttons(run.map { (id: "cb.\($0.key)", label: $0.label, style: .plain) })
          case .slider(let range, let step, let format):
            b.slider("cb.\(c.key)", c.label, value: c.value, range: range, step: step, format: format)
          case .choice(let options, let showsLabel):
            b.segmented("cb.\(c.key)", showsLabel ? c.label : nil, options: options, selected: Int(c.value))
          }
        }
      })
    }
    if !states.isEmpty {
      sections.append(PanelSection(folder: "cb.folder.states", title: "States") { [self] b in stateRows(b, host) })
    }
    sections.append(PanelSection(folder: "cb.folder.stage", title: "Stage") { b in
      let settings = host.settings
      b.segmented("cb.stage.width", "Width", options: StageSettings.widths.map { "\(Int($0))" } + ["Full"],
                  selected: settings.width.flatMap(StageSettings.widths.firstIndex) ?? StageSettings.widths.count)
      b.segmented("cb.stage.reduceMotion", "Reduce motion", options: ["Off", "On"], selected: host.reduceMotion() ? 1 : 0)
      b.segmented("cb.stage.reduceTransparency", "Reduce transparency", options: ["Off", "On"],
                  selected: settings.reduceTransparency ?? ctx.reduceTransparency ? 1 : 0)
    })
    if !surfaces.isEmpty {
      sections.append(PanelSection(folder: "cb.folder.glass", title: "Glass") { [self] b in
        for surface in surfaces { surfaceRow(b, surface, host) }
      })
    }
    if !tokens.isEmpty {
      sections.append(PanelSection(folder: "cb.folder.tokens", title: "Tokens") { [self] b in
        for token in tokens { tokenRow(b, token) }
      })
    }
    let parts = parts.compactMap(host.storyNamed)
    if !parts.isEmpty {
      sections.append(PanelSection(folder: "cb.folder.parts", title: "Made of") { b in
        for part in parts {
          b.listRow("cb.part.\(part.info.id)", part.info.name, detail: "", selected: false,
                    modified: part.hasUnsaved)
        }
      })
    }
    if !inks.isEmpty {
      sections.append(PanelSection(folder: "cb.folder.ink", title: "Ink") { [self] b in
        for use in inks { inkRow(b, use, host) }
      })
    }
    if !paints.isEmpty {
      sections.append(PanelSection(folder: "cb.folder.colour", title: "Color") { b in
        for paint in paints {
          b.listRow("cb.color.\(paint.name)", paint.label, detail: "", selected: false,
                    modified: paint.tokens.contains(where: TokenLibrary.shared.isUnsaved), swatch: paint.swatch)
        }
      })
    }
    if !styles.isEmpty {
      sections.append(PanelSection(folder: "cb.folder.text", title: "Text") { b in
        for style in styles {
          b.listRow("cb.text.\(style.name)", style.label, detail: style.summary, selected: false,
                    modified: style.parts.contains(where: TokenLibrary.shared.isUnsaved))
        }
      })
    }
    if !motions.isEmpty {
      sections.append(PanelSection(folder: "cb.folder.motion", title: "Motion") { b in
        b.slider("cb.speed", "Playback speed", value: host.speed, range: 0.1...1, step: 0.05) { String(format: "%.2f×", $0) }
        for preset in motions {
          b.listRow("cb.motion.\(preset.name)", preset.label, detail: MotionView.summary(preset.spec), selected: false,
                    modified: MotionLibrary.shared.isUnsaved(preset))
        }
      })
    }
    return sections
  }

  /// A label with a dot after it while any of its values is unsaved.
  private func marked(_ label: String, _ tokens: [Token]) -> String {
    tokens.contains(where: TokenLibrary.shared.isUnsaved) ? "\(label) •" : label
  }

  /// A surface's preset, opening into the presets to pick from.
  private func surfaceRow(_ b: DialBuilder, _ surface: GlassSurface, _ host: StoryHost) {
    let library = GlassPresetLibrary.shared
    let picked = library.presetID(for: surface), key = "glass.\(surface.rawValue)"
    let label = library.isUnsaved(surface) ? "\(surface.label) •" : surface.label
    if b.disclosure("cb.open.\(key)", label, detail: library.preset(picked)?.name ?? "", open: host.openRows.contains(key)) {
      for preset in library.presets {
        b.listRow("cb.glass.\(surface.rawValue).\(preset.id)", preset.name,
                  detail: preset.id == surface.defaultPreset ? "default" : "", selected: preset.id == picked, modified: false)
      }
      b.listRow("cb.material.\(surface.rawValue)", "Tune in Material", detail: "", selected: false, modified: false)
      b.space(DialStyle.gap)
    }
  }

  /// The strength a text or an icon is drawn in, opening into the ones to pick from.
  private func inkRow(_ b: DialBuilder, _ use: InkUse, _ host: StoryHost) {
    let picked = use.picked, key = "ink.\(use.name)"
    let label = TokenLibrary.shared.isUnsaved(use) ? "\(use.label) •" : use.label
    let name = AppTokens.Inks.choices.first { $0.token == picked }?.label ?? ""
    if b.disclosure("cb.open.\(key)", label, detail: name, swatch: use.color, open: host.openRows.contains(key)) {
      for choice in AppTokens.Inks.choices {
        b.listRow("cb.inkset.\(use.name):\(choice.token)", choice.label,
                  detail: choice.token == use.fallback ? "default" : "", selected: choice.token == picked, modified: false)
      }
      b.space(DialStyle.gap)
    }
  }

  // MARK: States

  /// The control and state picked in its States folder: until one is, its first control, live.
  func pick(_ host: StoryHost) -> (style: StateStyle, phase: PartPhase?)? {
    let pick = host.picks[info.id]
    guard let style = states.first(where: { $0.id == pick?.style }) ?? states.first else { return nil }
    return (style, pick?.phase)
  }

  func pick(_ pick: StatePick, _ host: StoryHost) {
    host.picks[info.id] = pick
    if pick.phase != nil, let style = states.first(where: { $0.id == pick.style }) { prepare(for: style) }
  }

  /// The states to pick from, as rows of buttons: what the control is, then what's being done to it. A few
  /// fit in one row.
  private static func phaseRows(_ style: StateStyle) -> [[PartPhase?]] {
    let own: [PartPhase?] = [nil, .rest] + style.phases.filter { $0 == .on || $0 == .disabled }
    let input: [PartPhase?] = style.phases.filter { $0 != .on && $0 != .disabled }
    return own.count + input.count > 4 ? [own, input] : [own + input]
  }

  private func stateRows(_ b: DialBuilder, _ host: StoryHost) {
    guard let (style, phase) = pick(host) else { return }
    if states.count > 1 {
      b.segmented("cb.state.part", nil, options: states.map(\.name), selected: states.firstIndex { $0 === style } ?? 0)
    }
    let rows = Self.phaseRows(style)
    for (i, row) in rows.enumerated() {
      b.segmented(i == 0 ? "cb.state.phase" : "cb.state.phase2", nil, options: row.map { $0.map(style.label) ?? "Live" },
                  selected: row.firstIndex(of: phase) ?? -1,
                  cornerRadii: rows.count == 1 ? nil : i == 0 ? DialStyle.topRadii : DialStyle.bottomRadii,
                  joinsBelow: i < rows.count - 1)
    }
    guard let phase else { return b.note("Pick a state to hold it there and tune it.") }
    if phase == .rest, case .use(let use) = style.restInk {
      b.readout("cb.state.ink", "Ink", "\(AppTokens.Inks.choices.first { $0.token == use.picked }?.label ?? ""), picked in Ink")
    }
    var hasRows = false
    for property in style.properties {
      guard let token = style.token(property, phase) else { continue }
      hasRows = true
      let settled = style.settled(property, in: phase), isSet = settled.from == phase
      b.slider("cb.token.\(token.name)", marked(token.label, [token]), value: settled.value, range: token.range, step: token.step,
               source: isSet ? nil : "From \(style.label(settled.from))",
               reset: isSet && phase != .rest ? ("cb.state.reset.\(token.name)", "Reset \(token.label)") : nil,
               format: token.formatted)
    }
    if phase == .rest, !hasRows { b.note("At rest it's drawn as the rest of this panel has it.") }
  }

  private func tokenRow(_ b: DialBuilder, _ token: Token) {
    let id = "cb.token.\(token.name)", label = marked(token.label, [token])
    if token.choices.isEmpty {
      b.slider(id, label, value: token.value, range: token.range, step: token.step, format: token.formatted)
    } else {
      b.segmented(id, label, options: token.choices.map(token.formatted), selected: token.choices.firstIndex(of: token.value) ?? -1)
    }
  }

  func help(_ id: String, _ host: StoryHost) -> String? {
    if id.hasPrefix("cb.open.glass.") { return "Which preset this piece of glass is drawn in. Tune presets in Material." }
    if id.hasPrefix("cb.open.ink.") {
      return swaps.inks.first { "cb.open.ink.\($0.name)" == id }.map { "\($0.help) Pick which ink strength it takes." }
    }
    if id.hasPrefix("cb.inkset.") { return "Draws it in this strength, here and in the app. Color tunes the strength." }
    if id.hasPrefix("cb.color.") { return "Opens the Color view on this, with this component on its canvas." }
    if id.hasPrefix("cb.text.") { return "Opens the Type view on this style, with this component on its canvas." }
    if id.hasPrefix("cb.part.") { return "Opens its story, where its own values are tuned." }
    if id.hasPrefix("cb.motion.") { return "Opens this transition in the Motion story." }
    if id.hasPrefix("cb.material.") { return "Opens the Material view on this piece of glass, where its preset is tuned." }
    if id.hasPrefix("cb.glass.") { return "Draws it in this preset, here and in the app." }
    if id.hasPrefix("cb.token.") { return token(id)?.help }
    return controls.first { "cb.\($0.key)" == id }?.help ?? PanelHelp.browser(id)
  }

  // MARK: Panel events

  /// The token a panel row tunes.
  private func token(_ id: String) -> Token? {
    guard id.hasPrefix("cb.token.") else { return nil }
    let name = id.dropFirst("cb.token.".count)
    return tokens.first { $0.name == name } ?? states.lazy.flatMap(\.tokens).first { $0.name == name }
  }

  func handle(_ event: PanelEvent, _ host: StoryHost) {
    switch event {
    case .press(let id): press(row: id, host)
    case .choose("cb.state.part", let i): pick(StatePick(style: states[i].id, phase: nil), host)
    case .choose(let row, let i) where row.hasPrefix("cb.state.phase"):
      guard let style = pick(host)?.style else { return }
      pick(StatePick(style: style.id, phase: Self.phaseRows(style)[row == "cb.state.phase" ? 0 : 1][i]), host)
    case .choose(let row, let i):
      if let token = token(row) {
        TokenLibrary.shared.set(token.choices[i], for: token)
        host.status = nil
      } else {
        set(String(row.dropFirst("cb.".count)), to: Double(i))
      }
    case .set(let id, let value): slide(id, to: value, host)
    case .typed(let id, let value): slide(id, to: token(id)?.usable(value) ?? value, host)
    case .commit: break
    }
  }

  private func slide(_ id: String, to value: Double, _ host: StoryHost) {
    if id == "cb.speed" {
      host.speed = value
    } else if let token = token(id) {
      TokenLibrary.shared.set(value, for: token)
      host.status = nil
    } else {
      set(String(id.dropFirst("cb.".count)), to: value)
    }
  }

  private func press(row id: String, _ host: StoryHost) {
    if id.hasPrefix("cb.state.reset.") {
      guard let token = token("cb.token." + id.dropFirst("cb.state.reset.".count)) else { return }
      TokenLibrary.shared.set(Token.unset, for: token)
      host.status = nil
      return
    }
    if id.hasPrefix("cb.motion.") { return host.showMotion(String(id.dropFirst("cb.motion.".count))) }
    if id.hasPrefix("cb.part.") { return host.showStory(String(id.dropFirst("cb.part.".count))) }
    if id.hasPrefix("cb.material."), let surface = GlassSurface(rawValue: String(id.dropFirst("cb.material.".count))) {
      return host.showMaterial(surface)
    }
    if id.hasPrefix("cb.glass.") {
      let parts = id.dropFirst("cb.glass.".count).split(separator: ".", maxSplits: 1)
      if parts.count == 2, let surface = GlassSurface(rawValue: String(parts[0])) {
        GlassPresetLibrary.shared.assign(String(parts[1]), to: surface)
        host.status = nil
      }
      return
    }
    if id.hasPrefix("cb.color.") { return host.showColor(String(id.dropFirst("cb.color.".count))) }
    if id.hasPrefix("cb.inkset.") {
      let parts = id.dropFirst("cb.inkset.".count).split(separator: ":", maxSplits: 1)
      if parts.count == 2, let use = swaps.inks.first(where: { $0.name == parts[0] }) {
        TokenLibrary.shared.set(use: use, to: String(parts[1]))
        host.status = nil
      }
      return
    }
    if id.hasPrefix("cb.open.") {
      host.openRows.formSymmetricDifference([String(id.dropFirst("cb.open.".count))])
      return
    }
    if id.hasPrefix("cb.text.") { return host.showText(String(id.dropFirst("cb.text.".count))) }
    switch id {
    case "cb.copy":
      let values = Dictionary(uniqueKeysWithValues: (tokens + states.flatMap(\.tokens).filter { $0.value != Token.unset })
        .map { ($0.name, $0.value) })
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      if let data = try? encoder.encode(values), let json = String(data: data, encoding: .utf8) {
        host.copy?(json)
        host.status = "Copied the tokens as JSON."
      }
    default:
      set(String(id.dropFirst("cb.".count)), to: 1)
    }
  }
}

// MARK: - A story that lays itself out

/// A story that isn't one component on a stage: Motion and the system views. It draws its own stage and
/// panel rows and takes input in canvas points.
@MainActor
protocol LaidOutStory: ComponentStory {}

extension LaidOutStory {
  var controls: [StoryControl] { [] }
  var followsPlaybackSpeed: Bool { false }
  func set(_ key: String, to value: Double) {}
  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {}
}
