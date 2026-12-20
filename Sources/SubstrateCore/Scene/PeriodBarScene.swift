import CoreGraphics
import ZeroKitCore

/// Draws the period bar (`period-bar.tsx`) from a read-only snapshot of state and motion.
struct PeriodBarScene {
  let layout: PageLayout
  let period: PeriodKind
  let labels: PeriodLabels
  let previousLabels: PeriodLabels
  let widths: PeriodBarWidths
  /// 0 → 1 across the label crossfade.
  let labelProgress: Float
  /// Opacity of the first pill and "to".
  let rangeAlpha: Float

  private typealias M = PeriodBarMetrics

  func draw(in ctx: RenderContext) {
    let bar = layout.periodBar
    let pillY = bar.minY + M.inset

    // Trigger group: the period's name and a chevron.
    let group = CGRect(x: bar.minX, y: bar.minY, width: widths.trigger, height: M.height)
    Chrome.tray(ctx, group)
    let triggerPill = CGRect(x: group.minX + M.inset, y: pillY, width: widths.triggerPill, height: M.pillHeight)
    Chrome.pill(ctx, triggerPill)
    crossfade(ctx, old: previousLabels.trigger, new: labels.trigger, in: triggerPill, centred: false)
    ctx.drawSymbol("chevron.down", centerXPt: Float(group.maxX - M.inset - M.chevronWidth / 2), centerYPt: Float(bar.midY),
                   pointSize: 10, role: .medium, color: Theme.mutedInk)
    Chrome.button(ctx, id: HitID.periodTrigger, rect: group, label: "Period: \(labels.trigger)")

    // Date tray: the first pill, "to", and the last pill pinned to the tray's right edge.
    let tray = CGRect(x: group.maxX + M.groupGap, y: bar.minY, width: widths.tray, height: M.height)
    Chrome.tray(ctx, tray)
    let firstPill = CGRect(x: tray.minX + M.inset, y: pillY, width: widths.first, height: M.pillHeight)
    if widths.first > 0.5 {
      Chrome.pill(ctx, firstPill, opacity: rangeAlpha)
      crossfade(ctx, old: previousLabels.first ?? "", new: labels.first ?? "", in: firstPill, opacity: rangeAlpha)
    }
    if widths.to > 0.5 {
      Chrome.label(ctx, "to", x: firstPill.maxX + M.toInset, in: firstPill, color: Theme.mutedInk, opacity: rangeAlpha)
    }
    let lastPill = CGRect(x: tray.maxX - M.inset - widths.last, y: pillY, width: widths.last, height: M.pillHeight)
    Chrome.pill(ctx, lastPill)
    crossfade(ctx, old: previousLabels.last, new: labels.last, in: lastPill)

    // Pager: previous and next period.
    let pager = CGRect(x: tray.maxX + M.groupGap, y: bar.minY, width: M.pagerWidth, height: M.height)
    Chrome.tray(ctx, pager)
    let previous = CGRect(x: pager.minX + M.inset, y: pillY, width: M.pagerButtonWidth, height: M.pillHeight)
    let next = previous.offsetBy(dx: M.pagerButtonWidth + M.pagerGap, dy: 0)
    // The web rounds the pager buttons' inner corners to 4 pt; ZeroKit has one radius per rect.
    Chrome.pill(ctx, previous)
    Chrome.pill(ctx, next)
    ctx.drawSymbol("chevron.left", centerXPt: Float(previous.midX), centerYPt: Float(previous.midY), pointSize: 11,
                   role: .medium, color: Theme.labelInk)
    ctx.drawSymbol("chevron.right", centerXPt: Float(next.midX), centerYPt: Float(next.midY), pointSize: 11,
                   role: .medium, color: Theme.labelInk)
    let unit = period.title.lowercased()
    Chrome.button(ctx, id: HitID.periodPrevious, rect: previous, label: "Previous \(unit)")
    Chrome.button(ctx, id: HitID.periodNext, rect: next, label: "Next \(unit)")

    // New invoice: a dark tray with a white plus.
    let newInvoice = layout.newInvoice
    ctx.addRect(newInvoice, radiusPt: Float(newInvoice.height / 2), fill: Theme.darkTray, fillBottom: Theme.darkTrayFoot,
                gradientAxis: 1)
    ctx.drawSymbol("plus", centerXPt: Float(newInvoice.midX), centerYPt: Float(newInvoice.midY), pointSize: 13,
                   role: .semibold, color: Theme.white)
    Chrome.button(ctx, id: HitID.newInvoice, rect: newInvoice, label: "New invoice")
  }

  /// The old text fades out while the new fades in. Date text is centred in its pill, as the web
  /// centres it in the sizer slot; the trigger's text sits at its left inset.
  private func crossfade(_ ctx: RenderContext, old: String, new: String, in pill: CGRect, centred: Bool = true,
                         opacity: Float = 1) {
    func draw(_ text: String, _ alpha: Float) {
      if centred {
        Chrome.centredLabel(ctx, text, in: pill, opacity: alpha)
      } else {
        Chrome.label(ctx, text, x: pill.minX + M.triggerTextInset, in: pill, opacity: alpha)
      }
    }
    if old == new || labelProgress >= 1 {
      draw(new, opacity)
    } else {
      draw(old, opacity * (1 - labelProgress))
      draw(new, opacity * labelProgress)
    }
  }
}
