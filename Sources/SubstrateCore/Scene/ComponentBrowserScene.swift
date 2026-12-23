import CoreGraphics
import Foundation
import SubstrateMotion
import ZeroKitCore

/// The component browser (the third rail item, `.clients`), after the SolidJS playground's
/// shell: a sidebar of stories by tier, the story's stage, and its DialKit panel. Design values
/// tuned here go to `TokenLibrary.shared` at once and Save writes `component-tokens.json`;
/// the Motion story keeps its own panel and `motion-presets.json`, the Liquid Glass story its own
/// and `glass-presets.json`.
@MainActor
final class ComponentBrowser {
  /// The two stories that lay themselves out and draw their own panels.
  private static let motionInfo = StoryInfo(id: "motion", name: "Motion", tier: .primitive,
                                            description: "Every transition the app reads by name, tuned and played on a stage.")
  private static let glassInfo = StoryInfo(id: "glass", name: "Liquid Glass", tier: .primitive,
                                           description: "Glass elements over an editable backdrop, each preset's material tuned by stage.")

  /// Every other story, by id.
  private let stories: [String: any ComponentStory]
  /// The sidebar: every story, by tier then name.
  private let infos: [StoryInfo]
  private var storyID = "docRow"

  /// The right panel's help mode, shared by every story.
  let help: DialHelp
  /// The slider value being typed, in any story's panel.
  private let entry = DialEntry()
  private let history = TuningHistory()
  private let settings = StageSettings()
  /// The sidebar's search field.
  private let find = StoryFind()
  /// The app's scenes no story shows.
  private let missing: [String]
  /// Whether the stage reduces motion: as set in its Stage folder, else as the system does.
  private let reduceMotion: () -> Bool
  /// The stories whose Save would change its file, and the libraries' revisions they were found at.
  private var unsaved: Set<String> = []
  private var unsavedRevisions: [Int] = []
  /// While S is held the app shows the saved values; these are the ones to go back to.
  private var tuned: Tuning?
  /// A press on a slider's number: a click types a value, a drag moves the slider.
  private var pressedNumber: (hit: DialHit, point: CGPoint)?
  let motion: MotionPlayground
  let glass: GlassStory
  /// The stage's zoom, shared by every story and reset when the story changes.
  let zoom = StageZoom()

  /// Hands text to the clipboard (set by the platform layer).
  var copy: ((String) -> Void)? {
    didSet {
      motion.copy = copy
      glass.copy = copy
    }
  }

  private var openFolders: Set<String> = ["content", "tokens", "motion"]
  /// The colours and text styles showing their parts, by name.
  private var openRows: Set<String> = []
  private var status: String?
  /// The stage's playback speed.
  private var speed = 1.0

  // Pointer.
  private var pointer: CGPoint?
  private var pressed: String?
  /// A press on the story's stage, held.
  private var holdsStage = false
  private var hits: [DialHit] = []
  private var panelScroll: CGFloat = 0
  private var panelContent: CGFloat = 0
  private var sidebarScroll: CGFloat = 0
  private var sidebarContent: CGFloat = 0
  /// The story whose sidebar row the next frame scrolls to.
  private var revealing: String?
  private var lastArea: CGRect = .zero

  init(_ env: StoryEnvironment) {
    help = DialHelp()
    motion = MotionPlayground(help: help, entry: entry)
    glass = GlassStory(help: help, entry: entry, settings: settings)
    var env = env
    let system = env.reduceMotion
    env.reduceMotion = { [settings] in settings.reduceMotion ?? system() }
    reduceMotion = env.reduceMotion
    let all: [any ComponentStory] = [
      IconsStory(), StatusIconStory(), PaidRingStory(), ClientAvatarStory(env), CheckboxStory(env),
      DocRowStory(env), SelectionBarStory(env), SearchFieldStory(env), PeriodSelectStory(env),
      LayoutToggleStory(env), PeriodBarStory(env), SectionHeaderStory(env), TableHeaderStory(env), TimelineStory(env),
      HeatmapStory(env), DocTableStory(env), MorphingTableStory(env),
      FilterMenuStory(env), FilterChipStory(env), RowMenuStory(env), CommandsStory(env),
    ]
    stories = Dictionary(uniqueKeysWithValues: all.map { ($0.info.id, $0) })
    infos = ([Self.motionInfo, Self.glassInfo] + all.map(\.info)).sorted {
      (StoryTier.allCases.firstIndex(of: $0.tier)!, $0.name) < (StoryTier.allCases.firstIndex(of: $1.tier)!, $1.name)
    }
    missing = StoryFind.scenes().filter { [infos] scene in !infos.contains { $0.name == scene || $0.covers.contains(scene) } }
  }

