import CoreGraphics
import Foundation
import ZeroKitCore
import ZeroKitUIAdapter

/// What a size is a measure of, for the view's folders and for which sizes can be tuned together.
enum ShapeKind: String, CaseIterable {
  case radius, size, gap

  var title: String {
    switch self {
    case .radius: "Radii"
    case .size: "Heights and widths"
    case .gap: "Gaps and insets"
    }
  }

  var help: String {
    switch self {
    case .radius: "Every corner radius."
    case .size: "How tall and wide things are."
    case .gap: "The space between things, and between an edge and what's in it."
    }
  }

  /// Tuned with their component only: a text size, how far rows and the bar travel as they come and go, and a gap that no
  /// menu is wide enough to show.
  private static let elsewhere: Set<String> = [
    AppTokens.SearchField.textSize.name, AppTokens.Menu.drift.name, AppTokens.PeriodSelect.rowDrift.name,
    AppTokens.SelectionBar.travel.name, AppTokens.Menu.detailGap.name,
  ]

  /// Nil for a token that isn't a shape or a space: a time, a count, an ink, a scale.
  init?(_ token: Token) {
    guard token.unit == "pt", !Self.elsewhere.contains(token.name) else { return nil }
    let name = token.name.lowercased()
    if name.contains("radius") {
      self = .radius
    } else if ["gap", "inset", "outset", "padding", "offset", "centre"].contains(where: name.contains) {
      self = .gap
    } else {
      self = .size
    }
  }
}

/// Shape and space, the home of the page's own sizes, and where every component's sizes are seen
/// beside their neighbours. A component's own sizes stay in its panel too: the same value there and here.
///
/// The panel shows what's focused and never what's toggled on: with nothing picked, every radius, then
/// the rest in closed folders; with a piece ⌘-clicked, that piece's sizes.
@MainActor
final class ShapeView: SystemView {
  static let listing = StoryInfo(id: "shape", name: "Shape and space", tier: .system,
                                 description: "Radii, heights and gaps, on two tables and the app's controls.")
  let info = ShapeView.listing

  /// The sizes no component owns, which are tuned only here. A size several components share goes here.
  let tokens: [Token] = AppTokens.Page.all + [AppTokens.DocTable.gapBelow, AppTokens.SelectionBar.bottomInset]

  /// Every size the view lists, its own first.
  private(set) lazy var listed: [Token] = tokens + AppTokens.sizes.filter { ShapeKind($0) != nil && !tokens.contains($0) }

  let toggles = [
    CanvasToggle(id: "table", name: "Table", help: "Two short tables with the selection bar docked under them.", startsOn: true),
    CanvasToggle(id: "controls", name: "Controls", help: "The app's controls, working.", startsOn: true, hasSettings: true),
    CanvasToggle(id: "nested", name: "Nested corners",
                 help: "A table's tray, card and row, drawn large. A pair that stops matching is marked.", startsOn: true),
    CanvasToggle(id: "guides", name: "Spacing guides", help: "The tables' and the bar's gaps with their numbers. Drag one to tune it."),
    CanvasToggle(id: "glass", name: "Glass", help: "A menu and its pill in glass, drawn large, as Nested corners does a table."),
    CanvasToggle(id: "heat", name: "Heat map", help: "The heat map and its timeline."),
  ]

  let canvas: CanvasStage
  let strip: ToggleStrip
  private let env: StoryEnvironment
  private let tablesPiece: TablesPiece
  private let cornersPiece: CornersPiece
  private let tables: CanvasItem
  private let corners: CanvasItem
  private let controlPieces: [CanvasItem]
  private let heat: CanvasItem
  /// A component brought on alone: the one a link came from, or the only one that shows the value picked.
  private var guest: CanvasItem?
  /// The toggles that were on before it came.
  private var beforeGuest: Set<String>?
  private var home: [CanvasItem] { [tables, corners] + controlPieces + [heat] }
  var pieces: [CanvasItem] { home + (guest.map { [$0] } ?? []) }

