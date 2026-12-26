import CoreGraphics
import ZeroKitMotion
import ZeroKitCore
import ZeroKitStyle

/// The period bar's state and motion for the stories that show it: the app's own `PageState`, so
/// presses and keys mean what they do on the page.
@MainActor
private final class PeriodControl {
  let env: StoryEnvironment
  private(set) var state: PageState
  private(set) var bar: PageMotion
  private var select: PeriodSelectMotion
  private var scene: PeriodSelectScene?

  private let story: String

  init(_ env: StoryEnvironment, story: String) {
    self.env = env
    self.story = story
    state = PageState(today: env.days.today)
    bar = PageMotion(labels: state.labels, widths: Self.resting(state, env), layout: state.layout)
    select = PeriodSelectMotion(selected: state.period.index, count: PeriodKind.allCases.count)
  }

  private static func resting(_ state: PageState, _ env: StoryEnvironment) -> PeriodBarWidths {
    PeriodBarWidths.resting(for: state.labels, kind: state.period, measurer: env.measurer)
  }

  func apply(_ action: Action) {
    let old = state.labels
    let changes = state.apply(action)
    let reduce = env.reduceMotion()
    if changes.contains(.period) {
      bar.reshape(from: old, to: state.labels, resting: Self.resting(state, env))
      if reduce { bar.snapWidths(to: Self.resting(state, env)) }
    }
    select.update(open: state.isPeriodMenuOpen, selected: state.period.index, highlighted: state.periodHighlight.index,
                  shift: 0, reduceMotion: reduce)
  }

  func setOpen(_ open: Bool) {
    if open != state.isPeriodMenuOpen { apply(.togglePeriodMenu) }
  }

  private(set) lazy var selectControls: PageControls = {
    let controls = env.pageControls(story) { _ in }
    controls.periodAction = { [unowned self] in apply($0) }
    return controls
  }()

  /// Draws the select with its trigger's top left at `origin`.
  func drawSelect(_ ctx: RenderContext, at origin: CGPoint, stage: CGRect) {
    selectControls.syncPeriod(state.period, open: state.isPeriodMenuOpen)
    let scene = PeriodSelectScene(at: origin, width: bar.periodBarWidths[.unit], motion: select, appearance: env.appearance,
                                  controls: selectControls)
    self.scene = scene
    if select.isAtRest { scene.drawAtRest(in: ctx) } else { scene.drawFloating(in: ctx, clip: stage) }
  }

  func pointerMoved(to point: CGPoint?) {
    guard state.isPeriodMenuOpen else { return }
    // Between rows the highlight stays; off the list it goes back to the unit.
    let kind = point.flatMap { scene?.kind(at: $0) } ?? state.period
    if kind != state.periodHighlight { apply(.highlightPeriod(kind)) }
  }

  func key(_ event: KeyEvent) -> Bool {
    guard let action = InputMap.action(forKey: event, in: state) else { return false }
    apply(action)
    return true
  }

  func advance(dtMs: Double) -> Bool {
    let moving = bar.advance(dtMs: dtMs)
    return select.advance(dtMs: dtMs) || moving
  }

  func relayout() {
    bar.snapWidths(to: Self.resting(state, env))
    select.relayout(shift: 0)
  }

  var unit: StoryControl {
    .choice("unit", "Unit", PeriodKind.allCases.map(\.title), state.period.index, showsLabel: false, help: "The unit picked.")
  }

  private func pick(_ kind: PeriodKind, at ms: Double) -> DemoStep {
    DemoStep(ms) { [unowned self] in apply(.choosePeriod(kind)) }
  }

  /// The list opening, the highlight moving down it, a unit picked.
  func demo(_ transition: String) -> [DemoStep] {
    let start = [DemoStep(0) { [unowned self] in setOpen(false) }, pick(.week, at: 0)]
    let open = DemoStep(350) { [unowned self] in setOpen(true) }
    switch transition {
    case AppMotion.selectFollow.name, AppMotion.selectInk.name:
      let walk: [DemoStep] = [PeriodKind.month, .quarter, .year, .week].enumerated().map { n, kind in
        DemoStep(900 + Double(n) * 450) { [unowned self] in apply(.highlightPeriod(kind)) }
      }
      return start + [open] + walk + [DemoStep(2900) { [unowned self] in setOpen(false) }]
    case AppMotion.reshape.name, AppMotion.barLabels.name, AppMotion.barRange.name:
      return start + [pick(.year, at: 400), pick(.week, at: 1300), pick(.month, at: 2200)]
    default:
      return start + [open, pick(.quarter, at: 1400)]
    }
  }

