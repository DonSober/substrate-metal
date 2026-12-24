import CoreGraphics
import Foundation
import MetalKit
import ZeroKitComponents
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// Material, Liquid Glass's home: the named presets and their effects, judged on the app's own glass
/// over an editable backdrop. Save writes `glass-presets.json`.
///
/// The panel shows what's focused and never what's toggled on: with nothing picked, the presets and
/// the picked one's effects; with a piece ⌘-clicked, its pieces of glass and the preset of each.
@MainActor
final class MaterialView: SystemView {
  static let listing = StoryInfo(id: "material", name: "Material", tier: .system,
                                 description: "Glass: the named presets, on the app's own controls.",
                                 covers: ["Liquid Glass"])
  let info = MaterialView.listing

  let toggles = [
    CanvasToggle(id: "controls", name: "Controls", help: "The app's glass controls, working.", startsOn: true,
                 hasSettings: true),
    CanvasToggle(id: "backdrop", name: "Backdrop", help: "Colour, text and an image behind the glass.", startsOn: true,
                 hasSettings: true),
    CanvasToggle(id: "popups", name: "Menu and tooltip", help: "An open menu and the heat map's tooltip.", startsOn: true),
    CanvasToggle(id: "motion", name: "Motion", help: "Opens and closes the menu on a loop."),
    CanvasToggle(id: "solid", name: "Reduce transparency",
                 help: "The glass as it is with Reduce Transparency on: solid, with an outline."),
  ]

  let pieces: [CanvasItem]
  private let controlPieces: [CanvasItem]
  private let menu: CanvasItem
  private let tooltip: CanvasItem
  let canvas: CanvasStage
  let strip: ToggleStrip

  /// The preset the panel edits while no piece is picked.
  private var editing = GlassPreset.house.id
  /// The piece picked, and which of its pieces of glass.
  private(set) var picked: (item: CanvasItem, surface: GlassSurface)?
  /// Pieces outlined since a value they use was clicked.
  private var marked: [CanvasItem] = []
  /// The story a link came from, for Back.
  private var cameFrom: String?
  private var status: String?
  /// The tint's or a shadow's colour choice showing its list: "tint", "shadow.0".
  private var openColor: String?
  private var menuMs = 0.0

  /// Opens a file chooser for an image and calls back with its URL (set by the platform layer).
  var chooseImage: ((@escaping (URL) -> Void) -> Void)?
  private var pendingImage: URL?

  // Text editing (the backdrop's copy, and a preset's name).
  private var editsCopy = false
  private var editsName = false
  var isEditingText: Bool { editsCopy || editsName }
  private let ui: ZeroKitRenderer
  private let library = GlassPresetLibrary.shared
  private static let menuLoopMs = 1200.0

  private lazy var copyField = FieldControl(
    ui: ui, id: "bd.copyText", label: "Backdrop text", placeholder: "Backdrop text",
    text: Control(get: { [unowned self] in canvas.backdrop.text.text },
                  set: { [unowned self] new, _ in canvas.backdrop.text.setText(new) }),
    isFocused: { [unowned self] in editsCopy },
    focusChanged: { [unowned self] in editsCopy = $0 })
  private lazy var nameField = FieldControl(
    ui: ui, id: "gl.name", label: "Preset name", placeholder: "Preset name",
    text: Control(get: { [unowned self] in preset.name },
                  set: { [unowned self] new, _ in library.rename(preset.id, to: new) }),
    isFocused: { [unowned self] in editsName },
    focusChanged: { [unowned self] in editsName = $0 })

  init(env: StoryEnvironment) {
    ui = env.ui
    var env = env
    env.idPrefix = "glass."
    controlPieces = CanvasItem.controls(env)
    let popups = CanvasItem.popups(env)
    menu = popups[0]
    tooltip = popups[1]
    pieces = controlPieces + popups
    canvas = CanvasStage(items: pieces, ui: env.ui)
    strip = ToggleStrip(ui: env.ui, prefix: "material", toggles: toggles)
    canvas.live = { [unowned self] in live }
  }

