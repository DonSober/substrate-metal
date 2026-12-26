import CoreGraphics
import Foundation
import ZeroKitMotion
import ZeroKitComponents
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// The page: the state, the rail and the panel, and which `PanelPage` fills it, with no platform types. A host (the AppKit
/// controller today, a UIKit one later) feeds it actions and frames and draws what it builds. The invoices' model, motion and
/// drawing are `InvoicesPage`'s.
@MainActor
public final class Page {
  /// The state and the geometry, which the invoices change too.
  private let shared: PageShared
  public var state: PageState { shared.state }
  public var layout: PageLayout { shared.layout }
  public let appearance: Appearance
  /// The hit region under the pointer.
  private var hoveredID: String?
  /// The controls' behaviour: ZeroKitUI's primitives, drawn by the scenes.
  private let controls: PageControls
  /// The renderer the host forwards input to.
  public var ui: ZeroKitRenderer { controls.ui }
  /// Asks the host for a frame after a control changed the page. Set by the platform layer.
  public var requestRender: () -> Void = {}
  /// Settings › Accessibility › Reduce motion.
  public var reduceMotion = false {
    didSet {
      invoices.reduceMotion = reduceMotion
      inspector.reduceMotion = reduceMotion
    }
  }
  private let measurer: TextMeasuring
  public let days: Days
  /// The invoices. Every action goes through them, and the rail's items without a page of their own open them.
  private let invoices: InvoicesPage
  /// Every invoice: the seed's, and what's been done to them since.
  public var docs: [Doc] { invoices.docs }
  /// As the page opened: what the playground's stories show.
  private let seed: [Doc]
  /// The list's groups for the current period and search.
  public var groups: [DocGroup] { invoices.groups }
  private let avatars: Avatars
  /// The design system's parts, one at a time. The inspector tunes what it shows.
  private lazy var playground = makePlayground()
  /// What the rail's items have opened so far.
  private var opened: [NavItem: any PanelPage] = [:]
  /// Undo, for what the inspector tunes.
  private let history = TuningHistory()
  /// The circle in the corner, which changes anything on screen. Off until the host turns it on.
  public private(set) lazy var inspector = makeInspector()
  private var tokenRevision = TokenLibrary.shared.revision

  /// `now` is the moment the page opens: the system clock in the app, the web reference's clock
  /// in snapshots.
  public init(today now: Date, viewport: CGSize, measurer: TextMeasuring, appearance: Appearance = Appearance()) {
    self.appearance = appearance
    let days = Days(now: now)
    self.days = days
    let docs = DocSeed.load(days: days)
    seed = docs
    let shared = PageShared(state: PageState(today: now), layout: PageLayout(viewport: viewport))
    self.shared = shared
    self.measurer = measurer
    let controls = PageControls(), avatars = Avatars()
    self.controls = controls
    self.avatars = avatars
    controls.ui.usesAppMotion()
    invoices = InvoicesPage(docs: docs, shared: shared, controls: controls, avatars: avatars, measurer: measurer, days: days,
                            appearance: appearance)
    invoices.host = InvoicesPage.Host(
      send: { [unowned self] in apply($0) },
      requestRender: { [unowned self] in requestRender() },
      copy: { [unowned self] in copyToClipboard?($0) })
    controls.activate = { [unowned self] id in
      guard let action = InputMap.action(forHit: id) else { return }
      if apply(action) { requestRender() }
    }
  }

  // MARK: Actions

  /// Applies `action` and starts whatever motion it calls for. Returns whether anything changed,
  /// so the host knows to draw.
  @discardableResult
  public func apply(_ action: Action) -> Bool {
    let before = (item: state.activeNav, page: open)
    return invoices.apply(action) { [self] in
      // Another item in the rail: the page that was open hears of it before the invoices move to the action.
      guard state.activeNav != before.item else { return }
      before.page.leave()
      inspector.leavePage()
    }
  }

