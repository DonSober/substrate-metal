import CoreGraphics
import SubstrateMotion
import ZeroKitCore

/// A menu story's state and motion: the app's own `PageState` and `Menus`, so presses and keys mean
/// what they do on the page.
@MainActor
private final class MenuControl {
  let env: StoryEnvironment
  let menus: Menus
  private(set) var state: PageState
  private(set) var last: String?
  var places = Menus.Places(area: .zero) {
    didSet { menus.place(places) }
  }

  init(_ env: StoryEnvironment, docs: [Doc]? = nil) {
    self.env = env
    menus = Menus(docs: docs ?? env.docs, measurer: env.measurer, appearance: env.appearance)
    menus.reduceMotion = env.reduceMotion
    state = PageState(today: env.days.today)
  }

  func apply(_ action: Action) {
    if case .chooseMenuItem(let id) = action {
      guard let item = menus.items(state).first(where: { $0.id == id }), item.isEnabled else { return }
      apply(.closeMenu)
      last = "Picked \(item.title)"
      if case .page(let action) = item.command { apply(action) }
      return
    }
    // The search field isn't here to focus.
    if action == .focusSearch { return }
    state.apply(action, menuItems: menus.items(state))
    refresh()
    switch action {
    case .stepMenuHighlight, .edgeMenuHighlight: menus.reveal()
    case .toggleMenu: last = nil
    default: break
    }
  }

  func refresh() {
    if state.menu == .commands, state.menuHighlight == nil {
      state.apply(.edgeMenuHighlight(last: false), menuItems: menus.items(state))
    }
    menus.update(state)
  }

  func setOpen(_ menu: OpenMenu, _ open: Bool) {
    if (state.menu == menu) != open { apply(.toggleMenu(menu)) }
  }

  func pointerMoved(to point: CGPoint?) {
    if state.menu != nil { apply(.highlightMenuItem(menus.highlight(at: point, state))) }
  }

  /// Returns whether an open menu took the press.
  func press(at point: CGPoint) -> Bool {
    guard state.menu != nil else { return false }
    if let action = menus.press(at: point, state) { apply(action) }
    return true
  }

  func key(_ event: KeyEvent) -> Bool {
    guard state.menu != nil, let action = InputMap.action(forKey: event, in: state) else { return false }
    apply(action)
    return true
  }