  private var live: [CanvasItem] {
    let on = strip.state.isOn
    var live = on("controls") ? controlPieces.filter(\.isShown) : []
    if on("popups") || on("motion") { live.append(menu) }
    if on("popups") { live.append(tooltip) }
    return live
  }

  /// The preset whose effects the panel shows: the picked piece of glass's, else the one picked from
  /// the list, or the house once that's gone (deleted, or undone).
  private var preset: GlassPreset {
    if let picked, let preset = library.preset(library.presetID(for: picked.surface)) { return preset }
    if let preset = library.preset(editing) { return preset }
    editing = GlassPreset.house.id
    return library.preset(editing) ?? .house
  }

  // MARK: Drawing

  func drawStage(_ ctx: RenderContext, _ frame: StoryFrame, _ host: StoryHost) -> [DialHit] {
    if let url = pendingImage {
      pendingImage = nil
      loadImage(url, device: ctx.atlas.device)
    }
    var hits: [DialHit] = []
    ctx.withAccessibilityOverrides(increaseContrast: ctx.increaseContrast,
                                   reduceTransparency: strip.state.isOn("solid") || ctx.reduceTransparency) {
      hits = drawCanvas(ctx, frame, host, showsBackdrop: strip.state.isOn("backdrop"), outlined: outlined) {
        [self] id, b in settingsRows(id, b)
      }
    }
    return hits
  }

  private var outlined: [CanvasItem] { picked.map { [$0.item] } ?? marked }

  private func settingsRows(_ toggle: String, _ b: DialBuilder) {
    switch toggle {
    case "controls":
      for item in controlPieces {
        b.segmented("cv.show.\(item.id)", item.name, options: ["Off", "On"], selected: item.isShown ? 1 : 0)
      }
    case "backdrop":
      canvas.backdrop.rows(b) { frame in
        guard frame.intersects(b.clip) else { return editsCopy = false }
        copyField.draw(frame: frame, style: Self.fieldStyle, clip: b.clip, multiline: true, layer: b.layer)
      }
    default: break
    }
  }

  static var fieldStyle: TextEditorStyle {
    TextEditorStyle {
      $0.font = .systemRegular
      $0.fontSizePt = 12
    }
  }

  // MARK: Panel

  func sections(_ ctx: RenderContext, _ host: StoryHost) -> [PanelSection] {
    let preset = preset
    var sections = [PanelSection { [self] b in
      b.title(picked?.item.name ?? info.name, note: picked == nil ? "\(library.presets.count) presets" : info.name)
      var buttons: [(id: String, label: String, style: DialBuilder.ButtonStyle)] = [
        (id: "gl.copy", label: "Copy", style: .plain),
      ]
      if picked != nil || cameFrom != nil { buttons.insert((id: "gl.back", label: "Back", style: .plain), at: 0) }
      b.buttons(buttons)
      if let status { b.note(status) }
    }]
    if let picked {
      sections.append(PanelSection { [self] b in
        b.caption("Glass")
        for surface in picked.item.surfaces {
          b.listRow("gl.surface.\(surface.rawValue)", surface.label,
                    detail: library.preset(library.presetID(for: surface))?.name ?? "",
                    selected: surface == picked.surface, modified: library.isUnsaved(surface))
        }
        b.caption("Preset")
        for p in library.presets {
          b.listRow("gl.assign.\(p.id)", p.name, detail: p.id == picked.surface.defaultPreset ? "default" : "",
                    selected: p.id == preset.id, modified: library.isUnsaved(p.id))
        }
      })
    } else {
      sections.append(PanelSection(folder: "gl.folder.presets", title: "Presets") { [self] b in
        for p in library.presets {
          let uses = GlassSurface.allCases.count { library.presetID(for: $0) == p.id }
          b.listRow("gl.select.\(p.id)", p.name, detail: "\(uses) \(uses == 1 ? "surface" : "surfaces")",
                    selected: p.id == preset.id, modified: library.isUnsaved(p.id))
        }
        b.buttons([(id: "gl.new", label: "Duplicate", style: .plain),
                   (id: "gl.delete", label: "Delete", style: preset.isBuiltIn ? .disabled : .plain)])
        guard !preset.isBuiltIn else { return editsName = false }
        let frame = b.reserve("gl.name", height: 28)
        guard frame.intersects(host.clip) else { return editsName = false }
        nameField.draw(frame: frame, style: Self.fieldStyle, clip: host.clip)
      })
    }
    sections += effects(preset.style, host)
    return sections
  }

