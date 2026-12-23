import CoreGraphics
import Foundation
import ZeroKitCore
import ZeroKitUIAdapter

/// Type, the home of the 20 text styles, on a specimen and the app's own pieces.
///
/// The panel shows what's focused and never what's toggled on: with nothing picked, every style;
/// with a piece ⌘-clicked, the ones it sets. Styles that match exactly can be tuned together.
@MainActor
final class TypeView: SystemView {
  static let listing = StoryInfo(id: "type", name: "Type", tier: .system,
                                 description: "The text styles, on a specimen and the app's own pieces.")
  let info = TypeView.listing

  let toggles = [
    CanvasToggle(id: "specimen", name: "Specimen", help: "A line for each different look, with the styles that share it.",
                 startsOn: true),
    CanvasToggle(id: "row", name: "In a row", help: "The invoice table's rows.", startsOn: true),
    CanvasToggle(id: "menu", name: "In a menu", help: "A menu's rows.", startsOn: true),
    CanvasToggle(id: "ink", name: "Ink", help: "Each line of the specimen in the five inks."),
    CanvasToggle(id: "glass", name: "Glass", help: "The specimen on a piece of glass.", hasSettings: true),
    CanvasToggle(id: "guides", name: "Guides", help: "Each line's baseline and capital height."),
  ]

  let canvas: CanvasStage
  let strip: ToggleStrip
  private let env: StoryEnvironment
  private let specimen: CanvasItem
  private let table: CanvasItem
  private let menu: CanvasItem
  /// The component a link came from, brought along.
  private var guest: CanvasItem?
  var pieces: [CanvasItem] { [specimen, table, menu] + (guest.map { [$0] } ?? []) }

  /// The style open in the panel, by name.
  private(set) var chosen = ""
  private var piece: CanvasItem?
  private var cameFrom: String?
  private var status: String?
  /// Whether styles that match the open one move with it.
  private var tied = true
  /// The styles a slider being dragged is moving, as they matched when it was taken hold of.
  private var held: [TextToken]?
  /// The preset the specimen lies on.
  private var preset = GlassPreset.house.id
  var isEditingText: Bool { false }
  var makeStory: (String, StoryEnvironment) -> (any ComponentStory)? = { _, _ in nil }

  init(env: StoryEnvironment, table tableStory: (StoryEnvironment) -> TablePiece) {
    var env = env
    env.idPrefix = "cv.type."
    self.env = env
    let specimenPiece = SpecimenPiece(env)
    specimen = CanvasItem(specimenPiece, at: CGPoint(x: 0.37, y: 0.27))
    table = CanvasItem(tableStory(env), at: CGPoint(x: 0.5, y: 0.77))
    menu = CanvasItem(MenuPiece(env), at: CGPoint(x: 0.86, y: 0.27))
    canvas = CanvasStage(items: [specimen, table, menu], ui: env.ui)
    strip = ToggleStrip(ui: env.ui, prefix: "type", toggles: toggles)
    canvas.live = { [unowned self] in live }
    strip.setups.willApply = { [unowned self] in dropGuest() }
    specimenPiece.picked = { [unowned self] in chosen }
    specimenPiece.pick = { [unowned self] in
      chosen = $0
      piece = nil
    }
    specimenPiece.inked = { [unowned self] in strip.state.isOn("ink") }
    specimenPiece.guided = { [unowned self] in strip.state.isOn("guides") }
    specimenPiece.glass = { [unowned self] in
      strip.state.isOn("glass") ? GlassPresetLibrary.shared.preset(preset)?.style.resolved : nil
    }
  }

  private var live: [CanvasItem] {
    let on = strip.state.isOn
    var live = guest.map { [$0] } ?? []
    if on("specimen") { live.append(specimen) }
    if on("row") { live.append(table) }
    if on("menu") { live.append(menu) }
    return live
  }

  // MARK: Looks

  /// The styles that look exactly as `style` does, itself among them.
  static func matching(_ style: TextToken) -> [TextToken] {
    AppTokens.Text.all.filter { $0.parts.map(\.value) == style.parts.map(\.value) }
  }

  /// Every different look, with the styles that share it.
  static var looks: [[TextToken]] {
    var seen: Set<String> = []
    return AppTokens.Text.all.compactMap { style in
      seen.contains(style.name) ? nil : {
        let same = matching(style)
        seen.formUnion(same.map(\.name))
        return same
      }()
    }
  }