  /// The size open in the panel, by name.
  private(set) var chosen = ""
  private var piece: CanvasItem?
  private var cameFrom: String?
  private var status: String?
  /// Whether sizes that match the open one move with it.
  private var tied = true
  /// The sizes a drag is moving, as they matched when it began.
  private var held: [Token]?
  /// The guide being dragged, its value when it was taken hold of, and where.
  private var dragging: (guide: SpacingGuide, value: Double, from: CGPoint)?
  /// A menu opened to show the size picked.
  private var opened: CanvasItem?
  /// A folder to open, because what was picked is in it.
  private var folder: String?
  var isEditingText: Bool { false }
  var makeStory: (String, StoryEnvironment) -> (any ComponentStory)? = { _, _ in nil }
  /// The story whose panel tunes a size (set by the browser).
  var owner: (Token) -> StoryInfo? = { _ in nil }

  init(env: StoryEnvironment) {
    var env = env
    env.idPrefix = "cv.shape."
    self.env = env
    tablesPiece = TablesPiece(env)
    cornersPiece = CornersPiece()
    tables = CanvasItem(tablesPiece, at: CGPoint(x: 0.325, y: 0.49))
    corners = CanvasItem(cornersPiece, at: CGPoint(x: 0.815, y: 0.35))
    let homes = [
      "periodBar": CGPoint(x: 0.5, y: 0.045), "searchField": CGPoint(x: 0.66, y: 0.105), "layoutToggle": CGPoint(x: 0.2, y: 0.105),
      "filterMenu": CGPoint(x: 0.37, y: 0.105), "commands": CGPoint(x: 0.325, y: 0.87),
    ]
    controlPieces = CanvasItem.controls(env).map { CanvasItem($0.story, named: $0.name, at: homes[$0.id] ?? $0.home) }
    // The tables have a selection bar already.
    controlPieces.first { $0.id == "commands" }?.isShown = false
    let map = HeatmapStory(env)
    map.set("width", to: 264)
    heat = CanvasItem(map, at: CGPoint(x: 0.815, y: 0.74))
    canvas = CanvasStage(items: [], ui: env.ui)
    strip = ToggleStrip(ui: env.ui, prefix: "shape", toggles: toggles)
    canvas.items = pieces
    canvas.live = { [unowned self] in live }
    strip.setups.willApply = { [unowned self] in dropGuest() }
    tablesPiece.picked = { [unowned self] in chosen }
    tablesPiece.guided = { [unowned self] in strip.state.isOn("guides") }
    tablesPiece.isBarCovered = { [unowned self] in
      live.contains { $0.id == "commands" && $0.story.controls.contains { $0.key == "open" && $0.value == 1 } }
    }
    cornersPiece.showsTable = { [unowned self] in strip.state.isOn("nested") }
    cornersPiece.showsGlass = { [unowned self] in strip.state.isOn("glass") }
  }

  private var live: [CanvasItem] {
    let on = strip.state.isOn
    var live = guest.map { [$0] } ?? []
    // The guides are the tables', so they bring them.
    if on("table") || on("guides") { live.append(tables) }
    if on("nested") || on("glass") { live.append(corners) }
    if on("heat") { live.append(heat) }
    // Last, so an open menu can be ⌘-clicked over the tables.
    if on("controls") { live += controlPieces.filter(\.isShown) }
    return live
  }

  // MARK: What shows what

  /// The tooltip needs a pointer over the map, so it's brought on by itself.
  private static let tip = [AppTokens.Heatmap.tipRadius, AppTokens.Heatmap.tipWidth]

  /// What a tray with pills in it is drawn with.
  private static let control = [AppTokens.Page.controlHeight, AppTokens.Page.pillHeight, AppTokens.Page.controlRadius]