  /// A preset's effects, leaving out what would change nothing.
  private func effects(_ style: GlassStyle, _ host: StoryHost) -> [PanelSection] {
    let m = style.material
    var sections = [PanelSection { b in
      b.caption("Material")
      b.slider("gl.frostMacro", "Frost", value: Double(m.frost.x), range: 0...1, step: 0.01) {
        String(format: "%.2f", $0)
      }
    }]
    for stage in MaterialStage.all {
      sections.append(PanelSection(folder: "gl.folder.\(stage.key)", title: stage.title) { [self] b in
        let isTint = stage.key == "tint"
        if isTint, m.tint.w > 0 { colorRows(b, "tint", linked: style.tintColor) }
        // Linked, the tint's red, green and blue are the colour's.
        for knob in stage.knobs where knob.changes(m)
          && !(isTint && AppTokens.color(named: style.tintColor) != nil && ["gl.m.tR", "gl.m.tG", "gl.m.tB"].contains(knob.id)) {
          let v = Double(m[keyPath: knob.row][knob.lane])
          b.slider(knob.id, knob.label, value: v, range: knob.range, step: knob.step) { v in
            knob.step >= 1 ? "\(Int(v.rounded()))" : knob.step >= 0.1 ? String(format: "%.1f", v)
              : knob.step >= 0.01 ? String(format: "%.2f", v) : String(format: "%.3f", v)
          }
        }
        if stage.key == "refraction", m.innerRefraction.w > 0 {
          b.segmented("gl.fringes", "Fringes", options: ["Spectrum", "Warm/cool"], selected: m.dispersionStyle.rawValue)
        }
        if stage.key == "bevel" {
          let angle = atan2(Double(m.bevelAxis.x), Double(-m.bevelAxis.y)) * 180 / .pi
          b.slider("gl.lightAngle", "Light from", value: angle, range: -180...180, step: 1) { "\(Int($0.rounded()))°" }
        }
      })
    }
    sections.append(PanelSection(folder: "gl.folder.shadows", title: "Drop shadows") { [self] b in
      for (i, shadow) in style.shadows.enumerated() {
        b.caption("Shadow \(i + 1)")
        colorRows(b, "shadow.\(i)", linked: shadow.color)
        let isLinked = AppTokens.color(named: shadow.color) != nil
        for knob in ShadowKnob.all where !(isLinked && ["lightness", "chroma", "hue"].contains(knob.key)) {
          b.slider("gl.shadow.\(i).\(knob.key)", knob.label, value: Double(shadow[keyPath: knob.path]),
                   range: knob.range, step: knob.step) { String(format: knob.step >= 0.5 ? "%.1f" : "%.3f", $0) }
        }
        b.buttons([(id: "gl.removeShadow.\(i)", label: "Remove shadow \(i + 1)", style: .plain)])
      }
      if style.shadows.count < GlassStyle.maxShadows {
        b.buttons([(id: "gl.addShadow", label: "Add shadow", style: .plain)])
      } else {
        b.note("Glass casts two shadows at most.")
      }
    })
    sections.append(PanelSection(folder: "gl.folder.merge", title: "Merging") { b in
      b.slider("gl.merge", "Merge distance", value: Double(style.merge), range: 0...40, step: 0.5) {
        String(format: "%.1f pt", $0)
      }
    })
    return sections
  }

