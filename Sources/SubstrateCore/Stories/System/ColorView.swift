import CoreGraphics
import Foundation
import MetalKit
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// Color, the home of the named colours and the strengths of ink and white, on the app's own pieces.
/// A colour can be tried on glass and then linked to a preset.
///
/// The panel shows what's focused and never what's toggled on: with nothing picked, every colour
/// and strength; with a piece ⌘-clicked, the ones it uses and the inks of its text.
@MainActor
final class ColorView: SystemView {
  static let listing = StoryInfo(id: "color", name: "Color", tier: .system,
                                 description: "The palette and the ink's strengths, on the app's own pieces.")
  let info = ColorView.listing

  let toggles = [
    CanvasToggle(id: "swatches", name: "Swatches", help: "The palette, with the ink's strengths as ramps.", startsOn: true),
    CanvasToggle(id: "glass", name: "Glass", help: "The picked colour as a tint on House, Floating and Pill.",
                 startsOn: true, hasSettings: true),
    CanvasToggle(id: "text", name: "Text", help: "A heading, rows and a menu.", startsOn: true),
    CanvasToggle(id: "fills", name: "Fills", help: "A table's fills, stacked, and the rail's avatars."),
    CanvasToggle(id: "heat", name: "Heat map", help: "The heat map and its timeline."),
    CanvasToggle(id: "page", name: "Page", help: "The invoice table behind everything."),
  ]

  let canvas: CanvasStage
  let strip: ToggleStrip
  private let env: StoryEnvironment
  private let swatches: CanvasItem
  private let tint: CanvasItem
  private let table: CanvasItem
  private let menu: CanvasItem
  private let fills: CanvasItem
  private let heat: CanvasItem
  private let rail: CanvasItem
  /// The component a link came from, brought along.
  private var guest: CanvasItem?
  private var fixed: [CanvasItem] { [swatches, tint, table, menu, fills, heat, rail] }
  var pieces: [CanvasItem] { fixed + (guest.map { [$0] } ?? []) }

  /// The colour or strength open in the panel, by its token's name.
  private(set) var chosen = ""
  /// The piece ⌘-clicked.
  private var piece: CanvasItem?
  /// The story a link came from, for Back.
  private var cameFrom: String?
  private var status: String?
  private var openInk: String?
  /// What the Glass toggle's pieces lie on: the canvas's own colour, or the backdrop.
  private var onBackdrop = true
  private var editsCopy = false
  var isEditingText: Bool { editsCopy }
  /// A fresh copy of a story by id, to bring one along (set by the browser).
  var makeStory: (String, StoryEnvironment) -> (any ComponentStory)? = { _, _ in nil }

  private lazy var copyField = FieldControl(
    ui: env.ui, id: "color.bd.copyText", label: "Backdrop text", placeholder: "Backdrop text",
    text: Control(get: { [unowned self] in canvas.backdrop.text.text },
                  set: { [unowned self] new, _ in canvas.backdrop.text.setText(new) }),
    isFocused: { [unowned self] in editsCopy },
    focusChanged: { [unowned self] in editsCopy = $0 })

  init(env: StoryEnvironment, table tableStory: (StoryEnvironment) -> TablePiece) {
    var env = env
    env.idPrefix = "cv.color."
    self.env = env
    let swatchPiece = SwatchPiece(env), tintPiece = TintPiece()
    swatches = CanvasItem(swatchPiece, at: CGPoint(x: 0.5, y: 0.12))
    tint = CanvasItem(tintPiece, at: CGPoint(x: 0.5, y: 0.32))
    table = CanvasItem(tableStory(env), at: CGPoint(x: 0.5, y: 0.59))
    menu = CanvasItem(MenuPiece(env), at: CGPoint(x: 0.84, y: 0.85))
    fills = CanvasItem(FillsPiece(), at: CGPoint(x: 0.16, y: 0.82))
    let heatmap = HeatmapStory(env)
    heatmap.set("width", to: 420)
    heat = CanvasItem(heatmap, at: CGPoint(x: 0.5, y: 0.82))
    rail = CanvasItem(RailPiece(env), at: CGPoint(x: 0.06, y: 0.2))
    canvas = CanvasStage(items: [swatches, tint, table, menu, fills, heat, rail], ui: env.ui)
    strip = ToggleStrip(ui: env.ui, prefix: "color", toggles: toggles)
    canvas.live = { [unowned self] in live }
    strip.setups.willApply = { [unowned self] in dropGuest() }
    swatchPiece.picked = { [unowned self] in chosen }
    swatchPiece.pick = { [unowned self] in
      chosen = $0
      piece = nil
      showUse(of: $0)
    }
    tintPiece.color = { [unowned self] in pickedColor }
    tintPiece.backdrop = { [unowned self] in onBackdrop ? canvas.backdrop : nil }
  }

