import CoreGraphics
import ZeroKitMotion
import ZeroKitComponents
import ZeroKitCore

/// The page's menus and filter bar: what they list, their motion, where they open, and their
/// drawing. The invoices keep one; each menu story keeps its own, so both behave the same. What's
/// open and highlighted is the `PageState`'s, and the invoices they list are their owner's, handed in.
@MainActor
final class Menus {
  /// Where the things menus open from are, this frame.
  struct Places {
    /// The room menus have: the page's panel.
    var area: CGRect
    /// The filter bar's box.
    var filter: CGRect = .zero
    /// The "…" button of the row whose menu is open, while it can be seen.
    var rowButton: CGRect?
    /// The selection bar, while it's up and staying.
    var bar: SelectionBarLayout?
    /// How far above its bottom a menu must stay: over the selection bar.
    var bottomInset: CGFloat = 8
    /// How far under its top: below the toolbar's controls.
    var topInset: CGFloat = 8
  }

  private let measurer: TextMeasuring
  private let appearance: Appearance
  var reduceMotion: () -> Bool = { false }
  /// The invoice actions that can be picked. The rest are dimmed.
  var works = DocAction.built

  private(set) var filterBar = FilterBarMotion()
  private var filter = PanelMotion(.trigger, style: MenuScene.style)
  private var row = PanelMotion(.none, style: MenuScene.style)
  private var commands = PanelMotion(.field, style: MenuScene.style)
  private(set) var items: [MenuItem] = []
  /// Kept while the menu closes, when its row may have gone.
  private var rowOrigin: CGRect = .zero
  /// The palette came out of the selection bar, so it goes back into it.
  private var barShown: SelectionBarLayout?
  /// The behaviour of the menus drawn here. Without it they're drawn and take nothing.
  var controls: MenuControls?
  private var places = Places(area: .zero)

  init(measurer: TextMeasuring, appearance: Appearance) {
    self.measurer = measurer
    self.appearance = appearance
  }

  // MARK: What they list

  func items(_ state: PageState, _ invoices: Invoices) -> [MenuItem] {
    switch state.menu {
    case nil: []
    case .filter: MenuItems.filter(state.statuses, docs: invoices.docs)
    case .row(_, let id): invoices.byID[id].map { MenuItems.row($0, works: works) } ?? []
    case .commands:
      MenuItems.commands(selected: state.selected.compactMap { invoices.byID[$0] }, state: state, works: works,
                         undo: invoices.undoTitle, redo: invoices.redoTitle, query: state.commandQuery.text)
    }
  }

  // MARK: Following the state

  /// Points everything at `state` and `invoices`. Call after any change to either.
  func update(_ state: PageState, _ invoices: Invoices) {
    let still = reduceMotion()
    filterBar.update(state.statuses, measurer: measurer, still: still && state.statuses != filterBar.statuses)
    items = items(state, invoices)
    let id = state.menuHighlight, rows = items.map(\.row)
    let isRow = if case .row = state.menu { true } else { false }
    filter.update(open: state.menu == .filter, items: rows, highlighted: id, layout: layout(.trigger), reduceMotion: still)
    row.update(open: isRow, items: rows, highlighted: id, layout: layout(.none), reduceMotion: still)
    commands.update(open: state.menu == .commands, items: rows, highlighted: id, layout: layout(.field), reduceMotion: still)
    controls?.sync(items)
  }

  /// The arrow keys moved the highlight: the palette scrolls to it.
  func reveal() { commands.reveal(reduceMotion: reduceMotion()) }

  private func layout(_ header: PanelLayout.Header) -> PanelLayout {
    let room = header == .field ? places.area.height - 2 * Self.margin : .infinity
    return PanelLayout(items.map(\.row), header: header, style: MenuScene.style, trigger: header == .trigger ? Self.filterTitle : nil,
                      maxHeight: room > 0 ? room : .infinity, measurer: measurer)
  }