  /// Offers files to save (Download PDF). Set by the platform layer.
  public var saveFiles: (([InvoicePDF.File]) -> Void)? {
    get { invoices.saveFiles }
    set { invoices.saveFiles = newValue }
  }

  /// The rows `group` shows: sorted by its column sort, cut to its limit and the batches shown past it.
  public func shownDocs(_ group: DocGroup) -> [Doc] { invoices.shownDocs(group) }

  /// Whether `point` is on the open menu: a press anywhere else closes it.
  public func menuContains(_ point: CGPoint) -> Bool { invoices.menuContains(point) }

  /// The pointer moved to `point` (nil: off the page), over the hit region `id`. Returns whether
  /// to draw.
  @discardableResult
  public func pointerMoved(to point: CGPoint?, over region: String?) -> Bool {
    var changed = inspector.pointerMoved(to: point)
    // What's under the inspector isn't pointed at.
    let isCovered = point.map(inspector.covers) == true
    let point = isCovered ? nil : point, region = isCovered ? nil : region
    invoices.pointerIs(at: point)
    changed = open.pointerMoved(to: point) || changed
    guard region != hoveredID else { return changed }
    hoveredID = region
    return true
  }

  public var isSearchControlFocused: Bool { controls.search?.isFocused == true }

  /// Text input's edits to the focused search field.
  public func editSearch(_ mutate: (inout TextEditorState) -> Void) { invoices.editSearch(mutate) }

  // MARK: What fills the panel

  /// The page that's open. It takes all input the rail and its own parts leave.
  public var open: any PanelPage {
    let item = state.activeNav
    if let page = opened[item] { return page }
    let page = make(item)
    opened[item] = page
    return page
  }

  private func make(_ item: NavItem) -> any PanelPage {
    switch item {
    case .clients: playground
    case .designSystem: DesignSystem(ui: controls.ui) { [unowned self] in copyToClipboard?($0) }
    // Those without a page of their own yet share the invoices.
    case .home, .inbox, .invoices, .payments, .bills, .products: invoices
    }
  }

  // MARK: The playground and the inspector

  /// Loads `motion-presets.json`, `component-tokens.json`, `glass-presets.json` and `styles.json`, so the app starts with the saved
  /// transitions and design values. Call once at launch.
  ///
  /// A file that can't be read leaves the app on its built-in values for it, and Save then refuses to write it
  /// (`PresetFile.unread`). Returns a line for each such file, and one for what `styles.json` holds that nothing uses.
  @discardableResult
  public static func loadMotionPresets() -> [String] {
    var problems: [String] = []
    func read(_ url: URL, _ load: () throws -> Void) {
      let name = url.lastPathComponent
      guard let error = PresetFile.read(name, load) else { return }
      problems.append("couldn't read \(name), so it's on built-in values and Save won't write that file: \(error)")
    }
    read(MotionLibrary.sourceURL) { try MotionLibrary.shared.loadDefaultFile() }
    read(AppTokens.file.url) { try TokenLibrary.shared.load(AppTokens.file) }
    AppTokens.Wrapping.apply()
    read(GlassPresetLibrary.sourceURL) { try GlassPresetLibrary.shared.loadDefaultFile() }
    read(StyleFile.url) {
      let unused = try StyleFile.load()
      if !unused.isEmpty { problems.append("\(StyleFile.url.lastPathComponent) holds what nothing uses, which the next Save leaves out: \(unused.joined(separator: ", "))") }
    }
    return problems
  }

  /// The app's own screens, for the inspector to pick from: where each piece is, and the story that's its home.
  private func regions() -> [InspectorRegion] {
    let rail = InspectorRegion(id: "rail", story: "rail", frame: layout.rail)
    return open === invoices ? [rail] + invoices.regions() : [rail]
  }

  private func makeInspector() -> Inspector {
    Inspector(ui: controls.ui, history: history, host: Inspector.Host(
      elements: { [unowned self] in open.elements }, regions: { [unowned self] in regions() }, story: { [unowned self] in playground.catalog.shelf[$0] },
      states: controls.states, names: { [unowned self] in playground.catalog.names }, copy: { [unowned self] in copyToClipboard?($0) },
      isPlayground: { [unowned self] in state.activeNav == .clients }, item: { [unowned self] in playground.item }, preview: { [unowned self] in playground.preview },
      open: { [unowned self] id in
        if state.activeNav != .clients { apply(.navigate(.clients)) }
        playground.open(id)
      }))
  }

