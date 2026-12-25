import CoreGraphics
import Foundation
import ZeroKitMotion
import ZeroKitComponents
import ZeroKitCore
import ZeroKitUIAdapter

/// The component browser (the third rail item, `.clients`), after the SolidJS playground's
/// shell: a sidebar of stories by tier, the story's stage, and its DialKit panel. Every story is a
/// `ComponentStory`: it draws its stage and says what its panel holds, and the browser keeps what
/// they share (the list, undo, comparing, finding, zoom and which folders are open).
@MainActor
final class ComponentBrowser: PanelPage {
  /// Every story, by id.
  let stories: [String: any ComponentStory]
  /// The sidebar: every story, by tier then name.
  private let infos: [StoryInfo]
  private var storyID = "docRow"

  /// The right panel's help mode, shared by every story.
  let help: DialHelp
  /// The slider value being typed, in any story's panel.
  private let entry: DialEntry
  private let ui: ZeroKitRenderer
  private let history: TuningHistory
  private let settings = StageSettings()
  /// The sidebar's search field.
  private let find: StoryFind
  private let panel: PanelControls
  private let host: StoryHost
  /// A slider is being moved: one step to undo.
  private var isSliding = false
  /// The app's scenes no story shows.
  private let missing: [String]
  /// The stories whose Save would change its file, and the libraries' revisions they were found at.
  private var unsaved: Set<String> = []
  private var unsavedRevisions: [Int] = []
  /// While S is held the app shows the saved values; these are the ones to go back to.
  private var tuned: Tuning?
  /// The Material view, which the platform layer hands an image chooser.
  let material: MaterialView
  private let color: ColorView
  private let type: TypeView
  private let motion: MotionView
  private let shape: ShapeView
  /// The panel shows the list of changes in the story's place.
  private var showsChanges = false
  /// What differs from the files, as of `unsavedRevisions`.
  private var changes: [Change] = []
  /// The last thing the list did.
  private var changesStatus: String?
  /// The stage's zoom, shared by every story and reset when the story changes.
  let zoom = StageZoom()

  /// Hands text to the clipboard (set by the platform layer).
  var copy: ((String) -> Void)? {
    get { host.copy }
    set { host.copy = newValue }
  }

  private var openFolders: Set<String> = [
    "cb.folder.content", "cb.folder.states", "cb.folder.glass", "cb.folder.tokens", "cb.folder.parts", "cb.folder.motion",
    "mo.folder.list",
    "color.folder.colors", "color.folder.inks", "color.folder.ink", "cb.folder.ink",
    "gl.folder.presets", "gl.folder.backdrop", "gl.folder.refraction", "gl.folder.shadows",
    "ty.folder.styles",
    "sh.folder.radius", "sh.folder.piece.radius", "sh.folder.piece.size", "sh.folder.piece.gap",
  ]

  // Pointer.
  private var pointer: CGPoint?
  /// A press the story holds.
  private var holdsStage = false
  private var hits: [DialHit] = []
  private static let listID = "cb.list"
  /// The story whose sidebar row the next frame scrolls to.
  private var revealing: String?
  /// The panel row a found value opened at, until the panel has scrolled to it and drawn it there.
  private var seeking: (row: String, hasScrolled: Bool, isLastTry: Bool)?
  private var lastArea: CGRect = .zero
  private let systemReducesMotion: () -> Bool

