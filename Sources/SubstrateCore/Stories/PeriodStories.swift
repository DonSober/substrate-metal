import CoreGraphics
import SubstrateMotion
import ZeroKitCore

/// The period bar's state and motion for the stories that show it: the app's own `PageState`, so
/// presses and keys mean what they do on the page.
@MainActor
private final class PeriodControl {
  let env: StoryEnvironment
  private(set) var state: PageState
  private(set) var bar: PageMotion
  private var select: PeriodSelectMotion
  private var scene: PeriodSelectScene?

  init(_ env: StoryEnvironment) {
    self.env = env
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

  /// Draws the select with its trigger's top left at `origin`.
  func drawSelect(_ ctx: RenderContext, at origin: CGPoint, stage: CGRect) {
    let widths = bar.periodBarWidths
    let scene = PeriodSelectScene(
      origin: CGRect(origin: origin, size: CGSize(width: widths.trigger, height: PeriodBarMetrics.height)),
      closedPill: widths.triggerPill, motion: select, appearance: env.appearance)
    self.scene = scene
    if select.isAtRest { scene.drawAtRest(in: ctx) } else { scene.drawFloating(in: ctx, clip: stage) }
  }

  func pointerMoved(to point: CGPoint?) {
    guard state.isPeriodMenuOpen else { return }
    // Between rows the highlight stays; off the list it goes back to the unit.
    let kind = point.flatMap { scene?.kind(at: $0) } ?? state.period
    if kind != state.periodHighlight { apply(.highlightPeriod(kind)) }
  }

  /// Returns whether the select took the press.
  func press(at point: CGPoint) -> Bool {
    guard let scene, scene.shell.contains(point) else {
      guard state.isPeriodMenuOpen else { return false }
      apply(.closePeriodMenu)
      return true
    }
    if let kind = scene.kind(at: point), kind != state.period {
      apply(.choosePeriod(kind))
    } else {
      apply(.togglePeriodMenu)
    }
    return true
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

  init(_ env: StoryEnvironment) {
    self.env = env
    control = PeriodControl(env)
  }

  var controls: [StoryControl] { [control.unit, control.open, StoryBackdrop.control(backdrop)] }
  var tokens: [Token] { AppTokens.PeriodSelect.all }
  var paints: [Paint] {
    typealias P = AppTokens.Palette
    return [
      .color(P.ink), .strength(P.label),
    ]
  }
  var styles: [TextToken] { [AppTokens.Text.bar] }
  var motions: [MotionPreset] {
    [AppMotion.selectMorph, AppMotion.selectFollow, AppMotion.selectRowIn, AppMotion.selectInk, AppMotion.selectIcon,
     AppMotion.reshape]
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
  func press(at point: CGPoint) { _ = control.press(at: point) }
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

  init(_ env: StoryEnvironment) {
    self.env = env
    control = PeriodControl(env)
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
  var paints: [Paint] {
    typealias P = AppTokens.Palette
    return [
      .color(P.ink), .strength(P.label), .strength(P.muted), .strength(P.hairline), .strength(P.group),
    ]
  }
  var styles: [TextToken] { [AppTokens.Text.bar] }
  var motions: [MotionPreset] { [AppMotion.reshape, AppMotion.barLabels, AppMotion.barRange, AppMotion.selectMorph] }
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

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    let w = min(width, stage.width), h = PeriodBarMetrics.height
    bar = CGRect(x: (stage.midX - w / 2).rounded(), y: (stage.midY - h / 2).rounded(), width: w, height: h)
    PeriodBarScene(bar: bar, newInvoice: PageLayout.newInvoice(in: bar), period: control.state.period,
                   labels: control.state.labels, previousLabels: control.bar.previousLabels,
                   widths: control.bar.periodBarWidths, labelProgress: control.bar.labelProgress,
                   rangeAlpha: control.bar.rangeAlpha, appearance: env.appearance).draw(in: ctx)
    control.drawSelect(ctx, at: bar.origin, stage: stage)
  }

  func pointerMoved(to point: CGPoint?) { control.pointerMoved(to: point) }

  func press(at point: CGPoint) {
    pressedNew = false
    if control.press(at: point) { return }
    let pager = PeriodBarScene.pager(in: bar, widths: control.bar.periodBarWidths)
    if pager.previous.contains(point) {
      control.apply(.stepPeriod(-1))
    } else if pager.next.contains(point) {
      control.apply(.stepPeriod(1))
    } else {
      pressedNew = PageLayout.newInvoice(in: bar).contains(point)
    }
  }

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
  private var toggle: CGRect = .zero

  init(_ env: StoryEnvironment) {
    self.env = env
    let state = PageState(today: env.days.today)
    motion = PageMotion(labels: state.labels, widths: PeriodBarWidths(trigger: 0, tray: 0, first: 0, to: 0, last: 0),
                        layout: mode)
  }

  var controls: [StoryControl] {
    [.choice("layout", "Layout", ["List", "Grid", "Timeline"], mode.rawValue, showsLabel: false, help: "The layout picked.")]
  }

  var tokens: [Token] { AppTokens.LayoutToggle.all }
  var paints: [Paint] {
    typealias P = AppTokens.Palette
    return [
      .color(P.ink), .strength(P.hairline), .strength(P.group),
    ]
  }
  var motions: [MotionPreset] { [AppMotion.layoutToggle] }

  func set(_ key: String, to value: Double) {
    guard key == "layout", let next = LayoutMode(rawValue: Int(value)), next != mode else { return }
    mode = next
    motion.moveLayoutIndicator(to: next)
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    let w = PageLayout.viewToggleWidth, h = PageLayout.controlHeight
    toggle = CGRect(x: (stage.midX - w / 2).rounded(), y: (stage.midY - h / 2).rounded(), width: w, height: h)
    ToolbarScene.drawViewToggle(ctx, in: toggle, selected: mode, indicatorPosition: motion.layoutIndicatorPosition,
                                appearance: env.appearance, layer: ToolbarScene.layer)
  }

  func press(at point: CGPoint) {
    guard toggle.contains(point) else { return }
    let i = Int(((point.x - toggle.minX - PeriodBarMetrics.inset) / ToolbarScene.toggleItemWidth).rounded(.down))
    set("layout", to: Double(min(max(0, i), LayoutMode.allCases.count - 1)))
  }

  func advance(dtMs: Double) -> Bool { motion.advance(dtMs: dtMs) }
}