  private var live: [CanvasItem] {
    let on = strip.state.isOn
    // The guest goes underneath, so the others can still be ⌘-clicked over it.
    var live = guest.map { [$0] } ?? []
    if on("swatches") { live.append(swatches) }
    if on("glass") { live.append(tint) }
    if on("text") { live += [table, menu] }
    if on("fills") { live += [fills, rail] }
    if on("heat") { live.append(heat) }
    return live
  }

  private var pickedColor: ColorToken? { AppTokens.color(named: chosen) }

  // MARK: What uses what

  /// The colours and strengths a piece draws with, by name. The swatches and the glass show
  /// whichever is picked, so they're left out.
  private func uses(_ item: CanvasItem) -> Set<String> {
    guard item !== swatches, item !== tint else { return [] }
    return Set(item.story.paints.map(\.name) + item.story.swaps.inks.map(\.picked))
  }

  private var outlined: [CanvasItem] {
    if let piece { return [piece] }
    // The guest is what was asked about, and most take the whole canvas.
    return live.filter { $0 !== guest && uses($0).contains(chosen) }
  }

  /// Opens a value, or closes the open one.
  private func choose(_ name: String) {
    chosen = chosen == name && piece == nil ? "" : name
    if chosen == name { showUse(of: name) }
  }

  /// If nothing on the canvas uses a value, the toggle that shows it comes on.
  private func showUse(of name: String) {
    guard !live.contains(where: { uses($0).contains(name) }) else { return }
    let shows: [(toggle: String, items: [CanvasItem])] = [("text", [table, menu]), ("fills", [fills, rail]), ("heat", [heat])]
    if let toggle = shows.first(where: { $0.items.contains { uses($0).contains(name) } })?.toggle {
      strip.state.flip(toggle)
    }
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
    strip.state.set(["swatches"])
  }

  private func dropGuest() {
    guard let guest else { return }
    guest.story.leave()
    self.guest = nil
    canvas.items = fixed
    strip.state.set(Set(toggles.filter(\.startsOn).map(\.id)))
  }

  // MARK: Drawing

  func drawStage(_ ctx: RenderContext, _ frame: StoryFrame, _ host: StoryHost) -> [DialHit] {
    drawCanvas(ctx, frame, host, page: strip.state.isOn("page") ? { [self] ctx, stage in drawPage(ctx, stage) } : nil,
               showsBackdrop: false, outlined: outlined) { [self] id, b in
      guard id == "glass" else { return }
      b.segmented("color.behind", "Behind", options: ["Canvas", "Backdrop"], selected: onBackdrop ? 1 : 0)
      guard onBackdrop else { return }
      canvas.backdrop.rows(b) { frame in
        guard frame.intersects(b.clip) else { return editsCopy = false }
        copyField.draw(frame: frame, style: MaterialView.fieldStyle, clip: b.clip, multiline: true, layer: b.layer)
      }
    }
  }

  /// The invoice table behind everything. A layer draws its text over all its shapes, so the table is
  /// left out where a solid piece lies rather than showing its text through it. The glass pieces keep
  /// it under them.
  private func drawPage(_ ctx: RenderContext, _ stage: CGRect) {
    let rows = max(1, Int((stage.height - 90) / AppTokens.DocRow.height.cg))
    let state = DocRowStoryState(docs: Array(env.docs.prefix(rows)), selected: [], selecting: false, hovered: nil)
    ctx.addRect(stage, radiusPt: 12, fill: Theme.canvas)
    let solid = live.filter { item in [swatches, table, fills, heat, rail].contains { $0 === item } }
    for part in Self.around(solid.map { $0.bounds(in: stage).insetBy(dx: -8, dy: -8) }, in: stage) {
      ctx.withClip(part) { _ = env.drawRows(ctx, stage, state, nil) }
    }
  }

  /// `area` less the `holes`, as rects: a band for each run of heights with the same holes across it.
  static func around(_ holes: [CGRect], in area: CGRect) -> [CGRect] {
    let edges = ([area.minY, area.maxY] + holes.flatMap { [$0.minY, $0.maxY] })
      .filter { $0 >= area.minY && $0 <= area.maxY }.sorted()
    var parts: [CGRect] = []
    for (top, bottom) in zip(edges, edges.dropFirst()) where bottom > top {
      var x = area.minX
      for hole in holes.filter({ $0.minY < bottom && $0.maxY > top }).sorted(by: { $0.minX < $1.minX }) {
        if hole.minX > x { parts.append(CGRect(x: x, y: top, width: min(hole.minX, area.maxX) - x, height: bottom - top)) }
        x = max(x, hole.maxX)
      }
      if x < area.maxX { parts.append(CGRect(x: x, y: top, width: area.maxX - x, height: bottom - top)) }
    }
    return parts
  }