  init(_ env: StoryEnvironment, history: TuningHistory) {
    self.history = history
    help = DialHelp()
    ui = env.ui
    entry = DialEntry(ui: env.ui)
    find = StoryFind(ui: env.ui)
    panel = PanelControls(ui: env.ui)
    var env = env
    let system = env.reduceMotion
    systemReducesMotion = system
    env.reduceMotion = { [settings] in settings.reduceMotion ?? system() }
    host = StoryHost(settings: settings, panel: panel, reduceMotion: env.reduceMotion)
    material = MaterialView(env: env)
    color = ColorView(env: env, table: Self.tablePiece)
    type = TypeView(env: env, table: Self.tablePiece)
    motion = MotionView(env: env)
    shape = ShapeView(env: env)
    let all: [any ComponentStory] = [
      IconsStory(), StatusIconStory(), PaidRingStory(), ParagraphStory(),
    ] + Self.components.map { $0(env) } + [
      motion, material, color, type, shape,
    ]
    stories = Dictionary(uniqueKeysWithValues: all.map { ($0.info.id, $0) })
    infos = all.map(\.info).sorted {
      (StoryTier.allCases.firstIndex(of: $0.tier)!, $0.name) < (StoryTier.allCases.firstIndex(of: $1.tier)!, $1.name)
    }
    missing = StoryFind.scenes().filter { [infos] scene in !infos.contains { $0.name == scene || $0.covers.contains(scene) } }
    host.storyNamed = { [unowned self] id in stories[id] }
    host.showStory = { [unowned self] id in show(id) }
    host.showMotion = { [unowned self] name in
      let from = storyID
      show(motion.info.id)
      motion.show(name, from: from, host)
    }
    // A story's controls fade as fast as the rest of it plays. Motion's canvas has a speed of its own.
    ui.pace = { [unowned self] ref in
      if ref.instance.hasPrefix("story.") { return host.speed }
      return ref.instance.hasPrefix("cv.motion.") ? motion.speed : 1
    }
    motion.makeStory = { Self.story($0, $1) }
    motion.players = { [unowned self] name in
      Self.playerOrder.filter { stories[$0]?.motions.contains { $0.name == name } == true }
    }
    color.makeStory = { Self.story($0, $1) }
    type.makeStory = { Self.story($0, $1) }
    shape.makeStory = { Self.story($0, $1) }
    let owners = Dictionary(all.flatMap { story in story.tokens.map { ($0.name, story.info) } }) { first, _ in first }
    shape.owner = { owners[$0.name] }
    host.openFolder = { [unowned self] in openFolders.insert($0) }
    host.showText = { [unowned self] name in
      let from = storyID
      show(type.info.id)
      type.show(name, from: from)
    }
    host.showColor = { [unowned self] name in
      let from = storyID
      show(color.info.id)
      color.show(name, from: from)
    }
    host.showMaterial = { [unowned self] surface in
      let from = storyID
      show(material.info.id)
      material.show(surface, from: from)
    }
  }

  /// Which component Motion takes for a transition several play: the first here.
  static let playerOrder = [
    "periodBar", "layoutToggle", "periodSelect", "filterChip", "filterMenu", "rowMenu", "commands", "tableHeader",
    "docTable", "sectionHeader", "morphingTable", "selectionBar", "heatmap", "timelineScrubber", "scrollTable",
    "rail",
  ]

  /// The components that need what stories draw with, so a view can make a second copy of one.
  private static let components: [(StoryEnvironment) -> any ComponentStory] = [
    { TrayStory($0) }, { ClientAvatarStory($0) }, { CheckboxStory($0) }, { DocRowStory($0) }, { SelectionBarStory($0) },
    { SearchFieldStory($0) }, { PeriodSelectStory($0) }, { LayoutToggleStory($0) }, { PeriodBarStory($0) },
    { SectionHeaderStory($0) }, { TableHeaderStory($0) }, { TimelineStory($0) }, { HeatmapStory($0) },
    { DocTableStory($0) }, { MorphingTableStory($0) }, { ScrollTableStory($0) }, { FilterMenuStory($0) }, { FilterChipStory($0) },
    { RowMenuStory($0) }, { CommandsStory($0) }, { RailStory($0) },
  ]

  private static func story(_ id: String, _ env: StoryEnvironment) -> (any ComponentStory)? {
    if id == "icons" { return IconsStory() }
    if id == "statusIcon" { return StatusIconStory() }
    if id == "paidRing" { return PaidRingStory() }
    if id == "paragraph" { return ParagraphStory() }
    return components.lazy.map { $0(env) }.first { $0.info.id == id }
  }

  /// A view's table, drawing with what a table and its heading do.
  private static func tablePiece(_ env: StoryEnvironment) -> TablePiece {
    let row = DocRowStory(env), heading = SectionHeaderStory(env)
    let more = AppTokens.Inks.tableMore
    // A row draws these only under the pointer, before an avatar's picture is painted, or in the Paid
    // column, which this table is too narrow for, so picking one brings on a piece that shows it.
    let unseen = [AppTokens.Palette.avatarFill.name, AppTokens.Palette.ringTrack.name]
    let paints = row.paints.filter { !unseen.contains($0.name) } + heading.paints
    return TablePiece(env, inks: row.swaps.inks + heading.swaps.inks + [more], paints: paints,
                      styles: row.styles + heading.styles + [AppTokens.Text.header])
  }

  /// The story showing.
  private var story: any ComponentStory { stories[storyID]! }

  // MARK: Layout

  static let sidebarWidth: CGFloat = 200
  private static let inset: CGFloat = 16
  /// The sidebar's Undo and Redo, below its list.
  private static let footerHeight: CGFloat = 122
  /// Its title and search field, above the list.
  private static let headerHeight: CGFloat = 84

  private func sidebar(in area: CGRect) -> CGRect {
    CGRect(x: area.minX + Self.inset, y: area.minY + Self.inset, width: Self.sidebarWidth,
           height: area.height - Self.inset * 2)
  }