  /// The sizes a piece is drawn with, whichever toggles are on.
  private func sizes(of item: CanvasItem) -> [Token] {
    let own = item.story.tokens
    let sizes: [Token] = switch item.id {
    case "periodBar": own + AppTokens.PeriodSelect.all + Self.control
    case "layoutToggle", "filterMenu", "filterChip", "periodSelect": own + Self.control
    case "searchField": own + [AppTokens.Page.controlHeight, AppTokens.Page.controlRadius]
    // The gap under it needs a page's end.
    case "commands": own + AppTokens.SelectionBar.all.filter { $0 != AppTokens.SelectionBar.bottomInset }
    case "heatmap": own.filter { !Self.tip.contains($0) } + AppTokens.Timeline.all + [AppTokens.Page.hairline]
    case "tooltipPiece": Self.tip
    default: own
    }
    return sizes.filter { ShapeKind($0) != nil }
  }

  /// Whether a piece shows a size as things are.
  private func shows(_ item: CanvasItem, _ name: String) -> Bool {
    (item === corners ? cornersPiece.shown : sizes(of: item)).contains { $0.name == name }
  }

  private var outlined: [CanvasItem] {
    if let piece { return [piece] }
    return live.filter { $0 !== guest && shows($0, chosen) }
  }

  /// Opens a size in the panel, with something on the canvas that shows it.
  private func choose(_ name: String) {
    guard chosen != name else {
      chosen = ""
      closeOpened()
      return
    }
    pick(name)
  }

  private func pick(_ name: String) {
    guard let token = listed.first(where: { $0.name == name }), let kind = ShapeKind(token) else { return }
    chosen = name
    folder = folderID(kind)
    closeOpened()
    bring(token)
  }

  /// If nothing on the canvas shows it, the toggle that does comes on, or failing that its component does.
  private func bring(_ token: Token) {
    if let guest, shows(guest, token.name) { return reveal(token.name) }
    dropGuest()
    if !live.contains(where: { shows($0, token.name) }) {
      if let item = home.first(where: { sizes(of: $0).contains(token) }) {
        let toggle = item === tables ? "table" : item === heat ? "heat" : item === corners ? "nested" : "controls"
        if !strip.state.isOn(toggle) { strip.state.flip(toggle) }
        if !item.isShown { item.isShown = true }
      } else if token == AppTokens.Page.railRadius {
        invite { RailPiece($0) }
      } else if Self.tip.contains(token) {
        invite { TooltipPiece($0) }
      } else if let story = owner(token)?.id {
        invite { makeStory(story, $0) }
      }
    }
    // It takes a table with rows shown and rows to come, which is tall enough to need the canvas.
    if token == AppTokens.DocTable.moreButtonGap { strip.state.set(["table"]) }
    reveal(token.name)
  }

  /// Opens the menu, or poses the table, that a size only shows in.
  private func reveal(_ name: String) {
    let needsOpen: [(id: String, tokens: [Token])] = [
      ("periodBar", AppTokens.PeriodSelect.all), ("filterMenu", AppTokens.Menu.all), ("commands", AppTokens.Commands.all),
      ("rowMenu", AppTokens.Menu.all),
    ]
    let shown = live.filter { shows($0, name) }
    if shown.contains(where: { $0 === tables }) { return tablesPiece.reveal(name) }
    if shown.contains(where: { $0 === corners }) { return }
    for item in shown where needsOpen.contains(where: { $0.id == item.id && $0.tokens.contains { $0.name == name } }) {
      item.story.set("open", to: 1)
      opened = item
    }
  }

  private func closeOpened() {
    opened?.story.set("open", to: 0)
    opened = nil
  }

  private func invite(_ make: (StoryEnvironment) -> (any ComponentStory)?) {
    var env = env
    env.idPrefix = "cv.guest."
    guard let story = make(env) else { return }
    guest = CanvasItem(story, at: CGPoint(x: 0.5, y: 0.5))
    canvas.items = pieces
    beforeGuest = strip.state.on
    strip.state.set([])
  }

  private func dropGuest() {
    guard let guest else { return }
    guest.story.leave()
    if piece === guest { piece = nil }
    self.guest = nil
    canvas.items = pieces
    if let beforeGuest { strip.state.set(beforeGuest) }
    beforeGuest = nil
  }

  /// Opens `name` from elsewhere: with the component that asked on the canvas, or with what shows it here.
  func show(_ name: String, from story: String? = nil) {
    dropGuest()
    piece = nil
    cameFrom = story
    if let story { invite { makeStory(story, $0) } }
    pick(name)
  }