  func editQuery(_ mutate: (inout TextEditorState) -> Void) {
    let before = state.commandQuery.text
    state.editCommandQuery(mutate)
    guard state.commandQuery.text != before else { return }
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

private let menuPaints: [Paint] = [
  .color(AppTokens.Palette.ink), .strength(AppTokens.Palette.label), .strength(AppTokens.Palette.muted),
]
private let menuMotions = [AppMotion.menuMorph, AppMotion.menuFollow, AppMotion.menuPillFade, AppMotion.menuRowIn, AppMotion.menuFade]

/// The toolbar's filter bar, as the filter stories show it.
@MainActor
private func drawFilterBar(_ ctx: RenderContext, _ control: MenuControl, hover: HoverFades, at origin: CGPoint, stage: CGRect) {
  let bar = CGRect(origin: origin, size: CGSize(width: control.menus.filterBar.width, height: PageLayout.controlHeight))
  control.places = Menus.Places(area: stage, filter: bar)
  FilterBarScene(bar: bar, motion: control.menus.filterBar, hover: hover, appearance: control.env.appearance,
                 layer: ToolbarScene.layer, covered: control.menus.filterCovered).draw(in: ctx)
}

@MainActor
private func filterButton(_ control: MenuControl, at point: CGPoint?) -> String? {
  guard let point, control.state.menu == nil else { return nil }
  return FilterBarScene.button(at: point, bar: control.places.filter, motion: control.menus.filterBar)
}

@MainActor
final class FilterMenuStory: ComponentStory {
  let info = StoryInfo(id: "filterMenu", name: "FilterMenu", tier: .component,
                       description: "The toolbar's filter button, opening into the statuses not picked yet. Each one picked becomes a chip.",
                       covers: ["Menu"])
  private let env: StoryEnvironment
  private let control: MenuControl
  private var hover = HoverFades()
  private var backdrop = StoryBackdrop.invoices

  init(_ env: StoryEnvironment) {
    self.env = env
    control = MenuControl(env)
  }

  var controls: [StoryControl] {
    [
      .toggle("open", "Open", control.state.menu == .filter, help: "Opens or closes the menu, as a press on the button does."),
      .button("clear", "Clear filters", help: "Takes every chip away."),
      StoryBackdrop.control(backdrop),
    ]
  }

  var tokens: [Token] { AppTokens.Menu.all }
  var paints: [Paint] { menuPaints }
  var styles: [TextToken] { [AppTokens.Text.menu, AppTokens.Text.menuDetail] }
  var motions: [MotionPreset] { menuMotions }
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

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    backdrop.draw(ctx, stage, env)
    drawFilterBar(ctx, control, hover: hover, at: CGPoint(x: (stage.midX - 180).rounded(), y: (stage.midY - 215).rounded()), stage: stage)
    control.menus.draw(in: ctx, control.state, clip: stage)
  }

  func pointerMoved(to point: CGPoint?) {
    control.pointerMoved(to: point)
    hover.hover(filterButton(control, at: point))
  }

  func press(at point: CGPoint) {
    if control.press(at: point) { return }
    if let id = filterButton(control, at: point), let action = InputMap.action(forHit: id) { control.apply(action) }
  }

  func key(_ event: KeyEvent) -> Bool { control.key(event) }
  func advance(dtMs: Double) -> Bool {
    let fading = hover.advance(dtMs: dtMs)
    return control.menus.advance(dtMs: dtMs) || fading
  }
  func tokensChanged() { control.menus.relayout() }
  func leave() { control.apply(.closeMenu) }
}

@MainActor
final class FilterChipStory: ComponentStory {
  let info = StoryInfo(id: "filterChip", name: "FilterChip", tier: .component,
                       description: "The filters on, each with its ×, and Clear all before them.", covers: ["FilterBar"])
  private let env: StoryEnvironment
  private let control: MenuControl
  private var hover = HoverFades()
  private var backdrop = StoryBackdrop.canvas

  init(_ env: StoryEnvironment) {
    self.env = env
    control = MenuControl(env)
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
  var paints: [Paint] {
    typealias P = AppTokens.Palette
    return [.color(P.ink), .color(P.clear), .strength(P.secondary), .strength(P.muted), .strength(P.hairline), .strength(P.group)]
  }
  var styles: [TextToken] { [AppTokens.Text.chip] }
  var motions: [MotionPreset] { [AppMotion.filterReshape, AppMotion.filterFade] }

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
    drawFilterBar(ctx, control, hover: hover, at: CGPoint(x: (stage.midX - width / 2).rounded(), y: (stage.midY - 16).rounded()), stage: stage)
    control.menus.draw(in: ctx, control.state, clip: stage)
  }

  func pointerMoved(to point: CGPoint?) {
    control.pointerMoved(to: point)
    hover.hover(filterButton(control, at: point))
  }

  func press(at point: CGPoint) {
    if control.press(at: point) { return }
    if let id = filterButton(control, at: point), let action = InputMap.action(forHit: id) { control.apply(action) }
  }

  func key(_ event: KeyEvent) -> Bool { control.key(event) }
  func advance(dtMs: Double) -> Bool {
    let fading = hover.advance(dtMs: dtMs)
    return control.menus.advance(dtMs: dtMs) || fading
  }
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