  /// Where the story draws: everything right of the sidebar.
  private func storyArea(in area: CGRect) -> CGRect {
    let side = sidebar(in: area)
    return CGRect(x: side.maxX, y: area.minY, width: max(0, area.maxX - side.maxX), height: area.height)
  }

  private func panel(in area: CGRect) -> CGRect {
    let maxH = area.height - Self.inset * 2
    return CGRect(x: area.maxX - Self.inset - DialStyle.panelWidth, y: area.minY + Self.inset, width: DialStyle.panelWidth,
                  height: max(120, min(maxH, max(0, panel.contentHeight(panelID) - 6) + 20 + help.footerHeight)))
  }

  // MARK: Drawing

  func draw(in ctx: RenderContext, area: CGRect) {
    ctx.withClip(area) { drawPanels(in: ctx, area: area) }
  }

  private func drawPanels(in ctx: RenderContext, area: CGRect) {
    lastArea = area
    findUnsaved()
    panel.send = { [weak self] in self?.handle($0) }
    entry.left = { [weak self] in self?.finishEntry() }
    find.changed = { [weak self] in self?.findChanged() }
    entry.beginFrame()
    defer { entry.endFrame() }
    let hovered = pointer.flatMap { p in hits.last(where: { $0.rect.contains(p) })?.id }
    var collected: [DialHit] = []
    drawSidebar(ctx, sidebar(in: area), hovered: hovered, into: &collected)
    let pick = story.pick(host)
    for source in story.stateSources { source.held = pick.flatMap { style, phase in phase.map { [style.id: $0] } } ?? [:] }
    let storyRect = storyArea(in: area), panelRect = panel(in: storyRect)
    collected += story.drawStage(ctx, StoryFrame(area: storyRect, panel: panelRect, zoom: zoom, pointer: pointer,
                                                 hovered: hovered), host)
    drawPanel(ctx, panelRect, hovered: hovered, into: &collected)
    zoom.drawControl(ctx, hovered: pointer, panel: panel)
    hits = collected
  }

  /// Finds what there is to save, when a value or a file has changed. While S is held
  /// they stay as they were: the app is only showing the saved values.
  private func findUnsaved() {
    let revisions = [TokenLibrary.shared.revision, MotionLibrary.shared.revision, GlassPresetLibrary.shared.revision, StyleLibrary.revision]
    guard tuned == nil, revisions != unsavedRevisions else { return }
    unsavedRevisions = revisions
    unsaved = Set(stories.filter { $0.value.hasUnsaved }.keys)
    changes = Change.between(.saved, .current, names: names)
  }

  /// What each token is called in the list of changes, by its name.
  private(set) lazy var names: [String: String] = {
    var names: [String: String] = [:]
    for story in stories.values {
      for token in story.tokens { names[token.name] = "\(story.info.name) · \(token.label)" }
      for style in story.states {
        for token in style.tokens { names[token.name] = "\(story.info.name) · \(style.title(of: token))" }
      }
    }
    for color in AppTokens.namedColors {
      for part in color.parts { names[part.name] = "\(color.label) · \(part.label)" }
    }
    for strength in AppTokens.strengths { names[strength.name] = "\(strength.label) · Strength" }
    for style in AppTokens.Text.all + KitTokens.texts {
      for part in style.parts { names[part.name] = "\(style.label) · \(part.label)" }
    }
    for token in KitTokens.sizes { names[token.name] = "Kit · \(token.label)" }
    for style in KitTokens.States.all {
      for token in style.tokens { names[token.name] = "Kit · \(style.title(of: token))" }
    }
    return names
  }()

  private func drawSidebar(_ ctx: RenderContext, _ rect: CGRect, hovered: String?, into hits: inout [DialHit]) {
    DialBuilder.card(ctx, rect)
    drawHeader(ctx, rect, hovered: hovered, into: &hits)
    let clip = CGRect(x: rect.minX + 1, y: rect.minY + Self.headerHeight, width: rect.width - 2,
                      height: rect.height - Self.headerHeight - 1 - Self.footerHeight)
    var rows: [DialHit] = []
    panel.scroll(ctx, Self.listID, box: clip) { offset in
      let b = DialBuilder(ctx: ctx, x: rect.minX + DialStyle.insetX, width: rect.width - DialStyle.insetX * 2,
                          top: clip.minY - offset, clip: clip, hovered: hovered, panel: panel)
      let start = b.y
      ctx.withClip(clip) {
        let marked = (find.isFocused ? find.highlight : nil) ?? "cb.story.\(storyID)"
        let sections = sections
        for (title, rows) in sections {
          b.caption(title)
          for row in rows {
            b.listRow(row.id, row.label, detail: "", selected: row.id == marked,
                      modified: row.value == nil && unsaved.contains(row.story))
          }
        }
        if sections.isEmpty { b.note("Nothing matches.") }
        if find.words.isEmpty, !missing.isEmpty {
          b.caption("Not in the playground yet")
          for name in missing { b.dimmedRow(name) }
        }
        b.space(4)
      }
      rows = b.hits
      return b.y - start + 7
    }
    revealRow(in: clip.height)
    hits.append(contentsOf: rows)
    drawFooter(ctx, rect, hovered: hovered, into: &hits)
  }