  // MARK: Drawing

  func drawStage(_ ctx: RenderContext, _ frame: StoryFrame, _ host: StoryHost) -> [DialHit] {
    if let folder {
      host.openFolder(folder)
      self.folder = nil
    }
    return drawCanvas(ctx, frame, host, showsBackdrop: false, outlined: outlined) { [self] id, b in
      guard id == "controls" else { return }
      for item in controlPieces {
        b.segmented("cv.show.\(item.id)", item.name, options: ["Off", "On"], selected: item.isShown ? 1 : 0)
      }
    }
  }

  // MARK: Panel

  var panelID: String { "shape.panel" }

  /// A piece's folders are its own, so they can start open.
  private func folderID(_ kind: ShapeKind) -> String { "sh.folder.\(piece == nil ? "" : "piece.")\(kind.rawValue)" }

  func sections(_ ctx: RenderContext, _ host: StoryHost) -> [PanelSection] {
    let used = piece.map { Set(sizes(of: $0)) }
    let sizes = listed.filter { used?.contains($0) ?? true }
    var sections = [PanelSection { [self] b in
      b.title(piece?.name ?? info.name, note: piece == nil ? "\(sizes.count) sizes" : info.name)
      var buttons: [(id: String, label: String, style: DialBuilder.ButtonStyle)] = [(id: "sh.copy", label: "Copy", style: .plain)]
      if piece != nil || cameFrom != nil { buttons.insert((id: "sh.back", label: "Back", style: .plain), at: 0) }
      b.buttons(buttons)
      if let status { b.note(status) }
    }]
    for kind in ShapeKind.allCases {
      let sizes = sizes.filter { ShapeKind($0) == kind }
      guard !sizes.isEmpty else { continue }
      sections.append(PanelSection(folder: folderID(kind), title: kind.title) { [self] b in
        for token in sizes { row(b, token) }
      })
    }
    return sections
  }

  private func ownerName(_ token: Token) -> String { tokens.contains(token) ? "Page" : owner(token)?.name ?? "" }

  private func row(_ b: DialBuilder, _ token: Token) {
    b.listRow("sh.pick.\(token.name)", token.label, detail: "\(ownerName(token)) \(token.formatted(token.value))",
              selected: token.name == chosen, modified: TokenLibrary.shared.isUnsaved(token))
    guard token.name == chosen else { return }
    b.slider("sh.token.\(token.name)", token.label, value: token.value, range: token.range, step: token.step,
             format: token.formatted)
    let others = (held ?? Self.matching(token, in: listed)).filter { $0 != token }
    if !others.isEmpty {
      b.segmented("sh.tie", "Tune together", options: ["Off", "On"], selected: tied ? 1 : 0)
      for other in others { b.note("\(tied ? "Moves" : "Matches") \(ownerName(other)) · \(other.label)") }
    }
    b.space(DialStyle.gap)
  }

  /// The sizes of the same kind that are exactly as big as `token`, itself among them.
  static func matching(_ token: Token, in tokens: [Token]) -> [Token] {
    tokens.filter { ShapeKind($0) == ShapeKind(token) && $0.value == token.value }
  }

