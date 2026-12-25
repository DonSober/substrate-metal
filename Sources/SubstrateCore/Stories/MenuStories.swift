import CoreGraphics
import ZeroKitMotion
import ZeroKitComponents
import ZeroKitCore

/// A menu story's state and motion: the app's own `PageState` and `Menus`, so presses and keys mean
/// what they do on the page.
@MainActor
private final class MenuControl {
  let env: StoryEnvironment
  let menus: Menus
  private(set) var state: PageState
  private(set) var last: String?
  var keepsSelection = false
  private(set) lazy var buttons = env.pageControls(story) { [unowned self] id in
    if let action = InputMap.action(forHit: id) { apply(action) }
  }
  private let story: String
  var places = Menus.Places(area: .zero) {
    didSet { menus.place(places) }
  }

  /// `isLive`: off, the menu is only drawn, taking neither presses nor focus.
  init(_ env: StoryEnvironment, story: String, isLive: Bool = true) {
    self.env = env
    self.story = story
    menus = Menus(docs: env.docs, measurer: env.measurer, appearance: env.appearance)
    menus.reduceMotion = env.reduceMotion
    state = PageState(today: env.days.today)
    guard isLive else { return }
    menus.controls = MenuControls(ui: env.ui, prefix: "\(env.idPrefix)story.\(story).", isModal: false, states: buttons.states, owner: MenuControls.Owner(
      state: { [unowned self] in self.state },
      send: { [unowned self] in apply($0) },
      type: { [unowned self] in setQuery($0) },
      reveal: { [unowned self] in menus.reveal() }))
  }

  func apply(_ action: Action) {
    if case .chooseMenuItem(let id) = action {
      guard let item = menus.items(state).first(where: { $0.id == id }), item.isEnabled else { return }
      apply(.closeMenu)
      last = "Picked \(item.title)"
      if case .page(let action) = item.command { apply(action) }
      return
    }
    if action == .clearSelection, keepsSelection { return }
    // The search field isn't here to focus.
    if action == .focusSearch { return }
    state.apply(action, menuItems: menus.items(state))
    refresh()
    if case .toggleMenu = action { last = nil }
  }

  func refresh() {
    if state.menu == .commands, state.menuHighlight == nil {
      state.apply(.edgeMenuHighlight, menuItems: menus.items(state))
    }
    menus.update(state)
  }

  func setOpen(_ menu: OpenMenu, _ open: Bool) {
    if (state.menu == menu) != open { apply(.toggleMenu(menu)) }
  }

  /// Opens the menu, and for the pill walks down its rows, or else closes it again.
  func demo(_ transition: String, _ menu: OpenMenu) -> [DemoStep] {
    let open = [
      DemoStep(0) { [unowned self] in setOpen(menu, false) },
      DemoStep(350) { [unowned self] in setOpen(menu, true) },
    ]
    guard transition == AppMotion.menuFollow.name || transition == AppMotion.menuPillFade.name else {
      return open + [DemoStep(1500) { [unowned self] in setOpen(menu, false) }]
    }
    let walk: [DemoStep] = [0, 1, 3, 2].enumerated().map { n, row in
      DemoStep(900 + Double(n) * 450) { [unowned self] in
        let items = menus.items(state).filter(\.isEnabled)
        if !items.isEmpty { apply(.highlightMenuItem(items[row % items.count].id)) }
      }
    }
    return open + walk + [DemoStep(2700) { [unowned self] in apply(.highlightMenuItem(nil)) }]
  }

  private func setQuery(_ text: String) {
    guard text != state.commandQuery.text else { return }
    state.editCommandQuery { $0.setText(text) }
    state.apply(.highlightMenuItem(nil))
    refresh()
    menus.reveal()
  }

  /// Which invoice actions can be picked: the ones that work in the app, or all of them.
  var allWork: Bool {
    get { menus.works.count == DocAction.allCases.count }
    set {
      menus.works = newValue ? Set(DocAction.allCases) : DocAction.built
      refresh()
    }
  }

  var allWorkControl: StoryControl {
    .toggle("works", "All rows on", allWork, help: "Lets every action be picked here. In the app the ones not built yet are dimmed.")
  }
}

private let menuPaints: [StoryPaint] = [
  .color(AppTokens.Palette.ink), .strength(AppTokens.Palette.label), .strength(AppTokens.Palette.muted),
]
private let menuMotions = [AppMotion.menuMorph, AppMotion.menuFollow, AppMotion.menuPillFade, AppMotion.menuRowIn, AppMotion.menuFade]