  /// The story showing, unless it's Motion or Liquid Glass.
  private var story: (any ComponentStory)? { stories[storyID] }
  private var showsMotion: Bool { storyID == Self.motionInfo.id }
  private var showsGlass: Bool { storyID == Self.glassInfo.id }

  // MARK: Layout

  static let sidebarWidth: CGFloat = 200
  private static let inset: CGFloat = 16
  /// The sidebar's Undo and Redo, below its list.
  private static let footerHeight: CGFloat = 82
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

  private func panel(in story: CGRect) -> CGRect {
    let maxH = story.height - Self.inset * 2
    return CGRect(x: story.maxX - Self.inset - DialStyle.panelWidth, y: story.minY + Self.inset,
                  width: DialStyle.panelWidth, height: max(120, min(maxH, panelContent + 20 + help.footerHeight)))
  }

  private func stage(in story: CGRect) -> CGRect {
    let p = panel(in: story)
    return CGRect(x: story.minX + 24, y: story.minY + Self.inset, width: max(120, p.minX - story.minX - 48),
                  height: story.height - Self.inset * 2)
  }

  // MARK: Drawing

  func draw(in ctx: RenderContext, area: CGRect) {
    lastArea = area
    findUnsaved()
    entry.beginFrame()
    defer { entry.endFrame() }
    let hovered = pointer.flatMap { p in hits.last(where: { $0.rect.contains(p) })?.id }
    var collected: [DialHit] = []
    drawSidebar(ctx, sidebar(in: area), hovered: hovered, into: &collected)
    let storyRect = storyArea(in: area)
    if showsMotion {
      motion.draw(in: ctx, area: storyRect, zoom: zoom)
    } else if showsGlass {
      glass.draw(in: ctx, area: storyRect, zoom: zoom)
    } else if let story {
      let stage = stage(in: storyRect)
      drawHeading(ctx, stage, story.info)
      let canvas = stage.insetBy(dx: 0, dy: 40).offsetBy(dx: 0, dy: 20)
      zoom.draw(ctx, in: canvas) {
        let narrow = settings.stage(in: canvas)
        if narrow.width < canvas.width { drawEdges(ctx, narrow) }
        settings.draw(ctx) { story.draw(in: ctx, stage: narrow, pointer: stagePoint(pointer)) }
      }
      drawNote(ctx, canvas, story.note)
      drawPanel(ctx, panel(in: storyRect), story, hovered: hovered, into: &collected)
    }
    zoom.drawControl(ctx, hovered: pointer)
    hits = collected
  }

  /// A canvas point in the story's own space, if it's on the stage.
  private func stagePoint(_ point: CGPoint?) -> CGPoint? {
    point.flatMap { zoom.isOnStage($0) ? zoom.content($0) : nil }
  }

  private func drawHeading(_ ctx: RenderContext, _ stage: CGRect, _ info: StoryInfo) {
    let scale = CGFloat(ctx.scale)
    _ = ctx.drawText(info.name, xPt: Float(stage.minX), yPt: DialStyle.top(centringCapsOn: stage.minY + 14, size: 15, scale: scale),
                     role: .systemSemibold, sizePt: 15, color: DialStyle.textPrimary)
    _ = ctx.drawText(info.description, xPt: Float(stage.minX),
                     yPt: DialStyle.top(centringCapsOn: stage.minY + 36, size: 13, scale: scale),
                     role: .systemMedium, sizePt: 13, color: DialStyle.textLabel, maxWidthPt: stage.width)
  }