  /// The title and the search field, which stay put while the list scrolls under them.
  private func drawHeader(_ ctx: RenderContext, _ rect: CGRect, hovered: String?, into hits: inout [DialHit]) {
    let area = CGRect(x: rect.minX + 1, y: rect.minY + 1, width: rect.width - 2, height: Self.headerHeight - 1)
    let b = DialBuilder(ctx: ctx, x: rect.minX + DialStyle.insetX, width: rect.width - DialStyle.insetX * 2,
                        top: rect.minY + 4, clip: area, hovered: hovered, panel: panel)
    b.title("Components", note: "\(infos.count)")
    hits.append(contentsOf: find.draw(ctx, in: CGRect(x: b.x, y: b.y, width: b.width, height: 32), hovered: hovered))
    if panel.offset(Self.listID) > 0 {
      ctx.addRect(CGRect(x: b.x, y: rect.minY + Self.headerHeight - 1, width: b.width, height: 1), fill: DialStyle.border)
    }
  }

  /// The list: the stories found, by tier, and then the values, by the story that's their home.
  private var sections: [(title: String, rows: [FindRow])] {
    let words = find.words
    let tiers = StoryTier.allCases.map { tier in
      (title: tier.rawValue, rows: infos.filter { $0.tier == tier && find.matches($0) }.map { FindRow($0) })
    }
    let homes = words.isEmpty ? [] : infos.map { info in
      (title: "In \(info.name)", rows: (stories[info.id]?.values ?? []).filter { $0.matches(words, in: info.name) }
        .map { FindRow($0, in: info) })
    }
    return (tiers + homes).filter { !$0.rows.isEmpty }
  }

  /// Scrolls the panel to the value just found, and puts the keyboard on it if it's a slider. Waits
  /// while the panel is still finding its height, which it scrolls within.
  private func reveal(_ found: CGRect?, in clip: CGRect, isSettled: Bool) {
    guard let sought = seeking, isSettled else { return }
    seeking = nil
    guard let found else { return }
    // A picked row has its sliders under it, so it takes a place near the top.
    if !sought.hasScrolled, found.minY < clip.minY + 8 || found.maxY > clip.maxY - 160 {
      panel.scroll(panelID, to: max(0, panel.offset(panelID) + found.minY - clip.minY - 80))
      seeking = (sought.row, true, false)
    } else if !panel.focusSlider(sought.row), !sought.isLastTry {
      seeking = (sought.row, true, true)
    }
  }

  /// Scrolls the list just far enough to show the row asked for, in `height` of it.
  private func revealRow(in height: CGFloat) {
    guard let id = revealing else { return }
    revealing = nil
    var top: CGFloat = 0
    for (_, rows) in sections {
      top += DialBuilder.captionStep
      if let i = rows.firstIndex(where: { $0.id == id }) {
        top += CGFloat(i) * DialBuilder.listStep
        // Its section's heading comes along with the first row.
        panel.scroll(Self.listID, to: min(max(panel.offset(Self.listID), top + DialBuilder.listStep + 4 - height),
                                          i == 0 ? top - DialBuilder.captionStep : top))
        return
      }
      top += CGFloat(rows.count) * DialBuilder.listStep
    }
  }

  /// Undo and Redo under the list, and what S does while there's something to compare.
  private func drawFooter(_ ctx: RenderContext, _ rect: CGRect, hovered: String?, into hits: inout [DialHit]) {
    let area = CGRect(x: rect.minX + 1, y: rect.maxY - 1 - Self.footerHeight, width: rect.width - 2, height: Self.footerHeight)
    ctx.addRect(CGRect(x: rect.minX + DialStyle.insetX, y: area.minY, width: rect.width - DialStyle.insetX * 2, height: 1),
                fill: DialStyle.border)
    let b = DialBuilder(ctx: ctx, x: rect.minX + DialStyle.insetX, width: rect.width - DialStyle.insetX * 2,
                        top: area.minY + 11, clip: area, hovered: hovered, panel: panel, help: PanelHelp.browser)
    let count = changes.count
    b.buttons([(id: "changes.open", label: count == 0 ? "Changes" : "Save \(count) \(count == 1 ? "change" : "changes")…",
                style: count == 0 ? .plain : .primary)])
    b.buttons([(id: "cb.undo", label: "Undo", style: history.canUndo ? .plain : .disabled),
               (id: "cb.redo", label: "Redo", style: history.canRedo ? .plain : .disabled)])
    let x = rect.minX + DialStyle.insetX + 2, midY = b.y + 9
    func line(_ s: String, _ color: SIMD4<Float>) {
      _ = ctx.drawText(s, xPt: Float(x), yPt: DialStyle.top(centringCapsOn: midY, size: 12, scale: CGFloat(ctx.scale)),
                       role: .systemMedium, sizePt: 12, color: color)
    }
    if tuned != nil {
      line("Showing saved values", DialStyle.focus)
    } else if !unsaved.isEmpty {
      DialBuilder.keyHint(ctx, x: x, midY: midY, before: "Hold", key: "S", after: "to see saved values")
    } else {
      line("Everything is saved", DialStyle.textTertiary)
    }
    hits.append(contentsOf: b.hits)
  }