  // MARK: Panel

  var panelID: String { "color.panel" }

  func sections(_ ctx: RenderContext, _ host: StoryHost) -> [PanelSection] {
    let used = piece.map(uses)
    var sections = [PanelSection { [self] b in
      b.title(piece?.name ?? info.name,
              note: piece == nil ? "\(AppTokens.namedColors.count) colors · \(AppTokens.strengths.count) strengths" : info.name)
      var buttons: [(id: String, label: String, style: DialBuilder.ButtonStyle)] = [
        (id: "color.copy", label: "Copy", style: .plain),
      ]
      if piece != nil || cameFrom != nil { buttons.insert((id: "color.back", label: "Back", style: .plain), at: 0) }
      b.buttons(buttons)
      if let status { b.note(status) }
    }]
    let colors = AppTokens.namedColors.map(Paint.color).filter { used?.contains($0.name) ?? true }
    let strengths = AppTokens.strengths.map(Paint.strength).filter { used?.contains($0.name) ?? true }
    if piece === tint || piece === swatches {
      sections.append(PanelSection { [self] b in useRows(b) })
    }
    if let inks = piece?.story.swaps.inks, !inks.isEmpty {
      sections.append(PanelSection(folder: "color.folder.ink", title: "Ink") { [self] b in
        for use in inks { inkRow(b, use) }
      })
    }
    if !colors.isEmpty {
      sections.append(PanelSection(folder: "color.folder.colors", title: "Colors") { [self] b in
        for paint in colors { row(b, paint) }
      })
    }
    if !strengths.isEmpty {
      sections.append(PanelSection(folder: "color.folder.inks", title: "Strengths") { [self] b in
        for paint in strengths { row(b, paint) }
      })
    }
    return sections
  }

  private func row(_ b: DialBuilder, _ paint: Paint) {
    let unsaved = paint.tokens.contains(where: TokenLibrary.shared.isUnsaved)
    b.listRow("color.pick.\(paint.name)", paint.label, detail: "", selected: paint.name == chosen, modified: unsaved,
              swatch: paint.swatch)
    guard paint.name == chosen else { return }
    for token in paint.tokens {
      b.slider("color.token.\(token.name)", paint.tokens.count == 1 ? "Strength" : token.label, value: token.value,
               range: token.range, step: token.step, format: token.formatted)
    }
    b.space(DialStyle.gap)
  }

  private func inkRow(_ b: DialBuilder, _ use: InkUse) {
    let picked = use.picked
    let label = TokenLibrary.shared.isUnsaved(use) ? "\(use.label) •" : use.label
    let name = AppTokens.Inks.choices.first { $0.token == picked }?.label ?? ""
    if b.disclosure("color.open.\(use.name)", label, detail: name, swatch: use.color, open: openInk == use.name) {
      for choice in AppTokens.Inks.choices {
        b.listRow("color.inkset.\(use.name):\(choice.token)", choice.label,
                  detail: choice.token == use.fallback ? "default" : "", selected: choice.token == picked, modified: false)
      }
      b.space(DialStyle.gap)
    }
  }

  /// Linking the picked colour to a preset's tint.
  private func useRows(_ b: DialBuilder) {
    guard let color = pickedColor else { return b.note("Pick a colour to use it on glass.") }
    b.caption("Use \(color.label) in")
    b.buttons(GlassPreset.builtIns.map { preset in
      let linked = GlassPresetLibrary.shared.preset(preset.id)?.style.tintColor == color.name
      return (id: "color.use.\(preset.id)", label: preset.name, style: linked ? .disabled : .plain)
    })
  }

  func help(_ id: String, _ host: StoryHost) -> String? {
    if let toggle = toggles.first(where: { id == ToggleStrip.helpID($0.id) }) { return toggle.help }
    if id.hasPrefix("color.pick.") {
      return (AppTokens.namedColors.map(Paint.color) + AppTokens.strengths.map(Paint.strength))
        .first { "color.pick.\($0.name)" == id }?.help
    }
    if id.hasPrefix("color.token.") {
      return AppTokens.all.first { "color.token.\($0.name)" == id }?.help
    }
    if id.hasPrefix("color.open.") {
      return AppTokens.Inks.all.first { "color.open.\($0.name)" == id }.map { "\($0.help) Pick which ink strength it takes." }
    }
    if id.hasPrefix("color.inkset.") { return "Draws it in this strength, here and in the app." }
    if id.hasPrefix("color.use.") {
      return "Tints this preset with the colour, here and in the app. A later change to the colour changes the glass too."
    }
    return PanelHelp.color(id)
  }