  private func makePlayground() -> Playground {
    let playground = Playground(StoryEnvironment(
      docs: seed, days: days, avatars: avatars, measurer: measurer, appearance: appearance,
      reduceMotion: { [unowned self] in self.reduceMotion }, scale: { [unowned self] in shared.backingScale },
      drawRows: { [unowned self] ctx, stage, state, controls in
        self.drawStoryRows(ctx, in: stage, state, controls: controls)
      }, ui: controls.ui))
    playground.onOpen = { [unowned self] in inspector.itemChanged() }
    playground.inspector = { [unowned self] in inspector.room }
    playground.changes = { [unowned self] in inspector.changed }
    return playground
  }

  /// A story's rows: a table of `state.docs` drawn by the list's own scene, centred on the
  /// stage. Returns each row's rect.
  private func drawStoryRows(_ ctx: RenderContext, in stage: CGRect, _ state: DocRowStoryState,
                             controls: PageControls?) -> [CGRect] {
    guard !state.docs.isEmpty, let source = groups.first else { return [] }
    let group = DocGroup(id: source.id, title: source.title, subtitle: source.subtitle, range: source.range,
                         docs: state.docs, limit: nil, slot: source.slot)
    let width = min(stage.width, layout.column.width)
    let probe = GroupFrame(top: 0, width: width, x: 0, rows: state.docs.count, hasMore: false)
    let top = (stage.midY - probe.fullHeight / 2).rounded()
    let frame = GroupFrame(top: top, width: width, x: (stage.midX - width / 2).rounded(), rows: state.docs.count,
                           hasMore: false)
    let content = DocTableMetrics.contentWidths(state.docs, measurer: measurer)
    guard let tracks = TableTracks(content: content, available: frame.available) else { return [] }
    var hover = RowHover()
    if let i = state.hovered, state.docs.indices.contains(i) {
      hover.hover(state.docs[i].id, index: i, reduceMotion: true)
    }
    // The selection fills: one per run of selected rows.
    var fills: [(y: CGFloat, height: CGFloat)] = []
    var runStart: Int?
    for i in 0...state.docs.count {
      let on = i < state.docs.count && state.selected.contains(state.docs[i].id)
      if on, runStart == nil { runStart = i }
      if !on, let start = runStart {
        fills.append((CGFloat(start) * DocTableMetrics.rowHeight, CGFloat(i - start) * DocTableMetrics.rowHeight))
        runStart = nil
      }
    }
    let hoveredID = state.hovered.flatMap { state.docs.indices.contains($0) ? state.docs[$0].id : nil }
    let rowStates = TableRowStates(shown: { state.selecting || $0 == hoveredID ? 1 : 0 },
                                   checked: { state.selected.contains($0) ? 1 : 0 },
                                   selected: state.selected, isSelecting: state.selecting, fills: fills)
    var scene = DocTableScene(
      group: group, docs: state.docs, frame: frame, layout: ColumnLayout(tracks), sort: nil,
      more: DocTableScene.MoreButtons(less: false, more: false), batch: nil,
      days: days,
      avatars: avatars, hover: hover, rowStates: rowStates, header: HeaderMotion(), morphs: state.morphs, labelMorph: nil,
      clip: stage)
    scene.controls = controls
    scene.sorts = false
    scene.draw(in: ctx)
    return state.docs.indices.map { frame.row($0) }
  }

  /// Puts text on the clipboard. Set by the platform layer.
  public var copyToClipboard: ((String) -> Void)?

  /// Asks the user for an image file and calls back with it, to put behind the playground's glass. Set by the platform layer.
  public var chooseImage: ((@escaping (URL) -> Void) -> Void)? {
    get { playground.preview.glass.chooseImage }
    set { playground.preview.glass.chooseImage = newValue }
  }