  /// Lines down the sides of a stage narrower than the canvas.
  private func drawEdges(_ ctx: RenderContext, _ stage: CGRect) {
    for x in [stage.minX - 1, stage.maxX] {
      ctx.addRect(CGRect(x: x, y: stage.minY, width: 1, height: stage.height), fill: DialStyle.border)
    }
  }

  private func drawNote(_ ctx: RenderContext, _ canvas: CGRect, _ note: String?) {
    guard let note else { return }
    let width = ctx.atlas.measureWidth(text: note, role: .systemMedium, sizePt: 12)
    _ = ctx.drawText(note, xPt: Float((canvas.midX - width / 2).rounded()),
                     yPt: DialStyle.top(centringCapsOn: canvas.maxY - 26, size: 12, scale: CGFloat(ctx.scale)),
                     role: .systemMedium, sizePt: 12, color: DialStyle.textSecondary)
  }

  /// Finds the stories with something to save, when a value or a file has changed. While S is held
  /// they stay as they were: the app is only showing the saved values.
  private func findUnsaved() {
    let revisions = [TokenLibrary.shared.revision, MotionLibrary.shared.revision, GlassPresetLibrary.shared.revision]
    guard tuned == nil, revisions != unsavedRevisions else { return }
    unsavedRevisions = revisions
    unsaved = Set(infos.map(\.id).filter(hasUnsaved))
  }

  private func drawSidebar(_ ctx: RenderContext, _ rect: CGRect, hovered: String?, into hits: inout [DialHit]) {
    DialBuilder.card(ctx, rect)
    drawHeader(ctx, rect, hovered: hovered, into: &hits)
    let clip = CGRect(x: rect.minX + 1, y: rect.minY + Self.headerHeight, width: rect.width - 2,
                      height: rect.height - Self.headerHeight - 1 - Self.footerHeight)
    revealRow(in: clip.height)
    let b = DialBuilder(ctx: ctx, x: rect.minX + DialStyle.insetX, width: rect.width - DialStyle.insetX * 2,
                        top: clip.minY - sidebarScroll, clip: clip, hovered: hovered, active: pressed)
    let start = b.y
    ctx.withClip(clip) {
      let marked = find.isFocused ? find.highlight ?? storyID : storyID
      for (tier, stories) in sections {
        b.caption(tier.rawValue)
        for s in stories {
          b.listRow("cb.story.\(s.id)", s.name, detail: "", selected: s.id == marked, modified: unsaved.contains(s.id))
        }
      }
      if sections.isEmpty { b.note("No components match.") }
      if find.words.isEmpty, !missing.isEmpty {
        b.caption("Not in the playground yet")
        for name in missing { b.dimmedRow(name) }
      }
      b.space(4)
    }
    sidebarContent = b.y - start
    hits.append(contentsOf: b.hits)
    drawFooter(ctx, rect, hovered: hovered, into: &hits)
  }

  /// The title and the search field, which stay put while the list scrolls under them.
  private func drawHeader(_ ctx: RenderContext, _ rect: CGRect, hovered: String?, into hits: inout [DialHit]) {
    let area = CGRect(x: rect.minX + 1, y: rect.minY + 1, width: rect.width - 2, height: Self.headerHeight - 1)
    let b = DialBuilder(ctx: ctx, x: rect.minX + DialStyle.insetX, width: rect.width - DialStyle.insetX * 2,
                        top: rect.minY + 4, clip: area, hovered: hovered, active: pressed)
    b.title("Components", note: "\(infos.count)")
    hits.append(contentsOf: find.draw(ctx, in: CGRect(x: b.x, y: b.y, width: b.width, height: 32), hovered: hovered))
    if sidebarScroll > 0 {
      ctx.addRect(CGRect(x: b.x, y: rect.minY + Self.headerHeight - 1, width: b.width, height: 1), fill: DialStyle.border)
    }
  }

  /// The list: the stories found, by tier.
  private var sections: [(tier: StoryTier, stories: [StoryInfo])] {
    StoryTier.allCases.compactMap { tier in
      let stories = infos.filter { $0.tier == tier && find.matches($0) }
      return stories.isEmpty ? nil : (tier, stories)
    }
  }