  /// A tint's or a shadow's colour: one of the palette's, by name, or its own.
  private func colorRows(_ b: DialBuilder, _ key: String, linked: String?) {
    let color = AppTokens.color(named: linked)
    if b.disclosure("gl.open.\(key)", "Color", detail: color?.label ?? "Its own", swatch: color?.value,
                    open: openColor == key) {
      b.listRow("gl.color.\(key):own", "Its own", detail: "", selected: color == nil, modified: false)
      for choice in AppTokens.namedColors {
        b.listRow("gl.color.\(key):\(choice.name)", choice.label, detail: "", selected: choice.name == color?.name,
                  modified: false, swatch: choice.value)
      }
      b.space(DialStyle.gap)
    }
  }

  /// Links the tint or a shadow to a colour, or gives it back its own, starting as that colour.
  private func link(_ key: String, to name: String) {
    let color = AppTokens.color(named: name)?.name
    library.update(preset.id) { style in
      if key == "tint" {
        if let color { style.tintColor = color } else { style = style.unlinkedTint }
      } else if let i = Int(key.dropFirst("shadow.".count)), style.shadows.indices.contains(i) {
        if let color { style.shadows[i].color = color } else { style.shadows[i] = style.shadows[i].unlinked }
      }
    }
    status = nil
  }

  func help(_ id: String, _ host: StoryHost) -> String? {
    if let toggle = toggles.first(where: { id == ToggleStrip.helpID($0.id) }) { return toggle.help }
    if id.hasPrefix("cv.show.") { return "Shows or hides this control on the canvas." }
    return PanelHelp.glass(id)
  }

  /// The chips' help, beside the panel's.
  var stripControls: [DialControl] { strip.controls }

  // MARK: Image

  private func loadImage(_ url: URL, device: MTLDevice) {
    guard let texture = CanvasBackdrop.texture(from: url, device: device) else {
      status = "Couldn't read \(url.lastPathComponent)"
      return
    }
    canvas.backdrop.image = texture
    canvas.backdrop.imageName = url.lastPathComponent
    status = nil
  }

  // MARK: Picking

  /// Picks the piece under a ⌘-click; on the bare canvas, goes back. Returns whether it was on the canvas.
  func select(at point: CGPoint) -> Bool {
    guard canvas.frame.contains(point) else { return false }
    endTextEditing()
    marked = []
    if let item = canvas.item(at: point), let surface = item.surfaces.first {
      picked = (item, surface)
    } else {
      picked = nil
    }
    return true
  }

  /// A link from a component's story: picks the piece that draws `surface`, turning it on.
  func show(_ surface: GlassSurface, from story: String) {
    guard let item = pieces.first(where: { $0.surfaces.contains(surface) }) else { return }
    bringOn(item)
    picked = (item, surface)
    cameFrom = story
  }

  private func bringOn(_ item: CanvasItem) {
    if controlPieces.contains(where: { $0 === item }) {
      if !strip.state.isOn("controls") { strip.state.flip("controls") }
      if !item.isShown { item.isShown = true }
    } else if !strip.state.isOn("popups"), !(item === menu && strip.state.isOn("motion")) {
      strip.state.flip("popups")
    }
  }

  /// Outlines what's drawn in a preset, bringing one on if none of it is showing.
  private func mark(_ preset: String) {
    let users = pieces.filter { $0.surfaces.contains { library.presetID(for: $0) == preset } }
    if let first = users.first, !users.contains(where: { user in live.contains { $0 === user } }) { bringOn(first) }
    marked = users
  }

  // MARK: Input

  func canvasPress(at point: CGPoint, in area: CGRect, zoom: StageZoom, hits: [DialHit]) -> Bool {
    guard !strip.covers(point) else { return false }
    if canvas.frame.contains(point) { marked = [] }
    return canvas.press(at: point)
  }

  func key(_ event: KeyEvent) -> Bool {
    if canvasKey(event, passes: { [menu] in $0 === menu }) { return true }
    if event.keyCode == InputMap.escapeKeyCode, picked != nil {
      picked = nil
      return true
    }
    return false
  }