  /// A design value changed.
  func relayout() {
    filterBar.update(filterBar.statuses, measurer: measurer, still: true)
    if filter.isOpen { filter.relayout(layout(.trigger)) }
    if row.isOpen { row.relayout(layout(.none)) }
    if commands.isOpen { commands.relayout(layout(.field)) }
  }

  /// Returns whether anything still moves.
  func advance(dtMs: Double) -> Bool {
    var moving = filterBar.advance(dtMs: dtMs)
    moving = filter.advance(dtMs: dtMs) || moving
    moving = row.advance(dtMs: dtMs) || moving
    return commands.advance(dtMs: dtMs) || moving
  }

  // MARK: Where they are

  private static let filterTitle = "Status"
  /// Around the palette, and between menus and the page's edges.
  static let margin: CGFloat = 16

  func place(_ places: Places) {
    self.places = places
    if let button = places.rowButton, row.isOpen { rowOrigin = button }
    if commands.isOpen || commands.isAtRest { barShown = places.bar }
  }

  /// The palette covers the selection bar, or is on its way to or from it.
  var coversSelectionBar: Bool { !commands.isAtRest }
  /// 0 … 1 as the filter menu covers the button that opened it.
  var filterCovered: Float { filter.opacity }

  private func scene(_ panel: PanelMotion, _ layout: PanelLayout, from origin: CGRect, at topLeft: CGPoint,
                     outOf surface: GlassSurface? = nil) -> PanelScene {
    PanelScene(panel, layout: layout, look: MenuScene.look(appearance, outOf: surface), origin: origin, topLeft: topLeft, z: MenuScene.zOrder)
  }

  private var filterScene: PanelScene? {
    guard !filter.isAtRest, let layout = filter.layout else { return nil }
    let filtering = filterBar.chipsShown > 0.5
    let origin = FilterBarScene.menuOrigin(places.filter, filtering: filtering)
    let x = min(origin.minX, places.area.maxX - 8 - layout.width)
    var scene = scene(filter, layout, from: origin, at: CGPoint(x: x, y: origin.minY + PeriodBarMetrics.pillLead))
    scene.closedPill = origin.width - 2 * MenuScene.inset
    scene.closedRadius = PeriodBarMetrics.trayRadius
    scene.trigger = .init(icon: (filtering ? Icon.plus : .filter).symbol, iconCentre: CGPoint(x: origin.width / 2, y: origin.height / 2),
                          iconColor: Theme.black, iconOpacity: (filtering ? ColorRole.action.icon.secondary : .action.icon.primary).alpha, title: Self.filterTitle,
                          color: Theme.color(.action.text.tertiary))
    return scene
  }

  private var rowScene: PanelScene? {
    guard !row.isAtRest, let layout = row.layout else { return nil }
    let gap = AppTokens.Menu.offset.cg, area = places.area
    // Under its button, its right edge on the button's; above it when there's more room there.
    let below = area.maxY - places.bottomInset - rowOrigin.maxY - gap, above = rowOrigin.minY - gap - area.minY - places.topInset
    var x = rowOrigin.maxX - layout.width
    var y = rowOrigin.maxY + gap
    if below < layout.height {
      if above >= layout.height {
        y = rowOrigin.minY - gap - layout.height
      } else {
        // Room for it neither way: beside the button, as high as it needs to be.
        x = rowOrigin.minX - gap - layout.width
        y = max(area.minY + 8, area.maxY - places.bottomInset - layout.height)
      }
    }
    return scene(row, layout, from: rowOrigin, at: CGPoint(x: max(area.minX + 8, x).rounded(), y: y.rounded()))
  }