  /// Scrolls the list just far enough to show the row asked for, in `height` of it.
  private func revealRow(in height: CGFloat) {
    guard let id = revealing else { return }
    revealing = nil
    var top: CGFloat = 0
    for (_, stories) in sections {
      top += DialBuilder.captionStep
      if let i = stories.firstIndex(where: { $0.id == id }) {
        top += CGFloat(i) * DialBuilder.listStep
        // Its tier's heading comes along with the first row.
        sidebarScroll = max(0, min(max(sidebarScroll, top + DialBuilder.listStep + 4 - height), i == 0 ? top - DialBuilder.captionStep : top))
        return
      }
      top += CGFloat(stories.count) * DialBuilder.listStep
    }
  }

  /// Undo and Redo under the list, and what S does while there's something to compare.
  private func drawFooter(_ ctx: RenderContext, _ rect: CGRect, hovered: String?, into hits: inout [DialHit]) {
    let area = CGRect(x: rect.minX + 1, y: rect.maxY - 1 - Self.footerHeight, width: rect.width - 2, height: Self.footerHeight)
    ctx.addRect(CGRect(x: rect.minX + DialStyle.insetX, y: area.minY, width: rect.width - DialStyle.insetX * 2, height: 1),
                fill: DialStyle.border)
    let b = DialBuilder(ctx: ctx, x: rect.minX + DialStyle.insetX, width: rect.width - DialStyle.insetX * 2,
                        top: area.minY + 11, clip: area, hovered: hovered, active: pressed, help: PanelHelp.browser)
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

  /// Whether a story's own Save would change its file.
  private func hasUnsaved(_ id: String) -> Bool {
    if id == Self.motionInfo.id { return Tuning.current.motion != Tuning.saved.motion }
    if id == Self.glassInfo.id { return GlassPreset.allCases.contains(where: GlassPresetLibrary.shared.isUnsaved) }
    return stories[id]?.allTokens.contains(where: TokenLibrary.shared.isUnsaved) ?? false
  }

  private func drawPanel(_ ctx: RenderContext, _ rect: CGRect, _ story: any ComponentStory, hovered: String?,
                         into hits: inout [DialHit]) {
    DialBuilder.card(ctx, rect)
    let clip = help.content(of: rect)
    let controls = story.controls, tokens = story.tokens, motions = story.motions
    let paints = story.paints, styles = story.styles, all = story.allTokens
    let b = DialBuilder(ctx: ctx, x: rect.minX + DialStyle.insetX, width: rect.width - DialStyle.insetX * 2,
                        top: rect.minY + 4 - panelScroll, clip: clip, hovered: hovered, active: pressed,
                        entry: entry, help: { id in Self.help(id, controls, all, paints, styles) })
    let start = b.y
    ctx.withClip(clip) {
      b.title(story.info.name, note: story.info.tier.rawValue)
      if !all.isEmpty {
        b.buttons([(id: "cb.save", label: "Save", style: .primary), (id: "cb.copy", label: "Copy", style: .plain),
                   (id: "cb.reset", label: "Reset", style: .plain)])
        if let status { b.note(status) }
      }
      if !controls.isEmpty, b.folder("cb.folder.content", "Content", open: openFolders.contains("content")) {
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
      }
      if b.folder("cb.folder.stage", "Stage", open: openFolders.contains("stage")) {
        b.segmented("cb.stage.width", "Width", options: StageSettings.widths.map { "\(Int($0))" } + ["Full"],
                    selected: settings.width.flatMap(StageSettings.widths.firstIndex) ?? StageSettings.widths.count)
        b.segmented("cb.stage.reduceMotion", "Reduce motion", options: ["Off", "On"], selected: reduceMotion() ? 1 : 0)
        b.segmented("cb.stage.reduceTransparency", "Reduce transparency", options: ["Off", "On"],
                    selected: settings.reduceTransparency ?? ctx.reduceTransparency ? 1 : 0)
      }
      if !tokens.isEmpty, b.folder("cb.folder.tokens", "Tokens", open: openFolders.contains("tokens")) {
        for token in tokens { tokenRow(b, token) }
      }
      if !paints.isEmpty, b.folder("cb.folder.colour", "Colour", open: openFolders.contains("colour")) {
        for paint in paints {
          switch paint {
          case .strength(let token): tokenRow(b, token)
          case .color(let color):
            let detail = String(format: "%.2f  %.3f  %.0f°", color.l.value, color.c.value, color.h.value)
            if b.disclosure("cb.open.\(color.name)", Self.marked(color.label, color.parts), detail: detail, swatch: color.value,
                            open: openRows.contains(color.name)) {
              for part in color.parts { tokenRow(b, part) }
              b.space(DialStyle.gap)
            }
          }
        }
      }
      if !styles.isEmpty, b.folder("cb.folder.text", "Text", open: openFolders.contains("text")) {
        for style in styles {
          let detail = String(format: "%.0f  %g pt", style.weight.value, style.size.value)
          if b.disclosure("cb.open.\(style.name)", Self.marked(style.label, style.parts), detail: detail,
                          open: openRows.contains(style.name)) {
            for part in style.parts { tokenRow(b, part) }
            b.space(DialStyle.gap)
          }
        }
      }
      if !motions.isEmpty, b.folder("cb.folder.motion", "Motion", open: openFolders.contains("motion")) {
        b.slider("cb.speed", "Playback speed", value: speed, range: 0.1...1, step: 0.05) { String(format: "%.2f×", $0) }
        for preset in motions {
          b.listRow("cb.motion.\(preset.name)", preset.label, detail: MotionPlayground.summary(preset.spec), selected: false,
                    modified: MotionLibrary.shared.isUnsaved(preset))
        }
      }
      b.space(4)
    }
    panelContent = b.y - start
    help.draw(ctx, panel: rect, controls: b.controls, pointer: pointer, pressed: pressed != nil)
    hits.append(contentsOf: b.hits)
  }

  /// A label with a dot after it while any of its values is unsaved.
  private static func marked(_ label: String, _ tokens: [Token]) -> String {
    tokens.contains(where: TokenLibrary.shared.isUnsaved) ? "\(label) •" : label
  }

  private func tokenRow(_ b: DialBuilder, _ token: Token) {
    let id = "cb.token.\(token.name)", label = Self.marked(token.label, [token])
    if token.choices.isEmpty {
      b.slider(id, label, value: token.value, range: token.range, step: token.step, format: token.formatted)
    } else {
      b.segmented(id, label, options: token.choices.map(token.formatted), selected: token.choices.firstIndex(of: token.value) ?? -1)
    }
  }

  private static func help(_ id: String, _ controls: [StoryControl], _ tokens: [Token], _ paints: [Paint],
                           _ styles: [TextToken]) -> String? {
    if id.hasPrefix("cb.open.") {
      let name = id.dropFirst("cb.open.".count)
      for case .color(let c) in paints where c.name == name { return c.help }
      return styles.first { $0.name == name }?.help
    }
    if id.hasPrefix("cb.motion.") { return "Opens this transition in the Motion story." }
    if id.hasPrefix("cb.token.") { return tokens.first { "cb.token.\($0.name)" == id }?.help }
    return controls.first { "cb.\($0.key)" == id }?.help ?? PanelHelp.browser(id)
  }

  // MARK: Frames

  func advance(dtMs: Double) -> Bool {
    let playing = showsMotion ? motion.advance(dtMs: dtMs) : story?.advance(dtMs: dtMs * speed) ?? false
    return help.advance(dtMs: dtMs) || playing
  }

  func tokensChanged() {
    for story in stories.values { story.tokensChanged() }
  }

  // MARK: Input

  func pointerMoved(to point: CGPoint?) -> Bool {
    let before = pointer
    pointer = point
    entry.pointer = point
    if !(point.map { sidebar(in: lastArea).contains($0) } ?? false) {
      if showsMotion { _ = motion.pointerMoved(to: point) }
      if showsGlass { _ = glass.pointerMoved(to: point) }
    }
    story?.pointerMoved(to: stagePoint(point))
    // Immediate mode: any move may change a hover (a control's, a row's), so draw.
    return before != point
  }

  /// Returns whether the press landed on the browser. Every press inside it is claimed, so
  /// nothing on the stage reaches the app's own actions.
  func pointerDown(at point: CGPoint, in area: CGRect) -> Bool {
    pointer = point
    entry.pointer = point
    showSaved(false)
    if entry.isEditing {
      if entry.rect.contains(point) { return true }
      finishEntry()
    }
    if find.isFocused {
      // The text system places the caret.
      if find.field.contains(point), !find.clear.contains(point) { return true }
      if !sidebar(in: area).contains(point) { find.blur() }
    }
    history.begin(at: place)
    if zoom.press(at: point) { return true }
    if let hit = panelHits.last(where: { $0.rect.contains(point) }), hit.valueRect?.contains(point) == true {
      pressedNumber = (hit, point)
      return true
    }
    return press(at: point, in: area)
  }

  /// Everything pressable in the panels showing.
  private var panelHits: [DialHit] { hits + (showsMotion ? motion.lastHits : showsGlass ? glass.hits : []) }

  private func press(at point: CGPoint, in area: CGRect) -> Bool {
    if showsGlass, !sidebar(in: area).contains(point) {
      return glass.pointerDown(at: point, in: storyArea(in: area)) || area.contains(point)
    }
    glass.endEditingText()
    if let hit = hits.last(where: { $0.rect.contains(point) }) {
      pressed = hit.id
      if case .slider = hit.kind { drag(hit, to: point) }
      if hit.id == StoryFind.id { focusFind() }
      return true
    }
    if showsMotion { return motion.pointerDown(at: point, in: storyArea(in: area)) || area.contains(point) }
    if let p = stagePoint(point), let story {
      holdsStage = true
      story.press(at: p)
    }
    return area.contains(point)
  }

  func pointerDragged(to point: CGPoint) {
    pointer = point
    entry.pointer = point
    if let number = pressedNumber {
      guard abs(point.x - number.point.x) > 3 else { return }
      pressedNumber = nil
      _ = press(at: number.point, in: lastArea)
    }
    if let id = pressed, let hit = hits.last(where: { $0.id == id }) {
      drag(hit, to: point)
    } else if holdsStage {
      story?.dragged(to: zoom.content(point))
    } else if showsMotion {
      motion.pointerDragged(to: point)
    } else if showsGlass {
      glass.pointerDragged(to: point)
    }
  }

  func pointerUp(at point: CGPoint) {
    if let number = pressedNumber {
      pressedNumber = nil
      glass.endEditingText()
      entry.begin(number.hit)
      return
    }
    release(at: point)
    history.end()
  }

  private func release(at point: CGPoint) {
    guard let id = pressed, let hit = hits.last(where: { $0.id == id }) else {
      pressed = nil
      if holdsStage {
        holdsStage = false
        story?.released()
      }
      if showsMotion { motion.pointerUp(at: point) }
      if showsGlass { glass.pointerUp(at: point) }
      return
    }
    pressed = nil
    guard hit.rect.contains(point) else { return }
    switch hit.kind {
    case .segment(let i):
      let row = String(id.dropLast(String(i).count + 1))
      if row.hasPrefix("cb.stage.") {
        setStage(String(row.dropFirst("cb.stage.".count)), to: i)
      } else if let token = token(row) {
        TokenLibrary.shared.set(token.choices[i], for: token)
        status = nil
      } else {
        story?.set(String(row.dropFirst("cb.".count)), to: Double(i))
      }
    case .button: press(id)
    default: break
    }
  }

  func scroll(by dy: CGFloat, in area: CGRect) -> Bool {
    guard let p = pointer else { return false }
    let side = sidebar(in: area)
    if side.contains(p) {
      let next = max(0, min(max(0, sidebarContent + 8 + Self.headerHeight + Self.footerHeight - side.height), sidebarScroll + dy))
      defer { sidebarScroll = next }
      return next != sidebarScroll
    }
    if zoom.isZoomed, zoom.stage.contains(p) { return zoom.pan(dx: 0, dy: dy) }
    let storyRect = storyArea(in: area)
    if showsMotion { return motion.scroll(by: dy, in: storyRect) }
    if showsGlass { return glass.scroll(by: dy, in: storyRect) }
    let rect = panel(in: storyRect)
    guard rect.contains(p) else { return zoom.stage.contains(p) && story?.scroll(by: dy) == true }
    let next = max(0, min(max(0, panelContent + 8 + help.footerHeight - rect.height), panelScroll + dy))
    defer { panelScroll = next }
    return next != panelScroll
  }

  /// A sideways swipe over the story's heat map or timeline. Returns whether to draw.
  func swipe(dx: CGFloat, onTimeline: Bool, began: Bool, ended: Bool, cancelled: Bool) -> Bool {
    story?.swipe(dx: dx, onTimeline: onTimeline, began: began, ended: ended, cancelled: cancelled) ?? false
  }

  /// The pointer the story wants at `point`.
  func cursor(at point: CGPoint?) -> Page.HeatmapCursor? {
    story?.cursor(at: holdsStage ? point.map(zoom.content) : stagePoint(point))
  }

  /// A key press for the story showing. Returns whether it used it.
  func key(_ event: KeyEvent) -> Bool {
    if event.modifiers == .command, event.charactersIgnoringModifiers.lowercased() == "k" {
      if !event.isRepeat { focusFind() }
      return true
    }
    if entry.isEditing { return entryKey(event) }
    if find.isFocused { return findKey(event) }
    if event.modifiers.contains(.command), textInput == nil, event.charactersIgnoringModifiers.lowercased() == "z",
       event.modifiers.subtracting([.command, .shift]).isEmpty {
      step(event.modifiers.contains(.shift) ? history.redo : history.undo)
      return true
    }
    if showsGlass {
      guard glass.isEditingText, event.keyCode == InputMap.escapeKeyCode else { return false }
      glass.endEditingText()
      return true
    }
    return story?.key(event) ?? false
  }

  // MARK: Finding a story

  private func focusFind() {
    if entry.isEditing { finishEntry() }
    glass.endEditingText()
    // One caret at a time.
    if story?.textInput != nil { story?.leave() }
    find.focus()
  }

  /// Keys while searching; the rest go to the text system.
  private func findKey(_ event: KeyEvent) -> Bool {
    guard event.modifiers.isEmpty else { return false }
    let found = sections.flatMap(\.stories).map(\.id)
    switch event.keyCode {
    case InputMap.upKeyCode, InputMap.downKeyCode:
      let now = found.firstIndex(of: find.highlight ?? storyID)
      let next = now.map { $0 + (event.keyCode == InputMap.downKeyCode ? 1 : -1) } ?? 0
      if found.indices.contains(next) {
        find.highlight = found[next]
        revealing = found[next]
      }
    case InputMap.returnKeyCode, InputMap.enterKeyCode:
      guard !event.isRepeat, let id = find.highlight ?? (find.words.isEmpty ? storyID : nil) else { return true }
      endFind(at: id)
    case InputMap.escapeKeyCode: endFind(at: storyID)
    case InputMap.tabKeyCode: find.blur()
    default: return false
    }
    return true
  }

  /// Leaves the search and shows `id`, the whole list back round it.
  private func endFind(at id: String) {
    find.end()
    show(id)
    revealing = id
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
      let sliders = panelHits.filter { $0.valueRect != nil }
      let next = sliders.firstIndex { $0.id == entry.id }.map { $0 + (event.modifiers.contains(.shift) ? -1 : 1) }
      finishEntry()
      if let next, sliders.indices.contains(next) { entry.begin(sliders[next]) }
    default:
      // Until the field's first frame there's nothing to type into, and the key means nothing else.
      return entry.input == nil
    }
    return true
  }