  private func drawPanel(_ ctx: RenderContext, _ rect: CGRect, hovered: String?, into hits: inout [DialHit]) {
    let story = story
    DialBuilder.card(ctx, rect)
    let clip = help.content(of: rect)
    host.clip = clip
    let sections = showsChanges ? changeSections() : story.sections(ctx, host)
    var rows: [DialHit] = []
    var drawn: [DialControl] = []
    var found: CGRect?
    let height = panel.contentHeight(panelID)
    panel.scroll(ctx, panelID, box: clip) { offset in
      let b = DialBuilder(ctx: ctx, x: rect.minX + DialStyle.insetX, width: rect.width - DialStyle.insetX * 2,
                          top: rect.minY + 4 - offset, clip: clip, hovered: hovered, panel: panel,
                          pressed: story.pressedControl, entry: entry,
                          help: { [host] id in id.hasPrefix("changes.") ? PanelHelp.changes(id) : story.help(id, host) })
      b.sought = seeking?.row
      let start = b.y
      ctx.withClip(clip) {
        for section in sections {
          if let folder = section.folder {
            if b.folder(folder, section.title, open: openFolders.contains(folder)) { section.rows(b) }
          } else {
            section.rows(b)
          }
        }
        b.space(4)
      }
      rows = b.hits
      drawn = b.controls
      found = b.foundRow
      return b.y - start + 6
    }
    reveal(found, in: clip, isSettled: panel.contentHeight(panelID) == height)
    help.draw(ctx, panel.ui, panel: rect, controls: drawn, outside: story.stripControls, pointer: pointer,
              pressed: story.pressedControl != nil || panel.isDragging)
    hits.append(contentsOf: rows)
  }

  private var panelID: String { showsChanges ? "changes.panel" : story.panelID }

  // MARK: The list of changes

  /// Everything that differs from the files, from any view, each with Revert and Built-in value; then
  /// what is saved but differs from the app's built-in values.
  private func changeSections() -> [PanelSection] {
    let changes = changes, saved = Tuning.saved, builtIn = Tuning.builtIn(keeping: saved)
    let awayFromBuiltIn = Set(Change.between(.builtIn(keeping: .current), .current, names: names).map(\.id))
    let listed = Set(changes.map(\.id))
    let older = Change.between(builtIn, saved, names: names).filter { !listed.contains($0.id) }
    var sections = [PanelSection { [self] b in
      b.title("Changes", note: changes.isEmpty ? "Nothing unsaved" : "\(changes.count) unsaved")
      b.buttons([(id: "changes.save", label: "Save", style: changes.isEmpty ? .disabled : .primary),
                 (id: "changes.copy", label: "Copy", style: changes.isEmpty ? .disabled : .plain),
                 (id: "changes.done", label: "Done", style: .plain)])
      if let changesStatus { b.note(changesStatus) }
    }]
    sections.append(PanelSection { b in
      for change in changes {
        b.space(4)
        b.note(change.title, color: DialStyle.textPrimary)
        b.note("\(change.from) → \(change.to)")
        b.buttons([(id: "changes.revert.\(change.id)", label: "Revert", style: .plain),
                   (id: "changes.builtIn.\(change.id)", label: "Built-in value",
                    style: awayFromBuiltIn.contains(change.id) ? .plain : .disabled)], about: change.title)
      }
    })
    if !older.isEmpty {
      sections.append(PanelSection(folder: "changes.folder.saved", title: "Saved, not built-in (\(older.count))") { b in
        for change in older {
          b.space(4)
          b.note(change.title, color: DialStyle.textPrimary)
          b.note("\(change.from) → \(change.to)")
          b.buttons([(id: "changes.builtIn.\(change.id)", label: "Built-in value", style: .plain)], about: change.title)
        }
      })
    }
    return sections
  }