/// The toolbar's filter bar, as the filter stories show it.
@MainActor
private func drawFilterBar(_ ctx: RenderContext, _ control: MenuControl, at origin: CGPoint, stage: CGRect) {
  let bar = CGRect(origin: origin, size: CGSize(width: control.menus.filterBar.width, height: PageLayout.controlHeight))
  control.places = Menus.Places(area: stage, filter: bar)
  var scene = FilterBarScene(bar: bar, motion: control.menus.filterBar, appearance: control.env.appearance,
                             layer: ToolbarScene.layer, covered: control.menus.filterCovered)
  scene.menuButton = { frame, label in
    if !control.menus.isFilterOpen { control.menus.controls?.filterTrigger(frame: frame, label: label) }
  }
  scene.controls = control.buttons
  scene.draw(in: ctx)
}

@MainActor
final class FilterMenuStory: ComponentStory {
  let info = StoryInfo(id: "filterMenu", name: "FilterMenu", tier: .component,
                       description: "The toolbar's filter button, opening into the statuses not picked yet. Each one picked becomes a chip.",
                       covers: ["Menu"])
  private let env: StoryEnvironment
  private let control: MenuControl
  private var backdrop = StoryBackdrop.invoices
  let swaps = Swaps(glass: [.tray, .pill, .menuPanel, .menuHighlight],
                    inks: [AppTokens.Inks.menuRow, AppTokens.Inks.menuRowEnd, AppTokens.Inks.menuButton])

  init(_ env: StoryEnvironment) {
    self.env = env
    control = MenuControl(env, story: "filterMenu")
  }

  var controls: [StoryControl] {
    [
      .toggle("open", "Open", control.state.menu == .filter, help: "Opens or closes the menu, as a press on the button does."),
      .button("clear", "Clear filters", help: "Takes every chip away."),
      StoryBackdrop.control(backdrop),
    ]
  }

  var tokens: [Token] { AppTokens.Menu.shared }
  var parts: [String] { ["tray", "filterChip"] }
  var paints: [StoryPaint] { menuPaints }
  var styles: [TextToken] { [AppTokens.Text.menu, AppTokens.Text.menuDetail] }
  /// Not the pill fade: its pill rests on the button's row rather than fading out.
  var motions: [MotionPreset] { menuMotions.filter { $0 != AppMotion.menuPillFade } + [AppMotion.hoverFade, AppMotion.pressFade] }
  func demo(_ transition: String) -> [DemoStep] {
    if let fades = fadeDemo(transition, [HitID.filter], { [unowned self] in control.buttons }) {
      return [DemoStep(0) { [unowned self] in
        // The open menu and the chips take the button's place.
        set("open", to: 0)
        set("clear", to: 1)
      }] + fades
    }
    return [DemoStep(0) { [unowned self] in set("clear", to: 1) }] + control.demo(transition, .filter)
  }
  var note: String? {
    let on = control.state.statuses
    guard !on.isEmpty else { return nil }
    return "\(env.docs.count { on.contains($0.status) }) of \(env.docs.count) invoices match"
  }

  func set(_ key: String, to value: Double) {
    switch key {
    case "open": control.setOpen(.filter, value == 1 && control.state.statuses.count < Doc.Status.filterable.count)
    case "clear": control.apply(.clearStatuses)
    case "behind": backdrop = StoryBackdrop(rawValue: Int(value)) ?? .canvas
    default: break
    }
  }

  /// The filter button, with a little room round it.
  func contentBounds(in stage: CGRect) -> CGRect? {
    CGRect(x: stage.midX - 185, y: stage.midY - 215, width: 90, height: PageLayout.controlHeight)
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    backdrop.draw(ctx, stage, env)
    drawFilterBar(ctx, control, at: CGPoint(x: (stage.midX - 180).rounded(), y: (stage.midY - 215).rounded()), stage: stage)
    control.menus.draw(in: ctx, control.state, clip: stage)
  }

  func advance(dtMs: Double) -> Bool { control.menus.advance(dtMs: dtMs) }
  func tokensChanged() { control.menus.relayout() }
  func leave() { control.apply(.closeMenu) }
}

@MainActor
final class FilterChipStory: ComponentStory {
  let info = StoryInfo(id: "filterChip", name: "FilterChip", tier: .component,
                       description: "The filters on, each with its ×, and Clear all before them.", covers: ["FilterBar"])
  private let env: StoryEnvironment
  private let control: MenuControl
  private var backdrop = StoryBackdrop.canvas
  let swaps = Swaps(glass: [.tray, .pill],
                    inks: [AppTokens.Inks.chipName, AppTokens.Inks.chipClear, AppTokens.Inks.chipRemove])