  var open: StoryControl {
    .toggle("open", "Open", state.isPeriodMenuOpen, help: "Opens or closes the list, as a press on the trigger does.")
  }
}

@MainActor
final class PeriodSelectStory: ComponentStory {
  let info = StoryInfo(id: "periodSelect", name: "PeriodSelect", tier: .component,
                       description: "The period bar's trigger, opening into the list of units. Arrow keys, Return and Escape work.")
  private let env: StoryEnvironment
  private let control: PeriodControl
  private var backdrop = StoryBackdrop.invoices
  let swaps = Swaps(glass: [.tray, .pill, .periodList])

  init(_ env: StoryEnvironment) {
    self.env = env
    control = PeriodControl(env, story: info.id)
  }

  var controls: [StoryControl] { [control.unit, control.open, StoryBackdrop.control(backdrop)] }
  var tokens: [Token] { AppTokens.PeriodSelect.all + [AppTokens.Motion.distance, AppTokens.Motion.stagger] }
  let states = [AppTokens.States.periodRow]
  var parts: [String] { ["tray"] }
  var stateSources: [ControlStates] { [control.selectControls.states] }
  func prepare(for style: StateStyle) { control.setOpen(true) }
  var colors: [ColorRole] {
    [.action.text.primary, .action.text.primary.hover, .action.icon.secondary]
  }
  var styles: [TextToken] { [AppTokens.Text.body] }
  var motions: [MotionPreset] {
    [AppMotion.selectMorph, AppMotion.selectFollow, AppMotion.selectRowIn, AppMotion.selectInk, AppMotion.selectIcon,
     AppMotion.reshape, AppMotion.hoverFade, AppMotion.pressFade]
  }
  func demo(_ transition: String) -> [DemoStep] {
    if let fades = fadeDemo(transition, [HitID.periodTrigger], { [unowned self] in control.selectControls }) {
      return [DemoStep(0) { [unowned self] in control.setOpen(false) }] + fades
    }
    return control.demo(transition)
  }

  func set(_ key: String, to value: Double) {
    switch key {
    case "unit": control.apply(.choosePeriod(PeriodKind.allCases[Int(value)]))
    case "open": control.setOpen(value == 1)
    case "behind": backdrop = StoryBackdrop(rawValue: Int(value)) ?? .canvas
    default: break
    }
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    backdrop.draw(ctx, stage, env)
    control.drawSelect(ctx, at: CGPoint(x: (stage.midX - PeriodSelectMetrics.openWidth / 2).rounded(),
                                        y: (stage.midY - PeriodBarMetrics.height / 2).rounded()), stage: stage)
  }

  func pointerMoved(to point: CGPoint?) { control.pointerMoved(to: point) }
  func key(_ event: KeyEvent) -> Bool { control.key(event) }
  func advance(dtMs: Double) -> Bool { control.advance(dtMs: dtMs) }
  func tokensChanged() { control.relayout() }
  func leave() { control.setOpen(false) }
}

@MainActor
final class PeriodBarStory: ComponentStory {
  let info = StoryInfo(id: "periodBar", name: "PeriodBar", tier: .component,
                       description: "The unit, its dates, the pager and New invoice. W, M, Q and Y pick a unit.")
  private let env: StoryEnvironment
  private let control: PeriodControl
  private var width: CGFloat = 560
  private var bar: CGRect = .zero
  private var pressedNew = false
  private lazy var buttons = env.pageControls(info.id) { [unowned self] id in
    pressedNew = id == HitID.newInvoice
    if let action = InputMap.action(forHit: id), !pressedNew { control.apply(action) }
  }
  let swaps = Swaps(glass: [.tray, .pill, .periodList])

  init(_ env: StoryEnvironment) {
    self.env = env
    control = PeriodControl(env, story: info.id)
  }

