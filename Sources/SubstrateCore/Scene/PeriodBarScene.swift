import CoreGraphics
import ZeroKitCore

/// Draws the period bar (`period-bar.tsx`) from a read-only snapshot of state and motion.
@MainActor
struct PeriodBarScene {
  let bar: CGRect
  let newInvoice: CGRect
  let period: PeriodKind
  let labels: PeriodLabels
  let previousLabels: PeriodLabels
  let widths: PeriodBarWidths
  /// 0 → 1 across the label crossfade.
  let labelProgress: Float
  /// Opacity of the first pill and "to".
  let rangeAlpha: Float
  let appearance: Appearance
  var controls: PageControls?

  private typealias M = PeriodBarMetrics

  /// The pager's tray and its two buttons.
  static func pager(in bar: CGRect, widths: PeriodBarWidths) -> (tray: CGRect, previous: CGRect, next: CGRect) {
    let x = bar.minX + widths.trigger + M.groupGap + widths.tray + M.groupGap
    let tray = CGRect(x: x, y: bar.minY, width: M.pagerWidth, height: M.height)
    let previous = CGRect(x: tray.minX + M.inset, y: bar.minY + M.pillTop, width: M.pagerButtonWidth, height: M.pillHeight)
    return (tray, previous, previous.offsetBy(dx: M.pagerButtonWidth + M.pagerGap, dy: 0))
  }

  func draw(in ctx: RenderContext) {
    let pillY = bar.minY + M.pillTop

    // The trigger group is the period select (`PeriodSelectScene`); the bar leaves its room.
    let group = CGRect(x: bar.minX, y: bar.minY, width: widths.trigger, height: M.height)

    // Date tray: the first pill, "to", and the last pill pinned to the tray's right edge.
    let tray = CGRect(x: group.maxX + M.groupGap, y: bar.minY, width: widths.tray, height: M.height)
    let trayLayer = Chrome.tray(ctx, tray, surface: appearance.buttons, glass: .dateTray)
    let firstPill = CGRect(x: tray.minX + M.inset, y: pillY, width: widths.first, height: M.pillHeight)
    if widths.first > 0.5 {
      let layer = datePill(ctx, firstPill, opacity: rangeAlpha)
      crossfade(ctx, old: previousLabels.first ?? "", new: labels.first ?? "", in: firstPill, opacity: rangeAlpha,
                layer: layer)
    }
    if widths.to > 0.5 {
      Chrome.label(ctx, "to", x: firstPill.maxX + M.toInset, in: firstPill, color: AppTokens.Inks.periodTo.color, opacity: rangeAlpha,
                   layer: trayLayer)
    }
    let lastPill = CGRect(x: tray.maxX - M.inset - widths.last, y: pillY, width: widths.last, height: M.pillHeight)
    let lastLayer = datePill(ctx, lastPill)
    crossfade(ctx, old: previousLabels.last, new: labels.last, in: lastPill, layer: lastLayer)

    // Pager: previous and next period.
    let (pager, previous, next) = Self.pager(in: bar, widths: widths)
    Chrome.tray(ctx, pager, surface: appearance.buttons, glass: .pagerTray)
    // The web rounds the pager buttons' inner corners to 4 pt; ZeroKit has one radius per rect.
    // On glass the two are one field, so they can flow together.
    let pagerLayer: RenderLayer
    switch appearance.buttons {
    case .glass:
      pagerLayer = Chrome.glassFaces(ctx, [previous, next], surface: .pagerButtons, onHouse: true)
    case .web:
      pagerLayer = Chrome.buttonFace(ctx, previous, surface: .web, glass: .pagerButtons)
      Chrome.buttonFace(ctx, next, surface: .web, glass: .pagerButtons)
    }
    // `.pager-button svg`: ink at 80%.
    ctx.draw(.chevronLeft, center: CGPoint(x: previous.midX, y: previous.midY), color: Theme.ink, opacity: AppTokens.Inks.periodArrows.alpha,
             layer: pagerLayer)
    ctx.draw(.chevronRight, center: CGPoint(x: next.midX, y: next.midY), color: Theme.ink, opacity: AppTokens.Inks.periodArrows.alpha,
             layer: pagerLayer)
    let unit = period.title.lowercased()
    Chrome.button(ctx, controls, id: HitID.periodPrevious, rect: previous, label: "Previous \(unit)")
    Chrome.button(ctx, controls, id: HitID.periodNext, rect: next, label: "Next \(unit)")

    // New invoice: a dark tray, shaded toward its foot, holding a faintly lit pill with a white plus.
    ctx.addRect(newInvoice, radiusPt: Float(min(M.trayRadius, newInvoice.height / 2)), fill: Theme.darkTray, fillBottom: Theme.darkTrayFoot,
                gradientAxis: 0)
    let face = newInvoice.insetBy(dx: 2, dy: 2) // `.new-invoice` padding 2 px; `.new-invoice-face` 36 × 26
    ctx.addRect(face, radiusPt: Float(max(0, min(M.trayRadius - 2, face.height / 2))), fill: Theme.newInvoiceFace)
    ctx.draw(.newInvoice, center: CGPoint(x: face.midX, y: face.midY), color: Theme.white)
    Chrome.button(ctx, controls, id: HitID.newInvoice, rect: newInvoice, label: "New invoice")
  }

  /// A date's face, in glass as the unit's and the pager's are: each will open a date picker. Returns
  /// the layer its label goes on.
  private func datePill(_ ctx: RenderContext, _ rect: CGRect, opacity: Float = 1) -> RenderLayer {
    switch appearance.buttons {
    case .glass: return Chrome.glassFaces(ctx, [rect], surface: .dateButtons, onHouse: true, opacity: opacity)
    case .web:
      Chrome.pill(ctx, rect, opacity: opacity)
      return .baseChrome
    }
  }

  /// The old text fades out while the new fades in, centred in its pill as the web centres it in
  /// the sizer slot.
  private func crossfade(_ ctx: RenderContext, old: String, new: String, in pill: CGRect, opacity: Float = 1,
                         layer: RenderLayer) {
    func draw(_ text: String, _ alpha: Float) {
      Chrome.centredLabel(ctx, text, in: pill, color: AppTokens.Inks.periodDates.color, opacity: alpha, layer: layer)
    }
    if old == new || labelProgress >= 1 {
      draw(new, opacity)
    } else {
      draw(old, opacity * (1 - labelProgress))
      draw(new, opacity * labelProgress)
    }
  }
}