  private func uses(_ item: CanvasItem) -> Set<String> {
    item === specimen ? [] : Set(item.story.styles.map(\.name))
  }

  private var outlined: [CanvasItem] {
    if let piece { return [piece] }
    return live.filter { $0 !== guest && uses($0).contains(chosen) }
  }

  /// Opens a style. If nothing on the canvas shows it, the toggle that does comes on.
  private func choose(_ name: String) {
    chosen = chosen == name && piece == nil ? "" : name
    guard chosen == name, !strip.state.isOn("specimen"), !live.contains(where: { uses($0).contains(name) }) else { return }
    let shows = [("row", table), ("menu", menu)].first { uses($0.1).contains(name) }?.0
    strip.state.flip(shows ?? "specimen")
  }

  /// A link from a component: opens `name` with that component on the canvas.
  func show(_ name: String, from story: String) {
    chosen = name
    piece = nil
    cameFrom = story
    var env = env
    env.idPrefix = "cv.guest."
    guest = makeStory(story, env).map { CanvasItem($0, at: CGPoint(x: 0.5, y: 0.6)) }
    canvas.items = pieces
    strip.state.set([])
  }

  private func dropGuest() {
    guard let guest else { return }
    guest.story.leave()
    self.guest = nil
    canvas.items = pieces
    strip.state.set(Set(toggles.filter(\.startsOn).map(\.id)))
  }

  // MARK: Drawing

  func drawStage(_ ctx: RenderContext, _ frame: StoryFrame, _ host: StoryHost) -> [DialHit] {
    drawCanvas(ctx, frame, host, showsBackdrop: false, outlined: outlined) { [self] id, b in
      guard id == "glass" else { return }
      b.segmented("ty.preset", "Preset", options: GlassPreset.builtIns.map(\.name),
                  selected: GlassPreset.builtIns.firstIndex { $0.id == preset } ?? 0)
    }
  }

  // MARK: Panel

  var panelID: String { "type.panel" }

  func sections(_ ctx: RenderContext, _ host: StoryHost) -> [PanelSection] {
    let used = piece.map(uses)
    let styles = AppTokens.Text.all.filter { piece === specimen || used?.contains($0.name) ?? true }
    var sections = [PanelSection { [self] b in
      b.title(piece?.name ?? info.name,
              note: piece == nil ? "\(AppTokens.Text.all.count) styles · \(Self.looks.count) looks" : info.name)
      var buttons: [(id: String, label: String, style: DialBuilder.ButtonStyle)] = [(id: "ty.copy", label: "Copy", style: .plain)]
      if piece != nil || cameFrom != nil { buttons.insert((id: "ty.back", label: "Back", style: .plain), at: 0) }
      b.buttons(buttons)
      if let status { b.note(status) }
    }]
    if !styles.isEmpty {
      sections.append(PanelSection(folder: "ty.folder.styles", title: "Styles") { [self] b in
        for style in styles { row(b, style) }
      })
    }
    return sections
  }

  private func row(_ b: DialBuilder, _ style: TextToken) {
    let unsaved = style.parts.contains(where: TokenLibrary.shared.isUnsaved)
    b.listRow("ty.pick.\(style.name)", style.label, detail: style.summary, selected: style.name == chosen, modified: unsaved)
    guard style.name == chosen else { return }
    for token in style.parts {
      let id = "ty.token.\(token.name)"
      if token.choices.isEmpty {
        b.slider(id, token.label, value: token.value, range: token.range, step: token.step, format: token.formatted)
      } else {
        b.segmented(id, token.label, options: token.choices.map(token.formatted),
                    selected: token.choices.firstIndex(of: token.value) ?? -1)
      }
    }
    let others = (held ?? Self.matching(style)).filter { $0.name != style.name }
    if !others.isEmpty {
      b.segmented("ty.tie", "Tune together", options: ["Off", "On"], selected: tied ? 1 : 0)
      for other in others { b.note("\(tied ? "Moves" : "Matches") \(other.label)") }
    }
    b.space(DialStyle.gap)
  }