  /// Leaves out the panel's line pointing to H (it has been used before).
  public func hideHelpHint() { inspector.help.hideHint() }

  /// Called when H is first used. Set by the platform layer, which remembers it.
  public var onFirstHelp: (() -> Void)? {
    get { inspector.help.onFirstUse }
    set { inspector.help.onFirstUse = newValue }
  }

  // MARK: Heat map

  /// The canvas's scroll-zone ids for sideways swipes over the heat map and over its timeline.
  public static let heatmapZoneID = Heatmap.zoneID
  public static let heatmapTimelineZoneID = Heatmap.timelineZoneID

  /// Re-measures text after the fonts change (for example when the system text size changes).
  public func remeasure() { invoices.remeasure() }

  // MARK: Frames

  /// Advances motion by `dtMs`. Returns `true` while another frame is needed. A focused field
  /// does not keep frames coming: the canvas drives the caret's blink on its own timer.
  public func advance(dtMs: Double) -> Bool {
    // The invoices move whether or not they're open, so they're where they should be when they are again.
    var moving = invoices.advance(dtMs: dtMs)
    let open = open
    if open !== invoices { moving = open.advance(dtMs: dtMs) || moving }
    return inspector.advance(dtMs: dtMs) || moving
  }

  public func build(_ ctx: RenderContext, viewport: CGSize, pointer: CGPoint? = nil) {
    controls.syncPeriod(state.period, open: state.isPeriodMenuOpen)
    ui.begin(ctx, pointer: pointer)
    defer { ui.end() }
    shared.backingScale = CGFloat(ctx.scale)
    invoices.warmAvatars(ctx)
    if tokenRevision != TokenLibrary.shared.revision {
      // A tuned design value: everything laid out from the old ones lays out again.
      tokenRevision = TokenLibrary.shared.revision
      AppTokens.Wrapping.apply()
      invoices.tokensChanged()
      for page in opened.values where page !== invoices { page.tokensChanged() }
    }
    if layout.viewport != viewport { invoices.resize(to: viewport) }
    ctx.addRect(CGRect(origin: .zero, size: viewport), fill: Theme.canvas, layer: .baseChrome)
    ShellScene(layout: layout, activeNav: state.activeNav, controls: controls).draw(in: ctx)
    open.draw(in: ctx, area: layout.panel)
    inspector.draw(ctx, viewport: viewport)
  }

  // MARK: Scrolling

  /// Elastic edges on the panel (`ScrollPosition.bounces`). On by default; the web sets
  /// `overscroll-behavior: none`.
  public var bounces: Bool {
    get { invoices.bounces }
    set { invoices.bounces = newValue }
  }

  /// Extra friction on the system's momentum, per second (`MomentumFriction`): a flick coasts
  /// about a third less far than macOS alone would carry it.
  public var momentumFriction: Double {
    get { invoices.momentumFriction }
    set { invoices.momentumFriction = newValue }
  }

  /// Scrolls the panel by `dy` points (positive reads further down): a trackpad delta (finger or
  /// momentum) moves it at once, a wheel notch eases in over the next frames. Returns whether a
  /// frame is needed.
  @discardableResult
  public func scroll(by dy: CGFloat) -> Bool { open.scroll(by: dy, wheel: false, momentum: false) }

  /// Scrolls the invoices to `y`, on a spring when `animated` (a gesture interrupts it).
  public func scroll(to y: CGFloat, animated: Bool) { invoices.scroll(to: y, animated: animated) }
}

/// The state and the geometry, held where the page and the invoices in its panel both change them: an action changes the state
/// for both, and the invoices' scroll and filter bar are part of the layout.
@MainActor
final class PageShared {
  var state: PageState
  var layout: PageLayout
  /// Device pixels per point, from the last frame drawn.
  var backingScale: CGFloat = 2

  init(state: PageState, layout: PageLayout) {
    self.state = state
    self.layout = layout
  }
}