  init(_ env: StoryEnvironment) {
    self.env = env
    control = MenuControl(env, story: "filterChip")
    set("chips", to: 3)
  }

  var controls: [StoryControl] {
    [
      .slider("chips", "Chips", Double(control.state.statuses.count), 0...Double(Doc.Status.filterable.count),
              help: "How many filters are on. With none it's the filter button."),
      StoryBackdrop.control(backdrop),
    ]
  }

  var tokens: [Token] { AppTokens.FilterChip.all }
  let states = [AppTokens.States.chipRemove, AppTokens.States.chipClear]
  var parts: [String] { ["tray"] }
  var stateSources: [ControlStates] { [control.buttons.states] }
  /// With no chips there's none of them.
  func prepare(for style: StateStyle) {
    if control.state.statuses.isEmpty { set("chips", to: 3) }
  }
  var paints: [StoryPaint] {
    typealias P = AppTokens.Palette
    return [.color(P.ink), .color(P.clear), .strength(P.secondary), .strength(P.muted), .strength(P.faint), .strength(P.hairline), .strength(P.group)]
  }
  var styles: [TextToken] { [AppTokens.Text.chip] }
  var motions: [MotionPreset] { [AppMotion.filterReshape, AppMotion.filterFade, AppMotion.hoverFade, AppMotion.pressFade] }

  /// Chips coming and going.
  func demo(_ transition: String) -> [DemoStep] {
    if let fades = fadeDemo(transition, [HitID.filterClear, HitID.filter], { [unowned self] in control.buttons }) {
      return [DemoStep(0) { [unowned self] in set("chips", to: 3) }] + fades
    }
    return [(0.0, 1), (500, 4), (1200, 2), (1900, 3)].map { at, chips in
      DemoStep(at) { [unowned self] in set("chips", to: Double(chips)) }
    }
  }

  func set(_ key: String, to value: Double) {
    switch key {
    case "chips":
      while control.state.statuses.count > Int(value) { control.apply(.removeStatus(control.state.statuses.last!)) }
      for status in Doc.Status.filterable where control.state.statuses.count < Int(value) { control.apply(.addStatus(status)) }
    case "behind": backdrop = StoryBackdrop(rawValue: Int(value)) ?? .canvas
    default: break
    }
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    backdrop.draw(ctx, stage, env)
    let width = control.menus.filterBar.width
    drawFilterBar(ctx, control, at: CGPoint(x: (stage.midX - width / 2).rounded(), y: (stage.midY - PageLayout.controlHeight / 2).rounded()), stage: stage)
    control.menus.draw(in: ctx, control.state, clip: stage)
  }

  func advance(dtMs: Double) -> Bool { control.menus.advance(dtMs: dtMs) }
  func tokensChanged() { control.menus.relayout() }
  func leave() { control.apply(.closeMenu) }
}

@MainActor
final class RowMenuStory: ComponentStory {
  let info = StoryInfo(id: "rowMenu", name: "RowMenu", tier: .component,
                       description: "What a row's “…” button opens. It lists what suits the invoice's status.", covers: ["Menu"])
  private static let statuses: [Doc.Status] = [.draft, .unpaid, .paid, .void]
  private let env: StoryEnvironment
  private let control: MenuControl
  private var status = Doc.Status.unpaid
  private var row: CGRect = .zero
  let swaps = Swaps(glass: [.menuPanel, .menuHighlight])

  init(_ env: StoryEnvironment) {
    self.env = env
    control = MenuControl(env, story: "rowMenu")
  }

  private var doc: Doc? { env.docs.first { $0.status == status } }
  private var menu: OpenMenu? { doc.map { .row(0, $0.id) } }

  var controls: [StoryControl] {
    [
      .choice("status", "Status", ["Draft", "Unpaid", "Paid", "Void"], Self.statuses.firstIndex(of: status) ?? 0, showsLabel: false,
              help: "The invoice's status, which decides what the menu lists."),
      .toggle("open", "Open", control.state.menu != nil, help: "Opens or closes the menu, as a press on “…” does."),
      control.allWorkControl,
    ]
  }

  var tokens: [Token] { AppTokens.Menu.rowOnly }
  /// Every menu's rows, the filter's and ⌘ Actions' too.
  let states = [AppTokens.States.menuRow]
  var stateSources: [ControlStates] { [control.buttons.states] }
  func prepare(for style: StateStyle) { set("open", to: 1) }
  var parts: [String] { ["filterMenu", "docRow"] }
  var paints: [StoryPaint] { menuPaints }
  var styles: [TextToken] { [AppTokens.Text.menu] }
  var motions: [MotionPreset] { menuMotions }
  func demo(_ transition: String) -> [DemoStep] { control.demo(transition, menu ?? .row(0, "")) }
  var note: String? { control.last }