  private var commandScene: PanelScene? {
    guard !commands.isAtRest, let layout = commands.layout else { return nil }
    let area = places.area, height = commands.openHeight
    // Its foot where the selection bar's is; a shorter list pulls the foot up, not the field down.
    let foot = barShown?.bar.maxY ?? area.maxY - SelectionBarLayout.bottomInset
    let topLeft = CGPoint(x: snapX(area.midX - layout.width / 2), y: max(area.minY + 8, foot - height).rounded())
    if let bar = barShown?.bar {
      var scene = scene(commands, layout, from: bar, at: topLeft, outOf: .selectionBar)
      scene.isHouseShown = true
      return scene
    }
    // No bar to open from: it comes in low and small, as the bar itself does.
    let full = CGRect(origin: topLeft, size: CGSize(width: layout.width, height: commands.height))
    let scale = CGFloat(SelectionBarMotion.awayScale)
    let away = CGRect(x: full.midX - full.width * scale / 2, y: full.maxY - full.height * scale + CGFloat(SelectionBarMotion.awayY),
                      width: full.width * scale, height: full.height * scale)
    return scene(commands, layout, from: away, at: topLeft)
  }

  /// The filter or row menu, inside its primitive's content.
  private func draw(_ scene: PanelScene?, _ menu: OpenMenu?, in ctx: RenderContext, clip: CGRect) {
    let menu = menu.flatMap { $0 == .commands ? nil : $0 } ?? .row(0, "")
    let kind: OpenMenu = scene?.panel.header == .trigger ? .filter : menu
    guard let controls else {
      scene?.draw(in: ctx, clip: clip)
      return
    }
    guard let scene else { return }
    controls.inMenu(kind, shell: scene.shell, z: MenuScene.zOrder) { scene.draw(in: ctx, clip: clip, parts: controls.parts(of: kind)) }
  }

  /// Whether the filter menu is open, and so draws the filter button as its first row.
  var isFilterOpen: Bool { filter.isOpen }

  private func openScene(_ state: PageState) -> PanelScene? {
    switch state.menu {
    case nil: nil
    case .filter: filterScene
    case .row: rowScene
    case .commands: commandScene
    }
  }

  // MARK: The pointer and scrolling

  /// Where the open menu is.
  func shell(_ state: PageState) -> CGRect? { openScene(state)?.shell }

  /// Whether `point` is on the open menu.
  func contains(_ point: CGPoint, _ state: PageState) -> Bool { openScene(state)?.shell.contains(point) == true }

  /// Scrolls the palette's list. Returns whether it moved.
  func scroll(by dy: CGFloat) -> Bool { commands.scroll(by: dy) }

  // MARK: Drawing

  /// The menus, over the page. `drawBar`: draws the selection bar's contents, at an opacity, while
  /// the palette grows out of its house.
  func draw(in ctx: RenderContext, _ state: PageState, clip: CGRect, drawBar: (SelectionBarLayout, Float) -> Void = { _, _ in }) {
    draw(filterScene, .filter, in: ctx, clip: clip)
    draw(rowScene, state.menu, in: ctx, clip: clip)
    guard let scene = commandScene else {
      // Closed, so the palette's parts hear of it.
      controls?.inPalette(shell: .zero, z: MenuScene.zOrder) {}
      return
    }
    let paint = { [self] in
      scene.draw(in: ctx, clip: clip, parts: controls?.parts(of: .commands)) { [self] rect, opacity in
        ctx.withOpacity(opacity) {
          let size = AppTokens.Text.body.value.size, inset = AppTokens.Menu.rowPadding.cg - 12
          if controls?.field(ctx, frame: rect, size: size, leadingInset: inset, layer: MenuScene.content) != true {
            _ = ctx.textEditor(id: HitID.commandField, rect: rect, state: state.commandQuery, placeholder: "Find a command",
                               role: .regular, fontSizePt: size, multiline: false, isFocused: false, drawsField: false,
                               axRole: .textField, leadingInsetPt: inset, layer: MenuScene.content, zOrder: MenuScene.zOrder + 1,
                               colors: Theme.fieldColors)
          }
        }
      }
    }
    if let controls { controls.inPalette(shell: scene.shell, z: MenuScene.zOrder, paint) } else { paint() }
    if let bar = barShown {
      let left = 1 - min(1, Float(commands.grow) * 3)
      if left > 0.002 { drawBar(bar, left) }
    }
  }
}
