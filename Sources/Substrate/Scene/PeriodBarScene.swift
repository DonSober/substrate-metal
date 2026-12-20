import CoreGraphics
import ZeroKitCore

/// Draws the period bar (`period-bar.tsx`, `styles.css` `.period-bar`) at its web coordinates.
extension SubstrateController {
  /// `drawText` places the top of the line at `yPt`; this centres 13 pt text on the pill's midline.
  private var textBaselineOffset: Float { -8 }

  func drawPeriodBar(_ ctx: RenderContext) {
    let v = springs.current
    let shownLabels = labels
    let y = Layout.periodY
    let h = Layout.trayHeight

    // Trigger group: "Week" and a chevron.
    let groupRect = CGRect(x: Layout.groupLeft, y: y, width: CGFloat(v.group), height: h)
    drawTray(ctx, groupRect)
    let triggerPill = CGRect(x: groupRect.minX + Layout.trayPad, y: y + Layout.trayPad,
                             width: CGFloat(v.group) - 34, height: Layout.pillHeight)
    drawPill(ctx, triggerPill, id: HitID.periodTrigger)
    drawMorphingText(ctx, old: previousLabels.trigger, new: shownLabels.trigger,
                     x: triggerPill.minX + 11, rect: triggerPill, color: Theme.labelInk)
    ctx.drawSymbol("chevron.down", centerXPt: Float(groupRect.maxX - Layout.trayPad - 14),
                   centerYPt: Float(y + h / 2), pointSize: 10, role: .medium, color: Theme.mutedInk)
    ctx.registerHit(HitRegion(id: HitID.periodTrigger, rectPt: groupRect, role: .button, label: "Period"))

    // Date tray: the first pill, "to", and the last pill pinned to the tray's right edge.
    let trayX = groupRect.maxX + Layout.groupGap
    let trayRect = CGRect(x: trayX, y: y, width: CGFloat(v.tray), height: h)
    drawTray(ctx, trayRect)

    let firstPill = CGRect(x: trayX + Layout.trayPad, y: y + Layout.trayPad, width: CGFloat(v.first), height: Layout.pillHeight)
    let firstAlpha = 1 - singleFade
    if v.first > 0.5 {
      drawPill(ctx, firstPill, opacity: firstAlpha)
      drawMorphingText(ctx, old: previousLabels.pills.first ?? "", new: shownLabels.pills.first ?? "",
                       x: firstPill.minX + 11, rect: firstPill, color: Theme.labelInk, opacity: firstAlpha)
    }
    let toX = firstPill.maxX + Layout.toGap
    if v.to > 0.5 {
      let toRect = CGRect(x: toX - Layout.toGap, y: y + Layout.trayPad, width: CGFloat(v.to), height: Layout.pillHeight)
      ctx.drawText("to", xPt: Float(toX), yPt: Float(toRect.midY) + textBaselineOffset,
                   role: .medium, sizePt: 13, color: Theme.mutedInk, opacity: firstAlpha)
    }

    let lastText = shownLabels.pills.count > 1 ? shownLabels.pills[1] : shownLabels.pills[0]
    let previousLast = previousLabels.pills.count > 1 ? previousLabels.pills[1] : previousLabels.pills[0]
    let lastPill = CGRect(x: trayRect.maxX - Layout.trayPad - CGFloat(v.last), y: y + Layout.trayPad,
                          width: CGFloat(v.last), height: Layout.pillHeight)
    drawPill(ctx, lastPill, id: nil)
    drawMorphingText(ctx, old: previousLast, new: lastText, x: lastPill.minX + 11, rect: lastPill, color: Theme.labelInk)

    // Previous and next period.
    let arrowsRect = CGRect(x: trayRect.maxX + Layout.groupGap, y: y, width: Layout.arrowsWidth, height: h)
    drawTray(ctx, arrowsRect)
    let prevRect = CGRect(x: arrowsRect.minX + Layout.trayPad, y: y + Layout.trayPad, width: 36, height: Layout.pillHeight)
    let nextRect = CGRect(x: prevRect.maxX + 2, y: y + Layout.trayPad, width: 36, height: Layout.pillHeight)
    drawPill(ctx, prevRect, id: HitID.periodPrev)
    drawPill(ctx, nextRect, id: HitID.periodNext)
    ctx.drawSymbol("chevron.left", centerXPt: Float(prevRect.midX), centerYPt: Float(prevRect.midY), pointSize: 11, role: .medium, color: Theme.labelInk)
    ctx.drawSymbol("chevron.right", centerXPt: Float(nextRect.midX), centerYPt: Float(nextRect.midY), pointSize: 11, role: .medium, color: Theme.labelInk)

    // New invoice: a dark tray with a lit pill and a white plus.
    let newRect = CGRect(x: Layout.contentRight - Layout.newInvoiceSize.width, y: 33,
                         width: Layout.newInvoiceSize.width, height: Layout.newInvoiceSize.height)
    ctx.addRect(newRect, radiusPt: 15, fill: Theme.darkTray, fillBottom: Theme.darkTrayFoot, gradientAxis: 1)
    ctx.drawSymbol("plus", centerXPt: Float(newRect.midX), centerYPt: Float(newRect.midY), pointSize: 13, role: .semibold, color: Theme.white)
    ctx.registerHit(HitRegion(id: HitID.newInvoice, rectPt: newRect, role: .button, label: "New invoice"))
  }

  /// A group tray: ink at 2% inside a hairline.
  private func drawTray(_ ctx: RenderContext, _ rect: CGRect) {
    ctx.addRect(rect, radiusPt: 16, fill: Theme.groupFill, border: Theme.hairline, borderWidthPt: 0.5)
  }

  /// A raised pill: white at 40%, a hairline inside, a faint shadow under.
  func drawPill(_ ctx: RenderContext, _ rect: CGRect, id: String? = nil, opacity: Float = 1) {
    ctx.addSoftShadow(rect, radiusPt: Float(rect.height / 2), sigmaPt: 2, offsetYPt: 1, color: Theme.pillShadow, opacity: opacity)
    ctx.addRect(rect, radiusPt: Float(rect.height / 2), fill: Theme.pillFill, border: Theme.hairline,
                borderWidthPt: 0.5, opacity: opacity)
    if let id {
      ctx.registerHit(HitRegion(id: id, rectPt: rect, role: .button, label: id))
    }
  }

  /// Old text fades out while the new fades in (`labelMorph` 0→1). Glyph morph is M2.
  private func drawMorphingText(_ ctx: RenderContext, old: String, new: String, x: CGFloat, rect: CGRect,
                                color: SIMD4<Float>, opacity: Float = 1) {
    let baseline = Float(rect.midY) + textBaselineOffset
    if old == new || labelMorph >= 1 {
      ctx.drawText(new, xPt: Float(x), yPt: baseline, role: .medium, sizePt: 13, color: color, opacity: opacity)
      return
    }
    ctx.drawText(old, xPt: Float(x), yPt: baseline, role: .medium, sizePt: 13, color: color, opacity: opacity * (1 - labelMorph))
    ctx.drawText(new, xPt: Float(x), yPt: baseline, role: .medium, sizePt: 13, color: color, opacity: opacity * labelMorph)
  }
}