  func set(_ key: String, to value: Double) {
    switch key {
    case "status":
      let open = control.state.menu != nil
      control.apply(.closeMenu)
      status = Self.statuses[Int(value)]
      if open, let menu { control.setOpen(menu, true) }
    case "open": if let menu { control.setOpen(menu, value == 1) }
    case "works": control.allWork = value == 1
    default: break
    }
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    guard let doc else { return }
    let box = CGRect(x: stage.minX, y: stage.minY, width: stage.width, height: stage.height - 200)
    row = env.drawRows(ctx, box, DocRowStoryState(docs: [doc], selected: [], selecting: false,
                                                  hovered: control.state.menu != nil || pointer.map(row.contains) == true ? 0 : nil), nil).first ?? .zero
    let button = DocTableScene.menuButton(in: row)
    control.places = Menus.Places(area: stage, rowButton: button)
    control.menus.controls?.rowTrigger(0, doc.id, frame: button, label: "More actions for \(doc.name)")
    control.menus.draw(in: ctx, control.state, clip: stage)
  }

  func advance(dtMs: Double) -> Bool { control.menus.advance(dtMs: dtMs) }
  func tokensChanged() { control.menus.relayout() }
  func leave() { control.apply(.closeMenu) }
}

@MainActor
final class CommandsStory: ComponentStory {
  let info = StoryInfo(id: "commands", name: "⌘ Actions", tier: .component,
                       description: "The selection bar opening into what the selection can do, then the page's commands. Type to find one.",
                       covers: ["Menu"])
  private let env: StoryEnvironment
  private let control: MenuControl
  private var bar = SelectionBarMotion()
  private var layout: SelectionBarLayout?
  private var backdrop = StoryBackdrop.invoices
  let swaps = Swaps(glass: [.selectionBar, .pill, .menuPanel, .menuHighlight],
                    inks: [AppTokens.Inks.commandsHeading])
  /// × and Clear selection leave the bar where it is (on a view's canvas, which is there
  /// to look at it).
  var keepsSelection: Bool {
    get { control.keepsSelection }
    set { control.keepsSelection = newValue }
  }

  init(_ env: StoryEnvironment) {
    self.env = env
    control = MenuControl(env, story: "commands")
    set("count", to: 3)
  }

  var controls: [StoryControl] {
    [
      .slider("count", "Selected", Double(control.state.selected.count), 0...Double(min(12, env.docs.count)),
              help: "How many invoices are selected. With none, the palette opens without the bar, as ⌘K does in the app."),
      .toggle("open", "Open", control.state.menu == .commands, help: "Opens or closes the palette, as Actions does. In the app ⌘K does too; here it finds a component."),
      control.allWorkControl,
      StoryBackdrop.control(backdrop),
    ]
  }

  /// The selection bar, which stands near the foot of the stage.
  func contentBounds(in stage: CGRect) -> CGRect? {
    let h = SelectionBarLayout.height
    return CGRect(x: stage.midX - 170, y: stage.midY + 200 - SelectionBarLayout.bottomInset - h, width: 340, height: h)
  }

  var tokens: [Token] { AppTokens.Commands.all }
  var parts: [String] { ["filterMenu", "selectionBar"] }
  var paints: [StoryPaint] { menuPaints }
  var styles: [TextToken] { [AppTokens.Text.menu, AppTokens.Text.menuDetail, AppTokens.Text.menuHeading] }
  var motions: [MotionPreset] { menuMotions + [AppMotion.hoverFade, AppMotion.pressFade] }
  func demo(_ transition: String) -> [DemoStep] {
    let ids = [HitID.selectionActions, HitID.selectionAgent, HitID.selectionClear]
    guard let fades = fadeDemo(transition, ids, { [unowned self] in control.buttons }) else { return control.demo(transition, .commands) }
    return [DemoStep(0) { [unowned self] in set("open", to: 0) }] + fades
  }
  var note: String? { control.last }

  func set(_ key: String, to value: Double) {
    switch key {
    case "count":
      let ids = env.docs.prefix(Int(value)).map(\.id)
      control.apply(.clearSelection)
      for id in ids { control.apply(.toggleSelected(id)) }
    case "open": control.setOpen(.commands, value == 1)
    case "works": control.allWork = value == 1
    case "behind": backdrop = StoryBackdrop(rawValue: Int(value)) ?? .canvas
    default: break
    }
    refreshBar()
  }