  var controls: [StoryControl] {
    [
      control.unit,
      control.open,
      .slider("width", "Width", Double(width), 420...800, step: 4,
              help: "The bar's width here. On the page it's as wide as the list.") { "\(Int($0)) pt" },
      .button("previous", "Previous", help: "Goes to the period before."),
      .button("next", "Next", help: "Goes to the next period."),
    ]
  }

  var tokens: [Token] { AppTokens.PeriodBar.all }
  let states = [AppTokens.States.newInvoice]
  var stateSources: [ControlStates] { [buttons.states] }
  var parts: [String] { ["tray", "periodSelect"] }
  var colors: [ColorRole] {
    [.action.text.primary, .action.text.tertiary, .action.icon.primary, .action.background.inverse, .action.icon.inverse]
  }
  var styles: [TextToken] { [AppTokens.Text.body] }
  var motions: [MotionPreset] { [AppMotion.reshape, AppMotion.barLabels, AppMotion.barRange, AppMotion.selectMorph, AppMotion.hoverFade, AppMotion.pressFade] }
  func demo(_ transition: String) -> [DemoStep] {
    fadeDemo(transition, [HitID.periodPrevious, HitID.periodNext, HitID.newInvoice], { [unowned self] in buttons })
      ?? control.demo(transition)
  }
  var note: String? { pressedNew ? "Pressed New invoice" : nil }

  func set(_ key: String, to value: Double) {
    pressedNew = false
    switch key {
    case "unit": control.apply(.choosePeriod(PeriodKind.allCases[Int(value)]))
    case "open": control.setOpen(value == 1)
    case "width": width = CGFloat(value)
    case "previous": control.apply(.stepPeriod(-1))
    case "next": control.apply(.stepPeriod(1))
    default: break
    }
  }

  func contentBounds(in stage: CGRect) -> CGRect? {
    let w = min(width, stage.width), h = PeriodBarMetrics.height
    return CGRect(x: stage.midX - w / 2, y: stage.midY - h / 2, width: w, height: h)
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    let w = min(width, stage.width), h = PeriodBarMetrics.height
    bar = CGRect(x: (stage.midX - w / 2).rounded(), y: (stage.midY - h / 2).rounded(), width: w, height: h)
    var scene = PeriodBarScene(bar: bar, newInvoice: PageLayout.newInvoice(in: bar), period: control.state.period,
                   labels: control.state.labels, previousLabels: control.bar.previousLabels,
                   widths: control.bar.periodBarWidths, labelProgress: control.bar.labelProgress,
                   rangeAlpha: control.bar.rangeAlpha, appearance: env.appearance)
    scene.controls = buttons
    scene.draw(in: ctx)
    control.drawSelect(ctx, at: bar.origin, stage: stage)
  }

  func pointerMoved(to point: CGPoint?) { control.pointerMoved(to: point) }

  func key(_ event: KeyEvent) -> Bool { control.key(event) }
  func advance(dtMs: Double) -> Bool { control.advance(dtMs: dtMs) }
  func tokensChanged() { control.relayout() }
  func leave() { control.setOpen(false) }
}

@MainActor
final class LayoutToggleStory: ComponentStory {
  let info = StoryInfo(id: "layoutToggle", name: "LayoutToggle", tier: .component,
                       description: "Picks the list, grid or timeline.")
  private let env: StoryEnvironment
  private var mode = LayoutMode.list
  private var motion: PageMotion
  private lazy var buttons = env.pageControls(info.id) { [unowned self] id in
    if let mode = LayoutMode.allCases.first(where: { HitID.layout($0) == id }) { set("layout", to: Double(mode.rawValue)) }
  }
  let swaps = Swaps(glass: [.tray, .pill])

  init(_ env: StoryEnvironment) {
    self.env = env
    let state = PageState(today: env.days.today)
    motion = PageMotion(labels: state.labels, widths: PeriodBarWidths(),
                        layout: mode)
  }

  var controls: [StoryControl] {
    [.choice("layout", "Layout", ["List", "Grid", "Timeline"], mode.rawValue, showsLabel: false, help: "The layout picked.")]
  }

