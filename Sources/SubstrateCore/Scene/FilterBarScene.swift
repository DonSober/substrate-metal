import CoreGraphics
import ZeroKitCore
import ZeroKitUIAdapter

/// The toolbar's filter button (`.filter-button`), or the chips it turns into once a filter is on
/// (`.filter-chips`): Clear all, a chip for each filter with its ×, and + for another.
@MainActor
struct FilterBarScene {
  typealias T = AppTokens.FilterChip
  private typealias M = PeriodBarMetrics

  let bar: CGRect
  let motion: FilterBarMotion
  let appearance: Appearance
  let layer: RenderLayer
  /// 0 … 1 as its menu covers the button that opened it.
  var covered: Float = 0
  var controls: PageControls?
  /// The filter menu's button. Open, the menu draws it as its first row.
  var menuButton: ((CGRect, String) -> Void)?

  // MARK: What's in it

  nonisolated static var button: Tray { Tray([.pill(.filter, id: HitID.filter)]) }

  /// The chips at rest: Clear all, the chips and +.
  nonisolated static func chips(_ statuses: [Doc.Status], hasAdd: Bool, _ measurer: TextMeasuring) -> Tray {
    Tray([clear, .group(statuses.map { chip($0, measurer) })] + (hasAdd ? [add] : []))
  }

  nonisolated private static var clear: Box<Element> {
    .slot(id: HitID.filterClear, style: AppTokens.States.chipClear) { pen in
      pen.ctx.draw(.clearFilters, center: CGPoint(x: pen.frame.midX, y: pen.frame.midY),
                   color: Theme.mix(Theme.ink(pen.look.ink), AppTokens.Palette.clear.value, pen.look.tint), opacity: pen.opacity, layer: pen.layer)
    }
  }

  nonisolated private static var add: Box<Element> { .slot(id: HitID.filter, style: AppTokens.States.quiet) { $0.icon(.plus) } }

  /// A pill of its own kind: a × you can press, then the filter's name.
  nonisolated private static func chip(_ status: Doc.Status, _ measurer: TextMeasuring) -> Box<Element> {
    let style = AppTokens.Text.chip.value, name = status.filterLabel
    let remove = Element(id: HitID.filterRemove(status), style: AppTokens.States.chipRemove) { pen in
      pen.ctx.draw(.closeTiny, center: CGPoint(x: pen.frame.maxX - T.remove.cg / 2 + 0.5, y: pen.frame.midY), color: Theme.ink,
                   opacity: pen.look.ink * pen.opacity, layer: pen.layer)
    }
    let label = Element { pen in
      pen.text(name, style, x: pen.frame.minX + T.labelInset.cg, ink: AppTokens.Inks.chipName.alpha)
    }
    return Box(.row, [
      // The × reaches the pill's end, so there's more of it to press.
      Box(remove, size: CGSize(width: T.remove.cg, height: 0)).padding(leading: T.padding.cg).sized(height: .fill),
      Box(label, size: CGSize(width: snapWidth(style.width(name, measurer)), height: 0)).padding(x: T.labelInset.cg).sized(height: .fill),
    ], in: Element(id: chipID(status), isRaised: true)).padding(trailing: T.padding.cg).sized(height: .fixed(M.pillHeight))
  }

  nonisolated static func chipID(_ status: Doc.Status) -> String { "\(HitID.filterRemove(status)).chip" }

  /// The house the menu grows out of: the whole button, or the bar's end with +.
  static func menuOrigin(_ bar: CGRect, filtering: Bool) -> CGRect {
    let width = Tray([add]).size.width
    return filtering ? CGRect(x: bar.maxX - width, y: bar.minY, width: width, height: bar.height) : bar
  }

  // MARK: Drawing

  func draw(in ctx: RenderContext) {
    Tray.Kind.standard.house(ctx, bar, appearance.buttons.finish, layer: layer)
    let chips = motion.chipsShown
    if chips < 1 { drawButton(ctx, opacity: 1 - chips) }
    guard chips > 0 else {
      // A status was just picked and its chip isn't showing yet. The menu's button stays, so the
      // closing menu has it to give focus back to.
      if menuButton != nil, !motion.statuses.isEmpty, motion.statuses.count < Doc.Status.filterable.count {
        filter(ctx, Self.menuOrigin(bar, filtering: true), "Add status filter")
      }
      return
    }
    ctx.withClip(bar) { drawChips(ctx, shown: chips) }
  }

  private func drawButton(_ ctx: RenderContext, opacity: Float) {
    let tray = Self.button
    var placed = tray.place(in: CGRect(origin: bar.origin, size: tray.size))
    // The menu opening over it draws its icon.
    for i in placed.indices { placed[i].element.shown = 1 - covered }
    Tray.draw(ctx, placed, kind: .standard, appearance.buttons.finish, opacity: opacity, layer: layer, controls: controls)
    if motion.statuses.isEmpty { filter(ctx, bar, "Filter by status") }
  }

  private func filter(_ ctx: RenderContext, _ rect: CGRect, _ label: String) {
    if let menuButton { return menuButton(rect, label) }
    Chrome.button(ctx, controls, id: HitID.filter, rect: rect, label: label)
  }

  private func drawChips(_ ctx: RenderContext, shown: Float) {
    let red = AppTokens.Palette.clear.value
    // The web lays a red gradient over the bar's left half with an overlay blend; this is that
    // blend's result over the canvas, as a plain wash.
    let wash = Float(T.wash.value)
    if wash > 0 {
      ctx.addRect(CGRect(x: bar.minX, y: bar.minY, width: bar.width / 2, height: bar.height), radiusPt: Float(min(M.trayRadius, bar.height / 2)),
                  fill: SIMD4(red.x, red.y, red.z, wash), fillBottom: SIMD4(red.x, red.y, red.z, 0), gradientAxis: 1,
                  opacity: shown, layer: layer)
    }
    // Clear all and + keep to the bar's ends as it changes width; the chips are on their way between them.
    let isOn = !motion.statuses.isEmpty
    let ends = Tray([Self.clear.with { $0.label = isOn ? "Clear all filters" : nil }, .space,
                     Self.add.with { $0.shown = motion.addShown * (1 - covered) }]).place(in: bar)
    let chips = motion.chips.flatMap { chip in
      let frame = CGRect(x: bar.minX + chip.offsetX, y: bar.minY + M.pillTop, width: chip.width, height: M.pillHeight)
      return Self.chip(chip.status, ctx.atlas).placed(in: frame).map { placed in
        var placed = placed
        placed.element.opacity = chip.opacity
        if placed.element.id == HitID.filterRemove(chip.status), isOn, !chip.isLeaving {
          placed.element.label = "Remove \(chip.status.filterLabel) filter"
        }
        return placed
      }
    }
    Tray.draw(ctx, chips + ends, kind: .standard, appearance.buttons.finish, opacity: shown, layer: layer, controls: controls)
    if isOn, motion.statuses.count < Doc.Status.filterable.count { filter(ctx, ends.frame(HitID.filter), "Add status filter") }
  }
}