  private func refreshBar() { bar.update(count: control.state.selected.count, reduceMotion: env.reduceMotion()) }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    refreshBar()
    backdrop.draw(ctx, stage, env)
    typealias M = SelectionBarLayout
    let foot = min(stage.maxY, (stage.midY + 200).rounded())
    layout = bar.isDocked ? M(count: M.countText(bar.count), panel: CGRect(x: stage.minX, y: stage.minY, width: stage.width,
                                                                            height: foot - stage.minY), measurer: env.measurer) : nil
    control.places = Menus.Places(area: CGRect(x: stage.minX, y: stage.minY, width: stage.width, height: foot - stage.minY),
                                  bar: control.state.selected.isEmpty ? nil : layout)
    if let layout, !control.menus.coversSelectionBar {
      SelectionBarScene(layout: layout, opacity: bar.opacity, offsetY: bar.offsetY, scale: bar.scale,
                        appearance: env.appearance, controls: control.buttons).draw(in: ctx)
    }
    control.menus.draw(in: ctx, control.state, clip: stage) { layout, opacity in
      SelectionBarScene(layout: layout, opacity: opacity, offsetY: 0, scale: 1,
                        appearance: env.appearance, isOnPalette: true, controls: control.buttons).draw(in: ctx)
    }
  }

  func scroll(by dy: CGFloat) -> Bool { control.state.menu == .commands && control.menus.scroll(by: dy) }
  func advance(dtMs: Double) -> Bool {
    let moving = bar.advance(dtMs: dtMs)
    return control.menus.advance(dtMs: dtMs) || moving
  }
  func tokensChanged() { control.menus.relayout() }
  func leave() { control.apply(.closeMenu) }
}

/// A row's menu on its own, held open: the canvas's look at a menu panel and its highlight.
@MainActor
final class MenuPiece: ComponentStory {
  var styles: [TextToken] { [AppTokens.Text.menu, AppTokens.Text.menuDetail] }
  let info = StoryInfo(id: "menuPiece", name: "Menu", tier: .component, description: "A row's menu, held open.")
  let swaps = Swaps(glass: [.menuPanel, .menuHighlight],
                    inks: [AppTokens.Inks.menuRow, AppTokens.Inks.menuRowEnd])
  private let env: StoryEnvironment
  private let control: MenuControl
  /// Held open; off, something else opens and closes it.
  var staysOpen = true

  init(_ env: StoryEnvironment) {
    self.env = env
    // Only drawn: a live menu takes the focus, which closes a toggle's settings.
    control = MenuControl(env, story: "menuPiece", isLive: false)
  }

  private var doc: Doc? { env.docs.first { $0.status == .unpaid } }

  var controls: [StoryControl] { [] }
  var paints: [StoryPaint] { menuPaints }

  var isOpen: Bool { control.state.menu != nil }
  func setOpen(_ open: Bool) {
    guard let doc else { return }
    control.setOpen(.row(0, doc.id), open)
    // One row lit, so the highlight's glass is there to judge.
    if open, let first = control.menus.items(control.state).first(where: \.isEnabled) {
      control.apply(.highlightMenuItem(first.id))
    }
  }

  func contentBounds(in stage: CGRect) -> CGRect? {
    guard let doc else { return nil }
    let layout = PanelLayout(MenuItems.row(doc, works: DocAction.built).map(\.row), style: MenuScene.style, measurer: env.measurer)
    return CGRect(x: (stage.midX - layout.width / 2).rounded(), y: (stage.midY - layout.height / 2).rounded(),
                  width: layout.width, height: layout.height)
  }

  func set(_ key: String, to value: Double) {}

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    guard let doc, let bounds = contentBounds(in: stage) else { return }
    // Where a row's “…” would be for the menu to hang here.
    let button = CGRect(x: bounds.maxX - 24, y: bounds.minY - AppTokens.Menu.offset.cg - 24, width: 24, height: 24)
    control.places = Menus.Places(area: stage.insetBy(dx: -stage.width, dy: -stage.height), rowButton: button)
    if staysOpen, !isOpen { setOpen(true) }
    control.menus.controls?.rowTrigger(0, doc.id, frame: button, label: "More actions for \(doc.name)")
    control.menus.draw(in: ctx, control.state, clip: stage)
  }

  func advance(dtMs: Double) -> Bool { control.menus.advance(dtMs: dtMs) }
  func tokensChanged() { control.menus.relayout() }
  func leave() { control.apply(.closeMenu) }
}