  func advance(dtMs: Double) -> Bool {
    let timing = strip.state.advance(dtMs: dtMs)
    canvas.settle()
    let loops = strip.state.isOn("motion")
    if let piece = menu.story as? MenuPiece {
      piece.staysOpen = !loops
      if loops {
        menuMs += dtMs
        if menuMs >= Self.menuLoopMs {
          menuMs = 0
          piece.setOpen(!piece.isOpen)
        }
      }
    }
    return canvas.advance(dtMs: dtMs) || timing || loops
  }

  func tokensChanged() { canvas.tokensChanged() }

  func leave() {
    endTextEditing()
    releaseKeys()
    strip.closeSettings()
    canvas.leave()
    cameFrom = nil
  }

  func endTextEditing() {
    editsCopy = false
    editsName = false
  }

  // MARK: Controls

  var panelID: String { "gl.panel" }
  var hasUnsaved: Bool { library.hasUnsaved }
  var selection: String? { picked.map { "\($0.item.id)/\($0.surface.rawValue)" } ?? editing }

  func restore(selection: String, _ host: StoryHost) {
    let parts = selection.split(separator: "/")
    if parts.count == 2, let item = pieces.first(where: { $0.id == parts[0] }),
       let surface = GlassSurface(rawValue: String(parts[1])) {
      picked = (item, surface)
    } else {
      picked = nil
      editing = selection
    }
  }

  func handle(_ event: PanelEvent, _ host: StoryHost) {
    switch event {
    case .press(let id): press(id, host)
    case .choose(let row, let i): choose(i, of: row)
    case .set(let id, let value), .typed(let id, let value): setSlider(id, to: value)
    case .commit: break
    }
  }

  /// A slider dragged or typed into.
  private func setSlider(_ id: String, to v: Double) {
    if id.hasPrefix("bd.") { return canvas.backdrop.set(id, to: v) }
    let target = preset.id
    status = nil
    if let knob = MaterialStage.knobs[id] {
      library.update(target) { $0.material[keyPath: knob.row][knob.lane] = Float(v) }
      return
    }
    if id.hasPrefix("gl.shadow.") {
      let parts = id.split(separator: ".")
      guard parts.count == 4, let i = Int(parts[2]), let knob = ShadowKnob.all.first(where: { $0.key == parts[3] })
      else { return }
      library.update(target) {
        guard $0.shadows.indices.contains(i) else { return }
        $0.shadows[i][keyPath: knob.path] = Float(v)
      }
      return
    }
    switch id {
    case "gl.merge": library.update(target) { $0.merge = Float(v) }
    case "gl.frostMacro": library.update(target) { $0.material.setFrost(Float(v)) }
    case "gl.lightAngle":
      let rad = v * .pi / 180
      library.update(target) {
        $0.material.bevelAxis.x = Float(sin(rad))
        $0.material.bevelAxis.y = Float(-cos(rad))
      }
    default: break
    }
  }

  private func choose(_ i: Int, of id: String) {
    if id.hasPrefix("bd.") { return canvas.backdrop.choose(i, of: id) }
    if id.hasPrefix("cv.show.") {
      controlPieces.first { "cv.show.\($0.id)" == id }?.isShown = i == 1
      return
    }
    if id == "gl.fringes" {
      library.update(preset.id) { $0.material.dispersionStyle = GlassMaterial.DispersionStyle(rawValue: i) ?? .spectrum }
      status = nil
    }
  }