  var parts: [String] { ["tray"] }
  var colors: [ColorRole] {
    [.action.icon.primary, .action.icon.tertiary]
  }
  var motions: [MotionPreset] { [AppMotion.layoutToggle, AppMotion.hoverFade, AppMotion.pressFade] }
  func demo(_ transition: String) -> [DemoStep] {
    if let fades = fadeDemo(transition, LayoutMode.allCases.map(HitID.layout), { [unowned self] in buttons }) { return fades }
    return [(0.0, 0), (350, 2), (1100, 1), (1850, 0)].map { at, mode in
      DemoStep(at) { [unowned self] in set("layout", to: Double(mode)) }
    }
  }

  func set(_ key: String, to value: Double) {
    guard key == "layout", let next = LayoutMode(rawValue: Int(value)), next != mode else { return }
    mode = next
    motion.moveLayoutIndicator(to: next)
  }

  func contentBounds(in stage: CGRect) -> CGRect? {
    let w = PageLayout.viewToggleWidth, h = PageLayout.controlHeight
    return CGRect(x: stage.midX - w / 2, y: stage.midY - h / 2, width: w, height: h)
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    let w = PageLayout.viewToggleWidth, h = PageLayout.controlHeight
    let toggle = CGRect(x: (stage.midX - w / 2).rounded(), y: (stage.midY - h / 2).rounded(), width: w, height: h)
    ToolbarScene.drawViewToggle(ctx, in: toggle, selected: mode, indicatorPosition: motion.layoutIndicatorPosition,
                                appearance: env.appearance, layer: ToolbarScene.layer, controls: buttons)
  }

  func advance(dtMs: Double) -> Bool { motion.advance(dtMs: dtMs) }
}

@MainActor
final class RailStory: ComponentStory {
  let info = StoryInfo(id: "rail", name: "Rail", tier: .component,
                       description: "The app's sections down the window's edge. Click one, or Tab to it and use the arrow keys.",
                       covers: ["Shell"])
  private let env: StoryEnvironment
  private var section = NavItem.invoices
  private lazy var buttons = env.pageControls(info.id) { [unowned self] id in
    if let item = NavItem.allCases.first(where: { HitID.nav($0) == id }) { section = item }
  }

  init(_ env: StoryEnvironment) { self.env = env }

  var controls: [StoryControl] {
    [.slider("section", "Section", Double(section.rawValue), 0...Double(NavItem.allCases.count - 1), help: "The section you're in.") {
      NavItem(rawValue: Int($0))?.label ?? ""
    }]
  }

  var tokens: [Token] { [AppTokens.Page.railRadius, AppTokens.Size.focusRing, AppTokens.Motion.pressScale] }
  let states = [AppTokens.States.rail]
  var stateSources: [ControlStates] { [buttons.states] }
  var colors: [ColorRole] {
    [.navigation.icon.primary, .navigation.icon.secondary, .navigation.background.base.selected, .navigation.border.soft,
     .action.border.focused]
  }
  var motions: [MotionPreset] { [AppMotion.hoverFade, AppMotion.pressFade] }
  func demo(_ transition: String) -> [DemoStep] {
    fadeDemo(transition, [HitID.nav(.home), HitID.nav(.inbox), HitID.nav(.clients)], { [unowned self] in buttons }) ?? []
  }

  func set(_ key: String, to value: Double) {
    if key == "section", let item = NavItem(rawValue: Int(value)) { section = item }
  }

  private func frame(_ item: NavItem, in stage: CGRect) -> CGRect {
    let size = PageLayout.railItemSize, step = size + PageLayout.railItemGap
    let top = (stage.midY - (step * CGFloat(NavItem.allCases.count) - PageLayout.railItemGap) / 2).rounded()
    return CGRect(x: (stage.midX - size / 2).rounded(), y: top + CGFloat(item.rawValue) * step, width: size, height: size)
  }

  func contentBounds(in stage: CGRect) -> CGRect? {
    NavItem.allCases.map { frame($0, in: stage) }.reduce(CGRect.null) { $0.union($1) }
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    ShellScene.rail(ctx, NavItem.allCases.map { (item: $0, frame: frame($0, in: stage)) }, active: section, buttons)
  }
}