  /// Takes the typed value, as one step to undo.
  private func finishEntry() {
    guard let (id, value) = entry.finish() else { return }
    history.begin(at: place)
    if showsMotion {
      motion.setSlider(id, to: value)
      motion.replay()
    } else if showsGlass {
      glass.setSlider(id, to: value)
    } else {
      setSlider(id, to: token(id)?.usable(value) ?? value)
    }
    history.end()
  }

  // MARK: Undo and comparing

  private var place: TuningHistory.Place {
    TuningHistory.Place(story: storyID, motion: motion.selected, glass: glass.editing)
  }

  /// Undoes or redoes, showing the story the change was made in.
  private func step(_ move: () -> TuningHistory.Place?) {
    showSaved(false)
    guard let place = move() else { return }
    show(place.story)
    glass.editing = place.glass
    if showsMotion { motion.select(place.motion) }
    status = nil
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

  // MARK: Text

  /// The text field being typed in, placed on the canvas.
  var textInput: StoryTextInput? {
    if find.isFocused { return find.input }
    if entry.isEditing { return entry.input }
    if showsGlass {
      guard glass.isEditingText, let layout = glass.textLayout else { return nil }
      return StoryTextInput(id: "gl.copyText", rect: glass.textFieldRect, layout: layout, state: glass.text, multiline: true)
    }
    return story?.textInput
  }

  func editText(_ mutate: (inout TextEditorState) -> Void) {
    if find.isFocused {
      guard find.edit(mutate) else { return }
      sidebarScroll = 0
      find.highlight = find.words.isEmpty ? nil : sections.first?.stories.first?.id
      return
    }
    if entry.isEditing { return entry.edit(mutate) }
    if showsGlass { glass.editText(mutate) } else { story?.editText(mutate) }
  }

  private func drag(_ hit: DialHit, to point: CGPoint) {
    if let v = hit.sliderValue(at: point.x) { setSlider(hit.id, to: v) }
  }

  /// The story's token a panel row tunes.
  private func token(_ id: String) -> Token? {
    guard id.hasPrefix("cb.token.") else { return nil }
    return story?.allTokens.first { "cb.token.\($0.name)" == id }
  }

  private func setSlider(_ id: String, to v: Double) {
    if id == "cb.speed" {
      speed = v
    } else if let token = token(id) {
      TokenLibrary.shared.set(v, for: token)
      status = nil
    } else {
      story?.set(String(id.dropFirst("cb.".count)), to: v)
    }
  }

  private func show(_ id: String) {
    guard id != storyID, infos.contains(where: { $0.id == id }) else { return }
    story?.leave()
    zoom.reset()
    storyID = id
    revealing = id
    panelScroll = 0
    status = nil
    if showsMotion { motion.replay() }
  }

  private func press(_ id: String) {
    if id.hasPrefix("cb.story.") { return endFind(at: String(id.dropFirst("cb.story.".count))) }
    if id.hasPrefix("cb.motion.") {
      show(Self.motionInfo.id)
      return motion.select(String(id.dropFirst("cb.motion.".count)))
    }
    if id.hasPrefix("cb.folder.") {
      openFolders.formSymmetricDifference([String(id.dropFirst("cb.folder.".count))])
      return
    }
    if id.hasPrefix("cb.open.") {
      openRows.formSymmetricDifference([String(id.dropFirst("cb.open.".count))])
      return
    }
    let tokens = story?.allTokens ?? []
    switch id {
    case StoryFind.id: break
    case StoryFind.clearID: endFind(at: storyID)
    case "cb.undo": step(history.undo)
    case "cb.redo": step(history.redo)
    case "cb.save":
      do {
        try TokenLibrary.shared.save(AppTokens.all)
        status = "Saved to component-tokens.json"
      } catch {
        status = "Couldn't save: \(error.localizedDescription)"
      }
    case "cb.copy":
      let values = Dictionary(uniqueKeysWithValues: tokens.map { ($0.name, $0.value) })
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      if let data = try? encoder.encode(values), let json = String(data: data, encoding: .utf8) {
        copy?(json)
        status = "Copied the tokens as JSON."
      }
    case "cb.reset":
      for token in tokens { TokenLibrary.shared.reset(token) }
      status = nil
    default:
      story?.set(String(id.dropFirst("cb.".count)), to: 1)
    }
  }
}