  private func press(_ id: String, _ host: StoryHost) {
    func rest(of prefix: String) -> String? { id.hasPrefix(prefix) ? String(id.dropFirst(prefix.count)) : nil }
    if let preset = rest(of: "gl.select.") {
      editsName = false
      editing = preset
      mark(preset)
      return
    }
    if let surface = rest(of: "gl.surface.").flatMap(GlassSurface.init), let item = picked?.item {
      picked = (item, surface)
      return
    }
    if let preset = rest(of: "gl.assign."), let surface = picked?.surface {
      library.assign(preset, to: surface)
      status = nil
      return
    }
    if let i = rest(of: "gl.removeShadow.").flatMap(Int.init) {
      library.update(preset.id) { if $0.shadows.indices.contains(i) { $0.shadows.remove(at: i) } }
      status = nil
      return
    }
    if let key = rest(of: "gl.open.") {
      openColor = openColor == key ? nil : key
      return
    }
    if let pair = rest(of: "gl.color.")?.split(separator: ":", maxSplits: 1), pair.count == 2 {
      return link(String(pair[0]), to: String(pair[1]))
    }
    switch id {
    case "gl.back":
      picked = nil
      if let story = cameFrom {
        cameFrom = nil
        host.showStory(story)
      }
    case "gl.addShadow":
      library.update(preset.id) {
        if $0.shadows.count < GlassStyle.maxShadows { $0.shadows.append(GlassShadow(y: 8, blur: 24, opacity: 0.12, color: "color.ink")) }
      }
      status = nil
    case "gl.new":
      if let new = library.duplicate(preset.id) {
        editing = new
        status = "⌘-click a piece to draw it in this."
      }
    case "gl.delete":
      editsName = false
      library.delete(preset.id)
      editing = GlassPreset.house.id
      status = nil
    case "cv.putBack": canvas.putBack()
    case "bd.image.choose": chooseImage? { [weak self] url in self?.pendingImage = url }
    case "bd.image.clear":
      canvas.backdrop.image = nil
      canvas.backdrop.imageName = nil
    case "gl.copy":
      if let data = try? library.encoded(), let json = String(data: data, encoding: .utf8) {
        host.copy?(json)
        status = "Copied the presets as JSON."
      }
    default:
      break
    }
  }
}

// MARK: - The finder

extension MaterialView {
  /// The presets, then every effect that changes something in one of them.
  var values: [FoundValue] {
    var values = library.presets.map {
      FoundValue(name: "gl.select.\($0.id)", label: $0.name, row: "gl.select.\($0.id)", folder: "gl.folder.presets",
                 words: "preset")
    }
    values.append(FoundValue(name: "gl.frostMacro", label: "Frost", row: "gl.frostMacro", words: "glass"))
    for stage in MaterialStage.all {
      for knob in stage.knobs where home(of: knob.id) != nil {
        values.append(FoundValue(name: knob.id, label: "\(knob.label) · \(stage.title)", row: knob.id,
                                 folder: "gl.folder.\(stage.key)", words: "glass"))
      }
    }
    for (id, label, folder) in [("gl.fringes", "Fringes · Refraction", "refraction"),
                                ("gl.lightAngle", "Light from · Bevel", "bevel"), ("gl.merge", "Merge distance", "merge")]
    where home(of: id) != nil {
      values.append(FoundValue(name: id, label: label, row: id, folder: "gl.folder.\(folder)", words: "glass"))
    }
    if home(of: "gl.folder.shadows") != nil {
      values.append(FoundValue(name: "gl.folder.shadows", label: "Drop shadows", row: "gl.folder.shadows",
                               folder: "gl.folder.shadows", words: "glass " + ShadowKnob.all.map(\.label).joined(separator: " ")))
    }
    return values
  }

  /// The preset to show an effect in: the one open, if it has a control for it there, or else the
  /// first that does.
  private func home(of id: String) -> GlassPreset? {
    func shows(_ preset: GlassPreset) -> Bool {
      let style = preset.style
      switch id {
      case "gl.fringes": return style.material.innerRefraction.w > 0
      case "gl.folder.shadows": return !style.shadows.isEmpty
      case "gl.m.tR", "gl.m.tG", "gl.m.tB":
        // Linked, they are the colour's.
        if AppTokens.color(named: style.tintColor) != nil { return false }
      default: break
      }
      return MaterialStage.knobs[id]?.changes(style.material) ?? true
    }
    return ([library.preset(editing)].compactMap { $0 } + library.presets).first(where: shows)
  }

  func open(value name: String, usedBy story: String?, _ host: StoryHost) {
    endTextEditing()
    cameFrom = nil
    picked = nil
    if name.hasPrefix("gl.select.") {
      editing = String(name.dropFirst("gl.select.".count))
    } else if let preset = home(of: name) {
      editing = preset.id
    }
    mark(editing)
  }
}