  func help(_ id: String, _ host: StoryHost) -> String? {
    if let toggle = toggles.first(where: { id == ToggleStrip.helpID($0.id) }) { return toggle.help }
    if id.hasPrefix("ty.pick.") { return AppTokens.Text.all.first { "ty.pick.\($0.name)" == id }?.help }
    if id.hasPrefix("ty.token.") { return AppTokens.all.first { "ty.token.\($0.name)" == id }?.help }
    switch id {
    case "ty.tie": return "On, a slider moves every style that looks exactly like this one, as one step to undo."
    case "ty.copy": return "Copies the text styles as JSON."
    case "ty.back": return "Back to every style, or to the story whose link brought you here."
    case "ty.preset": return "Which preset the specimen lies on."
    case "ty.folder.styles": return "The text styles. A change shows everywhere the style is set."
    default: return nil
    }
  }

  var stripControls: [DialControl] { strip.controls }

  // MARK: Input

  func select(at point: CGPoint) -> Bool {
    guard canvas.frame.contains(point) else { return false }
    piece = canvas.item(at: point)
    return true
  }

  func canvasPress(at point: CGPoint, in area: CGRect, zoom: StageZoom, hits: [DialHit]) -> Bool {
    !strip.covers(point) && canvas.press(at: point)
  }

  func key(_ event: KeyEvent) -> Bool {
    if canvasKey(event) { return true }
    if event.keyCode == InputMap.escapeKeyCode, piece != nil {
      piece = nil
      return true
    }
    return false
  }

  func advance(dtMs: Double) -> Bool {
    let timing = strip.state.advance(dtMs: dtMs)
    canvas.settle()
    return canvas.advance(dtMs: dtMs) || timing
  }

  func tokensChanged() { canvas.tokensChanged() }

  func leave() {
    releaseKeys()
    strip.closeSettings()
    dropGuest()
    canvas.leave()
    cameFrom = nil
    held = nil
  }

  // MARK: Saved values

  private static var tokens: [Token] { AppTokens.Text.all.flatMap(\.parts) }

  var hasUnsaved: Bool { Self.tokens.contains(where: TokenLibrary.shared.isUnsaved) }

  var selection: String? { piece.map { "\($0.id)/\(chosen)" } ?? chosen }

  func restore(selection: String, _ host: StoryHost) {
    let parts = selection.split(separator: "/", omittingEmptySubsequences: false)
    piece = parts.count == 2 ? pieces.first { $0.id == parts[0] } : nil
    chosen = String(parts.last ?? "")
  }

  /// Sets one part of the open style, and the same part of those tuned with it.
  private func set(_ id: String, to value: (Token) -> Double) {
    guard let style = AppTokens.Text.all.first(where: { $0.name == chosen }),
          let part = style.parts.firstIndex(where: { "ty.token.\($0.name)" == id }) else { return }
    let moved = tied ? held ?? Self.matching(style) : [style]
    held = moved
    let value = value(style.parts[part])
    for style in moved { TokenLibrary.shared.set(value, for: style.parts[part]) }
    status = nil
  }

  func handle(_ event: PanelEvent, _ host: StoryHost) {
    switch event {
    case .press(let id): press(id, host)
    case .choose(let row, let i):
      if row == "ty.tie" { tied = i == 1 }
      if row == "ty.preset", GlassPreset.builtIns.indices.contains(i) { preset = GlassPreset.builtIns[i].id }
      set(row) { $0.choices[i] }
      held = nil
    case .set(let id, let value): set(id) { _ in value }
    case .typed(let id, let value):
      set(id) { $0.usable(value) }
      held = nil
    case .commit: held = nil
    }
  }

  private func press(_ id: String, _ host: StoryHost) {
    if id.hasPrefix("ty.pick.") { return choose(String(id.dropFirst("ty.pick.".count))) }
    switch id {
    case "ty.back":
      if piece != nil {
        piece = nil
      } else if let story = cameFrom {
        cameFrom = nil
        dropGuest()
        host.showStory(story)
      }
    case "cv.putBack": canvas.putBack()
    case "ty.copy":
      let values = Dictionary(uniqueKeysWithValues: Self.tokens.map { ($0.name, $0.value) })
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      if let data = try? encoder.encode(values), let json = String(data: data, encoding: .utf8) {
        host.copy?(json)
        status = "Copied the text styles as JSON."
      }
    default:
      break
    }
  }
}

// MARK: - The finder

extension TypeView {
  var values: [FoundValue] {
    AppTokens.Text.all.map {
      FoundValue(name: $0.name, label: $0.label, row: "ty.pick.\($0.name)", folder: "ty.folder.styles")
    }
  }