  var stripControls: [DialControl] { strip.controls }

  // MARK: Input

  /// Picks the piece under a ⌘-click; on the bare canvas, goes back. Returns whether it was on the canvas.
  func select(at point: CGPoint) -> Bool {
    guard canvas.frame.contains(point) else { return false }
    endTextEditing()
    piece = canvas.item(at: point)
    openInk = nil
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
    endTextEditing()
    releaseKeys()
    strip.closeSettings()
    dropGuest()
    canvas.leave()
    cameFrom = nil
  }

  func endTextEditing() { editsCopy = false }

  // MARK: Saved values

  private static var tokens: [Token] { AppTokens.namedColors.flatMap(\.parts) + AppTokens.strengths }

  var hasUnsaved: Bool {
    Self.tokens.contains(where: TokenLibrary.shared.isUnsaved) || GlassPresetLibrary.shared.hasUnsavedLinks
      || AppTokens.Inks.all.contains(where: TokenLibrary.shared.isUnsaved)
  }

  var selection: String? { piece.map { "\($0.id)/\(chosen)" } ?? chosen }

  func restore(selection: String, _ host: StoryHost) {
    let parts = selection.split(separator: "/", omittingEmptySubsequences: false)
    piece = parts.count == 2 ? pieces.first { $0.id == parts[0] } : nil
    chosen = String(parts.last ?? "")
  }

  func handle(_ event: PanelEvent, _ host: StoryHost) {
    switch event {
    case .press(let id): press(id, host)
    case .choose(let row, let i):
      if row == "color.behind" { onBackdrop = i == 1 }
      if row.hasPrefix("bd.") { canvas.backdrop.choose(i, of: row) }
    case .set(let id, let value), .typed(let id, let value):
      if id.hasPrefix("bd.") { return canvas.backdrop.set(id, to: value) }
      guard let token = Self.tokens.first(where: { "color.token.\($0.name)" == id }) else { return }
      TokenLibrary.shared.set(token.usable(value), for: token)
      status = nil
    case .commit: break
    }
  }

  private func press(_ id: String, _ host: StoryHost) {
    func rest(of prefix: String) -> String? { id.hasPrefix(prefix) ? String(id.dropFirst(prefix.count)) : nil }
    if let name = rest(of: "color.pick.") { return choose(name) }
    if let name = rest(of: "color.open.") {
      openInk = openInk == name ? nil : name
      return
    }
    if let pair = rest(of: "color.inkset.")?.split(separator: ":", maxSplits: 1), pair.count == 2,
       let use = AppTokens.Inks.all.first(where: { $0.name == pair[0] }) {
      TokenLibrary.shared.set(use: use, to: String(pair[1]))
      status = nil
      return
    }
    if let preset = rest(of: "color.use."), let color = pickedColor {
      GlassPresetLibrary.shared.update(preset) { $0.tintColor = color.name }
      status = nil
      return
    }
    switch id {
    case "color.back":
      if piece != nil {
        piece = nil
      } else if let story = cameFrom {
        cameFrom = nil
        dropGuest()
        host.showStory(story)
      }
    case "cv.putBack": canvas.putBack()
    case "color.copy":
      let values = Dictionary(uniqueKeysWithValues: Self.tokens.map { ($0.name, $0.value) })
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      if let data = try? encoder.encode(values), let json = String(data: data, encoding: .utf8) {
        host.copy?(json)
        status = "Copied the colors as JSON."
      }
    default:
      break
    }
  }
}

// MARK: - The finder

extension ColorView {
  var values: [FoundValue] {
    AppTokens.namedColors.map {
      FoundValue(name: $0.name, label: $0.label, row: "color.pick.\($0.name)", folder: "color.folder.colors")
    } + AppTokens.strengths.map { FoundValue($0, row: "color.pick.", folder: "color.folder.inks") }
      + rail.story.swaps.inks.map { FoundValue($0, row: "color.open.", folder: "color.folder.ink") }
  }

  func open(value name: String, usedBy story: String?, _ host: StoryHost) {
    dropGuest()
    piece = nil
    cameFrom = nil
    // The rail is no story, so the ink its icons take is picked here, with the rail picked.
    if let use = rail.story.swaps.inks.first(where: { FoundValue.name(of: $0) == name }) {
      if !strip.state.isOn("fills") { strip.state.flip("fills") }
      piece = rail
      openInk = use.name
      return
    }
    if let story, !pieces.contains(where: { uses($0).contains(name) }) {
      show(name, from: story)
    } else {
      chosen = ""
      choose(name)
    }
    cameFrom = nil
  }
}
