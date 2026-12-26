import CoreGraphics
import Foundation
import ZeroKitComponents
import ZeroKitCore
import ZeroKitUIAdapter

/// The tooling of one page: the playground, the design system's pages and the inspector, and undo for what they tune. It's all
/// the page and its host know of this folder, and they know it as a `PageTooling`.
@MainActor
final class Tooling: PageTooling {
  private let site: ToolingSite
  /// Undo, for what the inspector tunes.
  private let history = TuningHistory()
  /// The design system's parts, one at a time. The inspector tunes what it shows.
  private lazy var playground = makePlayground()
  /// The circle in the corner, which changes anything on screen. Off until the host turns it on.
  private lazy var inspector = makeInspector()

  init(_ site: ToolingSite) {
    self.site = site
  }

  // MARK: Its pages

  func page(for item: NavItem) -> (any PanelPage)? {
    switch item {
    case .clients: playground
    case .designSystem: DesignSystem(ui: site.ui) { [unowned self] in site.copy($0) }
    case .home, .inbox, .invoices, .payments, .bills, .products: nil
    }
  }

  var chooseImage: ((@escaping (URL) -> Void) -> Void)? {
    get { playground.preview.glass.chooseImage }
    set { playground.preview.glass.chooseImage = newValue }
  }

  private func makePlayground() -> Playground {
    let playground = Playground(StoryEnvironment(
      docs: site.seed, days: site.days, avatars: site.avatars, measurer: site.measurer, appearance: site.appearance,
      reduceMotion: site.reduceMotion, scale: { [unowned self] in site.shared.backingScale },
      drawRows: { [unowned self] ctx, stage, state, controls in
        drawStoryRows(ctx, in: stage, state, controls: controls)
      }, ui: site.ui))
    playground.onOpen = { [unowned self] in inspector.itemChanged() }
    playground.inspector = { [unowned self] in inspector.room }
    playground.changes = { [unowned self] in inspector.changed }
    return playground
  }

  /// A story's rows: a table of `state.docs` drawn by the list's own scene, centred on the
  /// stage. Returns each row's rect.
  private func drawStoryRows(_ ctx: RenderContext, in stage: CGRect, _ state: DocRowStoryState,
                             controls: PageControls?) -> [CGRect] {
    guard !state.docs.isEmpty, let source = site.invoices.groups.first else { return [] }
    let group = DocGroup(id: source.id, title: source.title, subtitle: source.subtitle, range: source.range,
                         docs: state.docs, limit: nil, slot: source.slot)
    let width = min(stage.width, site.shared.layout.column.width)
    let probe = GroupFrame(top: 0, width: width, x: 0, rows: state.docs.count, hasMore: false)
    let top = (stage.midY - probe.fullHeight / 2).rounded()
    let frame = GroupFrame(top: top, width: width, x: (stage.midX - width / 2).rounded(), rows: state.docs.count,
                           hasMore: false)
    let content = DocTableMetrics.contentWidths(state.docs, measurer: site.measurer)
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
      days: site.days,
      avatars: site.avatars, hover: hover, rowStates: rowStates, header: HeaderMotion(), morphs: state.morphs, labelMorph: nil,
      clip: stage)
    scene.controls = controls
    scene.sorts = false
    scene.draw(in: ctx)
    return state.docs.indices.map { frame.row($0) }
  }

  // MARK: The inspector's circle

  private func makeInspector() -> Inspector {
    Inspector(ui: site.ui, history: history, host: Inspector.Host(
      elements: { [unowned self] in site.open().elements }, regions: { [unowned self] in regions() },
      story: { [unowned self] in playground.catalog.shelf[$0] }, states: site.states,
      names: { [unowned self] in playground.catalog.names }, copy: site.copy,
      isPlayground: { [unowned self] in site.shared.state.activeNav == .clients },
      item: { [unowned self] in playground.item }, preview: { [unowned self] in playground.preview },
      open: { [unowned self] id in
        if site.shared.state.activeNav != .clients { site.apply(.navigate(.clients)) }
        playground.open(id)
      }))
  }

  /// The app's own screens, for the inspector to pick from: where each piece is, and what it's one of.
  private func regions() -> [PageRegion] {
    let rail = PageRegion(id: "rail", component: "rail", frame: site.shared.layout.rail)
    return site.open() === site.invoices ? [rail] + site.invoices.regions() : [rail]
  }

  var isEnabled: Bool {
    get { inspector.isEnabled }
    set { inspector.isEnabled = newValue }
  }

  var corner: String {
    get { inspector.corner.rawValue }
    set { if let corner = Inspector.Corner(rawValue: newValue) { inspector.corner = corner } }
  }

  var onMove: (String) -> Void = { _ in } {
    didSet { inspector.onMove = { [onMove] in onMove($0.rawValue) } }
  }

  var reduceMotion: Bool {
    get { inspector.reduceMotion }
    set { inspector.reduceMotion = newValue }
  }

  func hideHelpHint() { inspector.help.hideHint() }

  var onFirstHelp: (() -> Void)? {
    get { inspector.help.onFirstUse }
    set { inspector.help.onFirstUse = newValue }
  }

  // MARK: Input, which the inspector takes before the page

  func covers(_ point: CGPoint) -> Bool { inspector.covers(point) }
  func pointerMoved(to point: CGPoint?) -> Bool { inspector.pointerMoved(to: point) }
  func press(at point: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
    inspector.press(at: point, clickCount: clickCount, modifiers: modifiers)
  }
  var isPressed: Bool { inspector.isPressed }
  func drag(to point: CGPoint) { inspector.drag(to: point) }
  func release() { inspector.release() }
  func wantsCrosshair(at point: CGPoint) -> Bool { inspector.wantsCrosshair(at: point) }
  func key(_ event: KeyEvent) -> Bool { inspector.key(event) }
  func keyUp(_ event: KeyEvent) -> Bool { inspector.keyUp(event) }

  // MARK: Frames

  func leavePage() { inspector.leavePage() }
  func advance(dtMs: Double) -> Bool { inspector.advance(dtMs: dtMs) }
  func draw(_ ctx: RenderContext, viewport: CGSize) { inspector.draw(ctx, viewport: viewport) }
}

/// A build with the tooling. `NoTooling.swift` is built in place of this folder otherwise, and says the same two things the
/// other way.
extension Page {
  /// Whether this build has the playground, the design system's pages and the inspector.
  public nonisolated static let hasTooling = true

  static func makeTooling(_ site: ToolingSite) -> (any PageTooling)? { Tooling(site) }
}