  /// The specimen shows every style, so here the style is also put to work.
  func open(value name: String, usedBy story: String?, _ host: StoryHost) {
    dropGuest()
    piece = nil
    chosen = name
    if !live.contains(where: { uses($0).contains(name) }) {
      if let shows = [("row", table), ("menu", menu)].first(where: { uses($0.1).contains(name) }) {
        strip.state.flip(shows.0)
      } else if let story {
        show(name, from: story)
      }
    }
    cameFrom = nil
  }
}

/// A line for each different look, with the styles that share it to the right. Pressing a name
/// picks the style.
@MainActor
final class SpecimenPiece: DrawnPiece {
  let info = StoryInfo(id: "specimenPiece", name: "Specimen", tier: .system, description: "Every look.")
  private let env: StoryEnvironment
  var picked: () -> String = { "" }
  var pick: (String) -> Void = { _ in }
  var inked: () -> Bool = { false }
  var guided: () -> Bool = { false }
  var glass: () -> GlassStyle? = { nil }
  private lazy var controls_ = env.pageControls(info.id) { [unowned self] in pick($0) }

  init(_ env: StoryEnvironment) { self.env = env }

  private static let line: CGFloat = 30, nameColumn: CGFloat = 280
  var size: CGSize { CGSize(width: 490, height: CGFloat(TypeView.looks.count) * Self.line + 24) }

  func draw(_ ctx: RenderContext, in box: CGRect, pointer: CGPoint?) {
    let style = glass()
    // Over glass the words are drawn a layer up, or the glass would lie on them.
    let layer: RenderLayer = style == nil ? .baseChrome : .promotedCard
    if let style {
      Chrome.glass(ctx, box, radius: 20, style: style)
    } else {
      ctx.addRect(box, radiusPt: 12, fill: Theme.canvas, border: Theme.hairline, borderWidthPt: Theme.hairlineWidth)
    }
    let scale = CGFloat(ctx.scale)
    for (i, styles) in TypeView.looks.enumerated() {
      let midY = box.minY + 12 + Self.line * (CGFloat(i) + 0.5)
      let look = styles[0].value
      if guided() {
        let cap = look.size * TextStyle.capHeight
        for y in [midY - cap / 2, midY + cap / 2] {
          ctx.addRect(CGRect(x: box.minX + 12, y: y, width: box.width - Self.nameColumn - 24, height: 0.5),
                      fill: DialStyle.focus, layer: layer)
        }
      }
      var x = box.minX + 16
      let samples: [(String, SIMD4<Float>)] = inked()
        ? AppTokens.Inks.choices.map { choice in
          ("Ag", Theme.ink(Float(choice.strength?.value ?? 1)))
        }
        : [("Juniper Supply  $620.00", Theme.ink)]
      for (text, color) in samples {
        _ = ctx.drawText(text, xPt: Float(x), yPt: Float(look.top(centringCapsOn: midY, scale: scale)), role: look.role,
                         sizePt: look.size, color: color, layer: layer, features: look.features)
        x += look.width(text, env.measurer) + 12
      }
      var nameX = box.maxX - Self.nameColumn
      // Names that don't fit are counted, and stay pickable in the panel.
      for (n, token) in styles.enumerated() {
        let width = ctx.atlas.measureWidth(text: token.label, role: .systemMedium, sizePt: 11) + 12
        let more = "+\(styles.count - n)"
        guard nameX + width <= box.maxX - (n == styles.count - 1 ? 8 : 36) else {
          _ = ctx.drawText(more, xPt: Float(nameX + 4), yPt: DialStyle.top(centringCapsOn: midY, size: 11, scale: scale),
                           role: .systemMedium, sizePt: 11, color: DialStyle.textSecondary, layer: layer)
          break
        }
        let rect = CGRect(x: nameX.rounded(), y: midY - 10, width: width.rounded(), height: 20)
        let isPicked = token.name == picked()
        ctx.addRect(rect, radiusPt: 6, fill: isPicked ? DialStyle.surfaceActive : DialStyle.surface, layer: layer)
        _ = ctx.drawText(token.label, xPt: Float(rect.minX + 6),
                         yPt: DialStyle.top(centringCapsOn: midY, size: 11, scale: scale), role: .systemMedium, sizePt: 11,
                         color: isPicked ? DialStyle.textPrimary : DialStyle.textLabel, layer: layer)
        controls_.button(ctx, id: token.name, rect: rect, label: token.label)
        nameX = rect.maxX + 4
      }
    }
  }
}