  init(_ env: StoryEnvironment) {
    self.env = env
    control = MenuControl(env)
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

  var tokens: [Token] { AppTokens.Menu.all }
  var paints: [Paint] { menuPaints }
  var styles: [TextToken] { [AppTokens.Text.menu] }
  var motions: [MotionPreset] { menuMotions }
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
                                                  hovered: control.state.menu != nil || pointer.map(row.contains) == true ? 0 : nil)).first ?? .zero
    control.places = Menus.Places(area: stage, rowButton: DocTableScene.menuButton(in: row))
    control.menus.draw(in: ctx, control.state, clip: stage)
  }

  func pointerMoved(to point: CGPoint?) { control.pointerMoved(to: point) }

  func press(at point: CGPoint) {
    if control.press(at: point) { return }
    if DocTableScene.menuButton(in: row).contains(point), let menu { control.apply(.toggleMenu(menu)) }
  }

  func key(_ event: KeyEvent) -> Bool { control.key(event) }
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
  private var hover = HoverFades()
  private var backdrop = StoryBackdrop.invoices

  init(_ env: StoryEnvironment) {
    self.env = env
    control = MenuControl(env)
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

  var tokens: [Token] { AppTokens.Commands.all + AppTokens.Menu.all }
  var paints: [Paint] { menuPaints }
  var styles: [TextToken] { [AppTokens.Text.menu, AppTokens.Text.menuDetail, AppTokens.Text.menuHeading] }
  var motions: [MotionPreset] { menuMotions }
  var note: String? { control.last }

  var textInput: StoryTextInput? {
    guard control.state.menu == .commands, let field = control.menus.field else { return nil }
    return StoryTextInput(id: HitID.commandField, rect: field.rect, layout: field.layout, state: control.state.commandQuery, multiline: false)
  }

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
    backdrop.draw(ctx, stage, env)
    typealias M = SelectionBarLayout
    let foot = min(stage.maxY, (stage.midY + 200).rounded())
    layout = bar.isDocked ? M(count: M.countText(bar.count), panel: CGRect(x: stage.minX, y: stage.minY, width: stage.width,
                                                                            height: foot - stage.minY), measurer: env.measurer) : nil
    control.places = Menus.Places(area: CGRect(x: stage.minX, y: stage.minY, width: stage.width, height: foot - stage.minY),
                                  bar: control.state.selected.isEmpty ? nil : layout)
    if let layout, !control.menus.coversSelectionBar {
      SelectionBarScene(layout: layout, count: bar.count, opacity: bar.opacity, offsetY: bar.offsetY, scale: bar.scale,
                        hover: hover, appearance: env.appearance).draw(in: ctx)
    }
    control.menus.draw(in: ctx, control.state, clip: stage) { layout, opacity in
      SelectionBarScene(layout: layout, count: bar.count, opacity: opacity, offsetY: 0, scale: 1, hover: hover,
                        appearance: env.appearance, isOnPalette: true).draw(in: ctx)
    }
  }

  private func button(at point: CGPoint?) -> String? {
    guard let layout, let point, control.state.menu == nil else { return nil }
    return [(HitID.selectionActions, layout.actions), (HitID.selectionAgent, layout.agent), (HitID.selectionClear, layout.clear)]
      .first { $0.1.contains(point) }?.0
  }

  func pointerMoved(to point: CGPoint?) {
    control.pointerMoved(to: point)
    hover.hover(button(at: point))
  }

  func press(at point: CGPoint) {
    if !control.press(at: point), let id = button(at: point), let action = InputMap.action(forHit: id) { control.apply(action) }
    refreshBar()
  }

  func key(_ event: KeyEvent) -> Bool {
    defer { refreshBar() }
    return control.key(event)
  }

  func scroll(by dy: CGFloat) -> Bool { control.state.menu == .commands && control.menus.scroll(by: dy) }
  func editText(_ mutate: (inout TextEditorState) -> Void) { control.editQuery(mutate) }
  func advance(dtMs: Double) -> Bool {
    var moving = hover.advance(dtMs: dtMs)
    moving = bar.advance(dtMs: dtMs) || moving
    return control.menus.advance(dtMs: dtMs) || moving
  }
  func tokensChanged() { control.menus.relayout() }
  func leave() { control.apply(.closeMenu) }
}