  private func pressChanges(_ id: String) {
    func rest(of prefix: String) -> String? { id.hasPrefix(prefix) ? String(id.dropFirst(prefix.count)) : nil }
    if let key = rest(of: "changes.revert.") {
      changes.first { $0.id == key }?.restore(from: .saved)
      changesStatus = nil
      return
    }
    if let key = rest(of: "changes.builtIn.") {
      let saved = Tuning.saved, builtIn = Tuning.builtIn(keeping: saved)
      let change = changes.first { $0.id == key }
        ?? Change.between(builtIn, saved, names: names).first { $0.id == key }
      change?.restore(from: builtIn)
      changesStatus = nil
      return
    }
    switch id {
    case "changes.open": showsChanges.toggle()
    case "changes.done": showsChanges = false
    case "changes.copy":
      host.copy?(Change.text(changes))
      changesStatus = "Copied the list."
    case "changes.save":
      do {
        changesStatus = "Saved to \(try Tuning.save().joined(separator: " and "))"
      } catch {
        changesStatus = "Couldn't save: \(error.localizedDescription)"
      }
    default: break
    }
    if id == "changes.open" {
      story.endTextEditing()
      changesStatus = nil
      panel.scroll("changes.panel", to: 0)
    }
  }

  // MARK: Frames

  func advance(dtMs: Double) -> Bool {
    let playing = story.advance(dtMs: story.followsPlaybackSpeed ? dtMs * host.speed : dtMs)
    return help.advance(dtMs: dtMs) || playing
  }

  func tokensChanged() {
    for story in stories.values { story.tokensChanged() }
  }

  // MARK: Input

  private func isOverSidebar(_ point: CGPoint?) -> Bool {
    point.map { sidebar(in: lastArea).contains($0) } ?? false
  }

  func pointerMoved(to point: CGPoint?) -> Bool {
    let before = pointer
    pointer = point
    entry.pointer = point
    story.canvasPointerMoved(to: point, overSidebar: isOverSidebar(point), zoom: zoom)
    // Immediate mode: any move may change a hover (a control's, a row's), so draw.
    return before != point
  }

  /// Returns whether the press landed on the browser. Every press inside it is claimed, so
  /// nothing on the stage reaches the app's own actions.
  func press(at point: CGPoint) -> Bool {
    let area = lastArea
    pointer = point
    entry.pointer = point
    showSaved(false)
    if entry.isEditing { finishEntry() }
    history.begin(at: place)
    if sidebar(in: area).contains(point) {
      story.endTextEditing()
    } else {
      holdsStage = story.canvasPress(at: point, in: storyArea(in: area), zoom: zoom, hits: hits)
    }
    return area.contains(point)
  }

  var takesEveryPress: Bool { true }

  /// With Option held, takes hold of what moves a piece on a view's canvas, or shows a toggle alone. With ⌘, picks a piece on a
  /// view's canvas, instead of using it.
  func pressBeforeParts(at point: CGPoint, modifiers: KeyModifiers) -> Bool {
    guard !sidebar(in: lastArea).contains(point) else { return false }
    return modifiers.contains(.option) && story.beginMove(at: point, zoom: zoom) || modifiers.contains(.command) && story.select(at: point)
  }

  /// What a panel's control asked for.
  private func handle(_ event: PanelControls.Event) {
    showSaved(false)
    switch event {
    case .press(let id):
      if entry.isEditing { finishEntry() }
      if id.hasPrefix("zoom.") { return zoom.press(id) }
      if let slider = id.hasSuffix(".type") ? String(id.dropLast(".type".count)) : nil,
         let hit = hits.last(where: { $0.id == slider }) {
        story.endTextEditing()
        return entry.begin(hit)
      }
      // Undo and Redo are not themselves steps.
      if id == "cb.undo" || id == "cb.redo" { return press(id) }
      step { press(id) }
    case .choose(let row, let i):
      step {
        if row.hasPrefix("cb.stage.") {
          setStage(String(row.dropFirst("cb.stage.".count)), to: i)
        } else {
          story.handle(.choose(row, i), host)
        }
      }
    case .set(let id, let value):
      if !isSliding {
        history.begin(at: place)
        isSliding = true
      }
      story.handle(.set(id, value), host)
    case .commit(let id):
      story.handle(.commit(id), host)
      isSliding = false
      history.end()
    case .type: break
    }
  }

  /// One change, as one step to undo.
  private func step(_ change: () -> Void) {
    history.begin(at: place)
    change()
    history.end()
  }

  func drag(to point: CGPoint) -> Bool {
    pointer = point
    entry.pointer = point
    story.canvasDragged(to: point, held: holdsStage, zoom: zoom, hits: hits)
    return true
  }

  func release(at point: CGPoint) -> Bool {
    let held = holdsStage
    holdsStage = false
    story.canvasReleased(at: point, held: held)
    if !isSliding { history.end() }
    return true
  }

