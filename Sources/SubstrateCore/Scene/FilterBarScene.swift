import CoreGraphics
import ZeroKitCore

/// The toolbar's filter button (`.filter-button`), or the chips it turns into once a filter is on
/// (`.filter-chips`): Clear all, a chip for each filter with its ×, and + for another.
@MainActor
struct FilterBarScene {
  typealias T = AppTokens.FilterChip
  private typealias M = PeriodBarMetrics

  let bar: CGRect
  let motion: FilterBarMotion
  let hover: HoverFades
  let appearance: Appearance
  let layer: RenderLayer
  /// 0 … 1 as its menu covers the button that opened it.
  var covered: Float = 0
  var controls: PageControls?
  /// Buttons drawn as if the pointer were on them, for the stories.
  var held: Set<String> = []
  /// The filter menu's button. Open, the menu draws it as its first row.
  var menuButton: ((CGRect, String) -> Void)?

  private func lit(_ id: String) -> Float { held.contains(id) ? 1 : hover.progress(id) }

  /// The house the menu grows out of: the whole button, or the bar's end with +.
  static func menuOrigin(_ bar: CGRect, filtering: Bool) -> CGRect {
    let width = FilterBarMotion.addWidth + 2 * M.inset
    return filtering ? CGRect(x: bar.maxX - width, y: bar.minY, width: width, height: bar.height) : bar
  }

  /// The hit id of the bar's button at `point`, for the stories (the page reads its hit regions).
  static func button(at point: CGPoint, bar: CGRect, motion: FilterBarMotion) -> String? {
    guard bar.contains(point) else { return nil }
    if motion.statuses.isEmpty { return HitID.filter }
    let x = point.x - bar.minX
    if x < M.inset + T.clear.cg { return HitID.filterClear }
    if let chip = motion.chips.first(where: {
      !$0.isLeaving && ($0.offsetX...$0.offsetX + T.padding.cg + T.remove.cg).contains(x)
    }) { return HitID.filterRemove(chip.status) }
    return motion.statuses.count < Doc.Status.filterable.count && x > bar.width - M.inset - FilterBarMotion.addWidth ? HitID.filter : nil
  }

  func draw(in ctx: RenderContext) {
    Chrome.tray(ctx, bar, surface: appearance.buttons, glass: .filterTray, layer: layer)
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
    let face = CGRect(x: bar.minX + M.inset, y: bar.minY + M.pillTop, width: PageLayout.filterButtonWidth - 2 * M.inset, height: M.pillHeight)
    let iconLayer = Chrome.buttonFace(ctx, face, surface: appearance.buttons, glass: .filterButtons,
                                     opacity: opacity, layer: layer)
    ctx.draw(.filter, center: CGPoint(x: face.midX, y: face.midY), color: Theme.ink,
             opacity: AppTokens.Inks.menuButtonIcon.alpha(hover: lit(HitID.filter), by: AppTokens.FilterMenu.buttonHoverInk) * opacity * (1 - covered), layer: iconLayer)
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
    func face(_ chip: FilterBarMotion.Chip) -> CGRect {
      CGRect(x: bar.minX + chip.offsetX, y: bar.minY + M.pillTop, width: chip.width, height: M.pillHeight)
    }
    var content = layer
    switch appearance.buttons {
    case .glass:
      // Chips at rest share one piece of glass; one coming or going has its own opacity.
      let solid = motion.chips.filter { $0.opacity >= 1 }, fading = motion.chips.filter { $0.opacity < 1 }
      if !solid.isEmpty { Chrome.glassFaces(ctx, solid.map(face), surface: .filterButtons, onHouse: true, opacity: shown) }
      for chip in fading { Chrome.glassFaces(ctx, [face(chip)], surface: .filterButtons, onHouse: true, opacity: shown * chip.opacity) }
      content = .glassChrome
    case .web:
      for chip in motion.chips { Chrome.pill(ctx, face(chip), opacity: shown * chip.opacity, layer: layer) }
    }

    let midY = bar.midY
    let clear = CGRect(x: bar.minX + M.inset, y: bar.minY + M.pillTop, width: T.clear.cg, height: M.pillHeight)
    ctx.draw(.clearFilters, center: CGPoint(x: clear.midX, y: midY),
             color: Theme.mix(AppTokens.Inks.chipClear.color, red, hover.progress(HitID.filterClear)), opacity: shown, layer: content)

    let style = AppTokens.Text.chip.value
    for chip in motion.chips {
      let rect = face(chip), id = HitID.filterRemove(chip.status), opacity = shown * chip.opacity
      let remove = CGRect(x: rect.minX, y: rect.minY, width: T.padding.cg + T.remove.cg, height: rect.height)
      ctx.draw(.closeTiny, center: CGPoint(x: rect.minX + T.padding.cg + T.remove.cg / 2 + 0.5, y: midY), color: Theme.ink,
               opacity: opacity * AppTokens.Inks.chipRemove.alpha(hover: lit(id), by: T.removeHoverInk), layer: content)
      ctx.drawText(chip.status.filterLabel, xPt: Float(remove.maxX + T.labelInset.cg),
                   yPt: Float(style.top(centringCapsOn: midY, scale: CGFloat(ctx.scale))), role: style.role, sizePt: style.size,
                   color: AppTokens.Inks.chipName.color, opacity: opacity, layer: content, features: style.features)
      if !chip.isLeaving, !motion.statuses.isEmpty {
        Chrome.button(ctx, controls, id: id, rect: remove, label: "Remove \(chip.status.filterLabel) filter")
      }
    }

    guard !motion.statuses.isEmpty else { return }
    Chrome.button(ctx, controls, id: HitID.filterClear, rect: clear, label: "Clear all filters")
    let add = CGRect(x: bar.maxX - M.inset - FilterBarMotion.addWidth, y: bar.minY + M.pillTop, width: FilterBarMotion.addWidth, height: M.pillHeight)
    ctx.draw(.plus, center: CGPoint(x: add.midX, y: midY), color: Theme.ink,
             opacity: motion.addShown * shown * (1 - covered) * AppTokens.Inks.chipAdd.alpha(hover: lit(HitID.filter), by: T.addHoverInk), layer: content)
    if motion.statuses.count < Doc.Status.filterable.count {
      filter(ctx, add, "Add status filter")
    }
  }
}