  func help(_ id: String, _ host: StoryHost) -> String? {
    if let toggle = toggles.first(where: { id == ToggleStrip.helpID($0.id) }) { return toggle.help }
    if id.hasPrefix("cv.show.") { return "Shows or hides this control on the canvas." }
    if id.hasPrefix("sh.pick.") { return listed.first { "sh.pick.\($0.name)" == id }?.help }
    if id.hasPrefix("sh.token.") { return listed.first { "sh.token.\($0.name)" == id }?.help }
    if id.hasPrefix("sh.folder.") { return ShapeKind.allCases.first { id.hasSuffix(".\($0.rawValue)") }?.help }
    switch id {
    case "sh.tie": return "On, a slider or a guide moves every size of this kind that matches this one, as one step to undo."
    case "sh.copy": return "Copies the sizes as JSON."
    case "sh.back": return "Back to every size, or to the story whose link brought you here."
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
    guard !strip.covers(point) else { return false }
    let p = zoom.content(point)
    // A piece dragged over the tables keeps its presses.
    if canvas.frame.contains(point), canvas.item(at: point) === tables,
       let guide = tablesPiece.guides.last(where: { $0.contains(p) }) {
      if chosen != guide.token.name { pick(guide.token.name) }
      dragging = (guide, guide.token.value, p)
      return true
    }
    return canvas.press(at: point)
  }

  func canvasDragged(to point: CGPoint, held: Bool, zoom: StageZoom, hits: [DialHit]) {
    guard let dragging else { return canvas.dragged(to: point) }
    let p = zoom.content(point)
    set(dragging.guide.token, to: dragging.guide.value(
      from: dragging.value, draggedBy: CGVector(dx: p.x - dragging.from.x, dy: p.y - dragging.from.y)))
  }

  func canvasReleased(at point: CGPoint, held: Bool) {
    guard dragging != nil else { return canvas.released() }
    dragging = nil
    self.held = nil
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
    closeOpened()
    dropGuest()
    canvas.leave()
    cameFrom = nil
    held = nil
    dragging = nil
  }

  // MARK: Saved values

  var hasUnsaved: Bool { listed.contains(where: TokenLibrary.shared.isUnsaved) }

  var selection: String? { piece.map { "\($0.id)/\(chosen)" } ?? chosen }

  func restore(selection: String, _ host: StoryHost) {
    let parts = selection.split(separator: "/", omittingEmptySubsequences: false)
    piece = parts.count == 2 ? pieces.first { $0.id == parts[0] } : nil
    let name = String(parts.last ?? "")
    if name.isEmpty { chosen = "" } else if name != chosen { pick(name) }
  }

  /// Sets a size, and those tuned with it.
  private func set(_ token: Token, to value: Double) {
    let moved = tied ? held ?? Self.matching(token, in: listed) : [token]
    held = moved
    for token in moved { TokenLibrary.shared.set(token.usable(value), for: token) }
    status = nil
    // A press on the panel closes an open menu; what's being tuned should show.
    if let opened { opened.story.set("open", to: 1) }
  }

  func handle(_ event: PanelEvent, _ host: StoryHost) {
    func token(_ id: String) -> Token? { listed.first { "sh.token.\($0.name)" == id } }
    switch event {
    case .press(let id): press(id, host)
    case .choose(let row, let i):
      if row == "sh.tie" { tied = i == 1 }
      if let item = controlPieces.first(where: { "cv.show.\($0.id)" == row }) { item.isShown = i == 1 }
    case .set(let id, let value):
      if let token = token(id) { set(token, to: value) }
    case .typed(let id, let value):
      if let token = token(id) { set(token, to: value) }
      held = nil
    case .commit: held = nil
    }
  }

  private func press(_ id: String, _ host: StoryHost) {
    if id.hasPrefix("sh.pick.") { return choose(String(id.dropFirst("sh.pick.".count))) }
    switch id {
    case "sh.back":
      if piece != nil {
        piece = nil
      } else if let story = cameFrom {
        cameFrom = nil
        dropGuest()
        host.showStory(story)
      }
    case "cv.putBack": canvas.putBack()
    case "sh.copy":
      let values = Dictionary(uniqueKeysWithValues: listed.map { ($0.name, $0.value) })
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      if let data = try? encoder.encode(values), let json = String(data: data, encoding: .utf8) {
        host.copy?(json)
        status = "Copied the sizes as JSON."
      }
    default:
      break
    }
  }
}

// MARK: - The finder

extension ShapeView {
  /// The sizes tuned only here. A component's are found in the component.
  var values: [FoundValue] {
    tokens.map { token in
      FoundValue(token, row: "sh.token.", folder: "sh.folder.\(ShapeKind(token)?.rawValue ?? "")")
    }
  }

  func open(value name: String, usedBy story: String?, _ host: StoryHost) { show(name) }
}