  func scroll(by dy: CGFloat, wheel: Bool, momentum: Bool) -> Bool {
    guard let p = pointer else { return false }
    // The panels scroll as parts; this is what the stage does with the rest.
    if zoom.isZoomed, zoom.stage.contains(p) { return zoom.pan(dx: 0, dy: dy) }
    return zoom.stage.contains(p) && story.scroll(by: dy)
  }

  /// A sideways swipe over the zoomed stage, or over the story's heat map or timeline.
  func swipe(_ swipe: PanelSwipe) -> Bool {
    if swipe.zone == StageZoom.zoneID { return zoom.pan(dx: swipe.dx, dy: 0) }
    let onTimeline = swipe.zone == Heatmap.timelineZoneID
    guard onTimeline || swipe.zone == Heatmap.zoneID, !swipe.isMomentum else { return false }
    return story.swipe(dx: swipe.dx, onTimeline: onTimeline, began: swipe.began, ended: swipe.ended, cancelled: swipe.cancelled)
  }

  var zooms: Bool { true }

  /// Zooms the stage about the pointer.
  func zoom(by ratio: CGFloat) -> Bool { zoom.zoom(to: zoom.factor * ratio, at: pointer) }

  /// The pointer the story wants at `point`.
  func cursor(at point: CGPoint) -> TimelineCursor? {
    story.cursor(at: holdsStage ? zoom.content(point) : zoom.stagePoint(point))
  }

  /// ⌘+, ⌘− and ⌘0 zoom the stage. The keys of a value being typed come before the controls', so Tab goes on to the next slider.
  func keyBeforeParts(_ event: KeyEvent) -> Bool {
    guard event.modifiers.contains(.command) else { return entry.isEditing && storyKey(event) }
    switch event.charactersIgnoringModifiers {
    case "=", "+": zoom.step(1, at: pointer)
    case "-", "_": zoom.step(-1, at: pointer)
    case "0": zoom.reset()
    default: return entry.isEditing && storyKey(event)
    }
    return true
  }

  func key(_ event: KeyEvent) -> Bool {
    if storyKey(event) { return true }
    // Anything else typed in a field goes to the text system.
    guard ui.activeEditor == nil, event.modifiers.isEmpty else { return false }
    switch event.charactersIgnoringModifiers.lowercased() {
    case "h":
      // Held over the panel, it explains the control under the pointer.
      help.reduceMotion = systemReducesMotion()
      help.setHeld(true)
    case "s":
      // Held, it shows the saved values in place of the tuned ones. A press ends that: the key still held doesn't start it again.
      if !event.isRepeat { showSaved(true) }
    default: return false
    }
    return true
  }

  func keyUp(_ event: KeyEvent) -> Bool {
    switch event.charactersIgnoringModifiers.lowercased() {
    case "h": help.setHeld(false)
    case "s": showSaved(false)
    // A number may have held a toggle.
    case let key where Int(key) != nil: story.releaseKeys()
    default: return false
    }
    return true
  }

  /// What a key holds is let go: its release would go to the page that opens.
  func leave() {
    help.setHeld(false)
    showSaved(false)
    story.releaseKeys()
  }

  /// A key press for the story showing. Returns whether it used it.
  private func storyKey(_ event: KeyEvent) -> Bool {
    if event.modifiers == .command, event.charactersIgnoringModifiers.lowercased() == "k" {
      if !event.isRepeat { focusFind() }
      return true
    }
    if entry.isEditing { return entryKey(event) }
    if find.isFocused { return findKey(event) }
    if event.modifiers.contains(.command), ui.activeEditor == nil, event.charactersIgnoringModifiers.lowercased() == "z",
       event.modifiers.subtracting([.command, .shift]).isEmpty {
      revisit(event.modifiers.contains(.shift) ? history.redo : history.undo)
      return true
    }
    if showsChanges, event.keyCode == InputMap.escapeKeyCode {
      showsChanges = false
      return true
    }
    return story.key(event)
  }

  // MARK: Finding a story or a value

  private func focusFind() {
    if entry.isEditing { finishEntry() }
    story.endTextEditing()
    find.focus()
  }

  /// What's typed filters the list from its top, and Return opens the first match.
  private func findChanged() {
    panel.scroll(Self.listID, to: 0)
    find.highlight = find.words.isEmpty ? nil : sections.first?.rows.first?.id
  }

  /// Keys while searching; the rest go to the text system.
  private func findKey(_ event: KeyEvent) -> Bool {
    guard event.modifiers.isEmpty else { return false }
    let found = sections.flatMap(\.rows).map(\.id)
    switch event.keyCode {
    case InputMap.upKeyCode, InputMap.downKeyCode:
      let now = found.firstIndex(of: find.highlight ?? "cb.story.\(storyID)")
      let next = now.map { $0 + (event.keyCode == InputMap.downKeyCode ? 1 : -1) } ?? 0
      if found.indices.contains(next) {
        find.highlight = found[next]
        revealing = found[next]
      }
    case InputMap.returnKeyCode, InputMap.enterKeyCode:
      guard !event.isRepeat, let id = find.highlight ?? (find.words.isEmpty ? "cb.story.\(storyID)" : nil) else { return true }
      open(row: id)
    case InputMap.escapeKeyCode: endFind(at: storyID)
    case InputMap.tabKeyCode: find.blur()
    default: return false
    }
    return true
  }

  /// Leaves the search and shows `id`, the whole list back round it.
  private func endFind(at id: String) {
    showsChanges = false
    find.end()
    show(id)
    revealing = "cb.story.\(id)"
  }

  /// Opens a row of the list: a story, or a value in its home.
  private func open(row id: String) {
    guard let row = sections.flatMap(\.rows).first(where: { $0.id == id }) else { return }
    endFind(at: row.story)
    guard let value = row.value else { return }
    story.open(value: value.name, usedBy: user(of: value.name), host)
    if let folder = value.folder { openFolders.insert(folder) }
    seeking = (value.row, false, false)
  }

  /// A component that draws in a colour, an ink strength or a text style.
  private func user(of name: String) -> String? {
    (Self.playerOrder + infos.map(\.id)).first { id in
      guard let story = stories[id], !(story is any SystemView) else { return false }
      return (story.paints.map(\.name) + story.swaps.inks.map(\.picked) + story.styles.map(\.name)).contains(name)
    }
  }

  // MARK: The stage

  private func setStage(_ key: String, to i: Int) {
    switch key {
    case "width": settings.width = StageSettings.widths.indices.contains(i) ? StageSettings.widths[i] : nil
    case "reduceMotion": settings.reduceMotion = i == 1
    case "reduceTransparency": settings.reduceTransparency = i == 1
    default: break
    }
  }

  // MARK: Typed values

  /// Keys while a value is being typed; the rest go to the text system.
  private func entryKey(_ event: KeyEvent) -> Bool {
    switch event.keyCode {
    case InputMap.returnKeyCode, InputMap.enterKeyCode: finishEntry()
    case InputMap.escapeKeyCode: entry.cancel()
    case InputMap.tabKeyCode:
      // On to the next slider, as fields in a form.
      let sliders = hits.filter { $0.valueRect != nil }
      let next = sliders.firstIndex { $0.id == entry.id }.map { $0 + (event.modifiers.contains(.shift) ? -1 : 1) }
      finishEntry()
      if let next, sliders.indices.contains(next) { entry.begin(sliders[next]) }
    default:
      // Until the field's first frame there's nothing to type into, and the key means nothing else.
      return !entry.isReady
    }
    return true
  }

  /// Takes the typed value, as one step to undo.
  private func finishEntry() {
    guard let (id, value) = entry.finish() else { return }
    history.begin(at: place)
    story.handle(.typed(id, value), host)
    history.end()
  }

  // MARK: Undo and comparing

  private var place: TuningHistory.Place {
    TuningHistory.Place(story: storyID, selection: story.selection, state: host.picks[storyID])
  }

  /// Undoes or redoes, showing the story the change was made in.
  private func revisit(_ move: () -> TuningHistory.Place?) {
    showSaved(false)
    guard let place = move() else { return }
    show(place.story)
    if let selection = place.selection { story.restore(selection: selection, host) }
    if let state = place.state, state.phase != nil { story.pick(state, host) }
    host.status = nil
  }

  /// S held: the whole app draws with the saved values, until it's let go or something is pressed.
  func showSaved(_ held: Bool) {
    if held, tuned == nil {
      tuned = .current
      Tuning.saved.apply()
    } else if !held, let tuned {
      self.tuned = nil
      tuned.apply()
    }
  }

  private func show(_ id: String) {
    guard id != storyID, stories[id] != nil else { return }
    story.leave()
    for source in story.stateSources { source.held = [:] }
    zoom.reset()
    storyID = id
    revealing = "cb.story.\(id)"
    seeking = nil
    panel.scroll("cb.panel", to: 0)
    host.status = nil
    story.shown()
  }

  private func press(_ id: String) {
    if id.hasPrefix("cb.story.") || id.hasPrefix("cb.value.") { return open(row: id) }
    if id.contains(".folder.") {
      openFolders.formSymmetricDifference([id])
      return
    }
    if id.hasPrefix("changes.") { return pressChanges(id) }
    switch id {
    case "cb.undo": revisit(history.undo)
    case "cb.redo": revisit(history.redo)
    default: story.handle(.press(id), host)
    }
  }
}
