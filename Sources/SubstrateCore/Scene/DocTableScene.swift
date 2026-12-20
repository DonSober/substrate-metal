import CoreGraphics
import Foundation
import ZeroKitCore

/// What a table's rows show of the hover and the selection, from the page's motion.
@MainActor
struct TableRowStates {
  /// 0 … 1 as a row's checkbox shows and its stripe goes (hovered, or anything selected).
  var shown: (String) -> Float
  /// 0 … 1 as a row's checkbox fills in.
  var checked: (String) -> Float
  var selected: Set<String>
  var isSelecting: Bool
  /// The selection fills' tops (from the first row) and heights.
  var fills: [(y: CGFloat, height: CGFloat)]
}

/// One group of the list layout (`doc-table.tsx` `DocTable`): its section header, the tray with
/// the column header, and the card of rows, with "Show more" under it when the group has more.
@MainActor
struct DocTableScene {
  typealias M = DocTableMetrics

  let group: DocGroup
  /// The rows on show, in display order.
  let docs: [Doc]
  let frame: GroupFrame
  let tracks: TableTracks
  let sort: DocSort?
  let isExpanded: Bool
  let days: Days
  let avatars: Avatars
  let hover: RowHover
  let rowStates: TableRowStates
  let header: HeaderMotion
  /// The panel's content box: nothing draws outside it.
  let clip: CGRect

  func draw(in ctx: RenderContext) {
    guard frame.tray.maxY > clip.minY, frame.top < clip.maxY else { return }
    drawLabel(ctx)
    ctx.addRect(frame.tray, radiusPt: Float(M.trayRadius), fill: Theme.tray, border: Theme.hairline,
                borderWidthPt: Theme.hairlineWidth, clipPt: clip)
    ctx.addRect(frame.card, radiusPt: Float(M.cardRadius), fill: Theme.card, border: Theme.hairline,
                borderWidthPt: Theme.hairlineWidth, clipPt: clip)
    let columns = tracks.tracks(from: frame.tracksX)
    drawHeader(ctx, columns)
    // The rows scroll under the pinned header, cut off along the card's top edge.
    let rows = frame.card.intersection(clip)
    ctx.withClip(frame.card) {
      drawSelectionFills(ctx)
      drawHoverFill(ctx)
      for (i, doc) in docs.enumerated() {
        let row = frame.row(i)
        guard row.maxY > rows.minY, row.minY < rows.maxY else { continue }
        drawRow(ctx, doc, row: row, stripe: i % 2 == 1, columns: columns)
      }
    }
    if let more = frame.more { drawMore(ctx, more) }
  }

  // MARK: Section header

  private func text(_ ctx: RenderContext, _ string: String, _ style: TextStyle, x: CGFloat, capsOn y: CGFloat,
                    color: SIMD4<Float>) {
    ctx.drawText(string, xPt: Float(x), yPt: Float(style.top(centringCapsOn: y, scale: CGFloat(ctx.scale))), role: style.role,
                 sizePt: style.size, color: color, clipPt: clip, features: style.features)
  }

  private func drawLabel(_ ctx: RenderContext) {
    let style = M.sectionTitle
    // 11 pt line boxes, 4 pt down the 19 pt header.
    let capsY = frame.label.minY + 4 + 5.5
    var x = frame.label.minX + M.labelInset
    for (string, color) in [(group.title, Theme.ink(0.8)), ("|", Theme.ink(0.2)), (group.subtitle, Theme.ink(0.4))] {
      text(ctx, string, style, x: x, capsOn: capsY, color: color)
      x += snapWidth(style.width(string, ctx.atlas)) + M.titleGap
    }
    guard let range = group.range else { return }
    // `DateRange`, right-aligned: the dates at 60% ink, "to" at 40%, each snapped.
    let parts = [(Format.date(range.start, .short, days: days), Theme.ink(0.6)), ("to", Theme.ink(0.4)),
                 (Format.date(range.end, .short, days: days), Theme.ink(0.6))]
    let range_ = M.dateRange
    let widths = parts.map { snapWidth(range_.width($0.0, ctx.atlas)) }
    var rx = frame.label.maxX - M.labelInset - widths.reduce(0, +) - M.titleGap * CGFloat(parts.count - 1)
    for (part, width) in zip(parts, widths) {
      text(ctx, part.0, range_, x: rx, capsOn: capsY, color: part.1)
      rx += width + M.titleGap
    }
  }

  // MARK: Column header

  private func drawHeader(_ ctx: RenderContext, _ columns: [(column: DocColumn, minX: CGFloat, width: CGFloat)]) {
    let top = frame.headerRow.minY
    drawTab(ctx)
    for (column, minX, width) in columns {
      let label = column.title
      let labelWidth = snapWidth(M.header.width(label, ctx.atlas))
      let ink = Theme.ink(header.labelInk(column))
      let pad = M.headerPadding(column)
      let labelX: CGFloat
      let glyphX: CGFloat
      switch column {
      case .issued:
        labelX = minX + width - pad.end - labelWidth
        glyphX = minX + pad.start
      case .status:
        labelX = minX + pad.start + M.statusLabelInset
        glyphX = 0
      default:
        labelX = minX + pad.start
        glyphX = minX + width - pad.end - M.sortGlyph
      }
      // A 12 pt line box centred in the 30 pt cell.
      let style = M.header
      ctx.drawText(label, xPt: Float(labelX), yPt: Float(style.top(lineTop: top + 9, lineHeight: 12, scale: CGFloat(ctx.scale))),
                   role: style.role, sizePt: style.size, color: ink, clipPt: clip, features: style.features)
      if column != .client {
        ctx.addRect(CGRect(x: minX, y: top + M.sortGlyphTop, width: 1, height: M.dividerHeight), fill: Theme.divider,
                    opacity: header.dividerOpacity(column), clipPt: clip)
      }
      if let key = column.sortKey {
        drawGlyph(ctx, header.glyph(key),
                  box: CGRect(x: glyphX, y: top + M.sortGlyphTop, width: M.sortGlyph, height: M.sortGlyph))
      }
      if let key = column.sortKey {
        let reachStart = column == .client ? M.reachStart : 0
        let reachEnd = column == columns.last?.column ? M.reachEnd : 0
        let rect = CGRect(x: minX - reachStart, y: top, width: width + reachStart + reachEnd, height: M.headerRowHeight)
        ctx.registerHit(HitRegion(id: HitID.sort(group.slot, key), rectPt: rect, clipRectPt: clip, role: .button,
                                  label: "Sort by \(column.title)"))
      }
    }
  }

  /// The tab (`.doc-header-tab`): under the labels, over the tray, its outer corners rounding
  /// out at either end of the row.
  private func drawTab(_ ctx: RenderContext) {
    let tab = header.tab
    guard tab.opacity > 0 else { return }
    let f = tab.frame
    let row = frame.headerRow
    let rect = CGRect(x: row.minX + f.x, y: row.minY, width: f.width, height: M.headerRowHeight)
    let start = Float(f.startRadius), end = Float(f.endRadius)
    ctx.addRect(rect, radiusPt: max(start, end), fill: Theme.headerTabFill(tab.fillProgress), border: Theme.hairline,
                borderWidthPt: Theme.hairlineWidth, opacity: tab.opacity, clipPt: clip,
                cornerRadiiPt: SIMD4(start, end, end, start))
  }

  /// A sortable header's glyph box (`.doc-sort-glyph`): the arrow, which turns up for an ascending
  /// sort, and the line that clears it, swapping by shrinking and fading into each other.
  private func drawGlyph(_ ctx: RenderContext, _ g: HeaderMotion.GlyphMotion, box: CGRect) {
    let shown = Float(g.shown.value)
    guard shown > 0 else { return }
    ctx.addRect(box, radiusPt: 4, fill: Theme.ink(0.05), border: Theme.ink(0.05), borderWidthPt: Theme.hairlineWidth,
                opacity: shown, clipPt: clip)
    let center = CGPoint(x: box.midX, y: box.midY)
    let fade = Float(g.clearFade.value), scale = Float(g.clearScale.value)
    // Each blurs 2 pt as it goes (on the fade's curve); `scale` applies after `filter`, so the
    // blur shrinks with the glyph.
    let blur = Float(HeaderMotion.glyphBlur)
    let arrowScale = 1 - 0.5 * scale, clearScale = 0.5 + 0.5 * scale
    ctx.withRigidBody(offsetPt: .zero, pivotPt: center, angleRad: Float(g.turn.value) * .pi) {
      ctx.drawSymbol(Icon.sortArrow.symbolName, centerXPt: Float(center.x), centerYPt: Float(center.y),
                     pointSize: Icon.sortArrow.size, drawScale: arrowScale, color: Theme.ink(Float(g.arrowInk.value)),
                     opacity: shown * (1 - fade), clipPt: clip, blurPt: blur * fade * arrowScale)
    }
    ctx.drawSymbol(Icon.sortClear.symbolName, centerXPt: Float(center.x), centerYPt: Float(center.y),
                   pointSize: Icon.sortClear.size, drawScale: clearScale, color: Theme.ink, opacity: shown * fade,
                   clipPt: clip, blurPt: blur * (1 - fade) * clearScale)
  }

  // MARK: Rows

  private func drawRow(_ ctx: RenderContext, _ doc: Doc, row: CGRect, stripe: Bool,
                       columns: [(column: DocColumn, minX: CGFloat, width: CGFloat)]) {
    let shown = rowStates.shown(doc.id)
    // The hovered row drops its stripe, so the hover fill is never stacked on one; once anything
    // is selected every row does, and the selection fills carry the table.
    if stripe, shown < 1 {
      ctx.addRect(row, radiusPt: Float(M.rowRadius), fill: Theme.stripe, opacity: 1 - shown, clipPt: clip)
    }
    // While selecting, a press anywhere on the row toggles it.
    if rowStates.isSelecting {
      ctx.registerHit(HitRegion(id: HitID.row(group.slot, doc.id), rectPt: row, clipRectPt: clip, role: .row,
                                label: "\(doc.name), \(doc.number)", isSelected: rowStates.selected.contains(doc.id)))
    }
    drawCheckbox(ctx, doc, row: row, opacity: shown)
    let primaryY = row.minY + M.primaryCentre
    let secondaryY = row.minY + M.secondaryCentre
    let midY = row.midY
    for (column, minX, width) in columns {
      let pad = M.cellPadding(column)
      let x = minX + pad
      switch column {
      case .client:
        let avatar = CGRect(x: x, y: row.minY + (row.height - M.avatar) / 2, width: M.avatar, height: M.avatar)
        drawAvatar(ctx, doc.clientId, in: avatar)
        let textX = avatar.maxX + M.avatarGap
        let room = minX + width - pad - textX
        ctx.drawText(doc.name, xPt: Float(textX), yPt: Float(M.primary.top(centringCapsOn: primaryY, scale: CGFloat(ctx.scale))),
                     role: M.primary.role, sizePt: M.primary.size, color: Theme.ink, maxWidthPt: room, clipPt: clip)
        text(ctx, doc.number, M.secondaryTracked, x: textX, capsOn: secondaryY, color: Theme.ink(0.6))
      case .amount:
        text(ctx, doc.cells.amount, M.primary, x: x, capsOn: primaryY, color: Theme.ink)
        text(ctx, doc.cells.items, M.secondary, x: x, capsOn: secondaryY, color: Theme.ink(0.6))
      case .paid:
        drawRing(ctx, center: CGPoint(x: x + M.ring / 2, y: midY), fraction: doc.paidFraction)
        text(ctx, doc.cells.paid, M.inline, x: x + M.ring + M.ringGap, capsOn: midY, color: Theme.ink(0.6))
      case .status:
        let color: SIMD4<Float> = switch doc.tone {
        case .due: Theme.overdue
        case .paid: Theme.paid
        default: Theme.ink
        }
        let neutral = doc.tone != .due && doc.tone != .paid
        ctx.draw(.status(doc.tone), center: CGPoint(x: x + M.statusIcon / 2, y: midY), color: color,
                 opacity: neutral ? 0.6 : 1, clip: clip)
        text(ctx, doc.cells.status, M.inline, x: x + M.statusIcon + M.statusGap, capsOn: midY,
             color: neutral ? Theme.ink(0.6) : color)
      case .issued:
        let right = minX + width - pad
        let date = M.primary.width(doc.cells.issued, ctx.atlas)
        let note = M.secondaryTracked.width(doc.cells.note, ctx.atlas)
        text(ctx, doc.cells.issued, M.primary, x: right - date, capsOn: primaryY, color: Theme.ink)
        text(ctx, doc.cells.note, M.secondaryTracked, x: right - note, capsOn: secondaryY, color: Theme.ink(0.6))
      }
    }
    // The actions track: the "more" button, 14 pt from the row's end.
    let moreCentre = CGPoint(x: row.maxX - M.moreIconRight - M.moreButton / 2, y: midY)
    ctx.draw(.more, center: moreCentre, color: Theme.ink, opacity: 0.5, clip: clip)
    // Its menu lands with the palettes; until then it only keeps a press from toggling the row.
    let menu = CGRect(x: moreCentre.x - M.moreButton / 2, y: moreCentre.y - M.moreButton / 2,
                      width: M.moreButton, height: M.moreButton)
    ctx.registerHit(HitRegion(id: HitID.rowMenu(group.slot, doc.id), rectPt: menu, clipRectPt: clip, role: .button,
                              label: "More actions for \(doc.name)"))
  }

  /// `.doc-row-hover`: one fill per table, behind the rows, gliding to the hovered row.
  private func drawHoverFill(_ ctx: RenderContext) {
    let alpha = hover.fillAlpha
    guard alpha > 0, !docs.isEmpty else { return }
    let first = frame.row(0)
    let rect = first.offsetBy(dx: 0, dy: hover.fillOffset)
    ctx.addRect(rect, radiusPt: Float(M.rowRadius), fill: Theme.rowHover, opacity: alpha, clipPt: clip)
    ctx.addRect(rect, radiusPt: Float(M.rowRadius), fill: .zero, border: Theme.rowHoverEdge,
                borderWidthPt: Theme.hairlineWidth, opacity: alpha, clipPt: clip)
  }

  /// `.doc-select-fill`: one per run of selected rows, behind the rows and the hover fill.
  private func drawSelectionFills(_ ctx: RenderContext) {
    guard !docs.isEmpty else { return }
    let first = frame.row(0)
    for fill in rowStates.fills {
      let rect = CGRect(x: first.minX, y: first.minY + fill.y, width: first.width, height: fill.height)
      ctx.addRect(rect, radiusPt: Float(M.rowRadius), fill: Theme.selectedTint, clipPt: clip)
    }
  }

  /// `.card-check` in the lead track, right-aligned 2 pt from its end: shown on hover and while
  /// selecting. It takes presses even while it can't be seen, as the web's does.
  private func drawCheckbox(_ ctx: RenderContext, _ doc: Doc, row: CGRect, opacity: Float) {
    let box = CGRect(x: row.minX + TableTracks.lead - M.checkInset - M.checkbox,
                     y: row.midY - M.checkbox / 2, width: M.checkbox, height: M.checkbox)
    let isChecked = rowStates.selected.contains(doc.id)
    ctx.registerHit(HitRegion(id: HitID.check(group.slot, doc.id), rectPt: box, clipRectPt: clip, role: .toggle,
                              label: "Select \(doc.name), \(doc.number)", isSelected: isChecked))
    guard opacity > 0 else { return }
    // The fill fades to the checked colour (`background-color 120ms`); the border and the tick
    // change at once.
    let fill = Theme.mix(Theme.unchecked, Theme.checked, rowStates.checked(doc.id))
    ctx.addRect(box, radiusPt: Float(M.checkboxRadius), fill: fill,
                border: isChecked ? Theme.checkedBorder : Theme.checkBorder, borderWidthPt: 1, opacity: opacity,
                clipPt: clip)
    // The inset hairline sits inside the border.
    ctx.addRect(box.insetBy(dx: 1, dy: 1), radiusPt: Float(M.checkboxRadius - 1), fill: .zero, border: Theme.hairline,
                borderWidthPt: Theme.hairlineWidth, opacity: opacity, clipPt: clip)
    if isChecked {
      ctx.draw(.check, center: CGPoint(x: box.midX, y: box.midY), color: SIMD4(1, 1, 1, 1), opacity: opacity, clip: clip)
    }
  }

  private func drawAvatar(_ ctx: RenderContext, _ clientId: String, in rect: CGRect) {
    let radius = Float(rect.width / 2)
    if let texture = avatars.texture(clientId, size: rect.width, scale: CGFloat(ctx.scale), device: ctx.atlas.device) {
      ctx.addIconSprite(rect, texture: texture, clipPt: clip, layer: .baseChrome)
    } else {
      ctx.addRect(rect, radiusPt: radius, fill: Theme.avatarFill, clipPt: clip)
    }
    // An outer stroke, outside the box.
    let edge = Theme.hairlineWidth
    ctx.addRect(rect.insetBy(dx: CGFloat(-edge), dy: CGFloat(-edge)), radiusPt: radius + edge, fill: .zero,
                border: Theme.avatarRing, borderWidthPt: edge, clipPt: clip)
  }

  /// `PaidRing`: a 2 pt track at r = 6, filled clockwise from 12 o'clock by the share paid.
  private func drawRing(_ ctx: RenderContext, center: CGPoint, fraction: Double) {
    let rect = CGRect(x: center.x - M.ring / 2, y: center.y - M.ring / 2, width: M.ring, height: M.ring)
    ctx.addRect(rect, radiusPt: Float(M.ring / 2), fill: .zero, border: Theme.ink(0.1), borderWidthPt: 2, clipPt: clip)
    let share = min(1, max(0, fraction))
    guard share > 0 else { return }
    // Approximation until ZeroKit draws arcs: round 2 pt dots along the arc, round-capped like the web's stroke.
    let radius: CGFloat = 6
    let steps = max(2, Int((2 * .pi * radius * share * 4).rounded(.up)))
    for i in 0...steps {
      let angle = -CGFloat.pi / 2 + 2 * .pi * share * CGFloat(i) / CGFloat(steps)
      let p = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
      ctx.addRect(CGRect(x: p.x - 1, y: p.y - 1, width: 2, height: 2), radiusPt: 1, fill: Theme.overdue, clipPt: clip)
    }
  }

  // MARK: Show more

  private func drawMore(_ ctx: RenderContext, _ bar: CGRect) {
    let label = isExpanded ? "Show less" : "Show more"
    let textWidth = M.more.width(label, ctx.atlas)
    let labelBox = textWidth + 2 * M.moreLabelPadding
    let start = bar.midX - (labelBox + M.moreChevron) / 2
    text(ctx, label, M.more, x: start + M.moreLabelPadding, capsOn: bar.midY, color: Theme.ink(0.6))
    let chevron = Icon.chevronDownSmall.symbolName + (isExpanded ? Icon.turnedSuffix : "")
    ctx.drawSymbol(chevron, centerXPt: Float(start + labelBox + M.moreChevron / 2), centerYPt: Float(bar.midY),
                   pointSize: Icon.chevronDownSmall.size, color: Theme.ink, opacity: 0.5, clipPt: clip)
    ctx.registerHit(HitRegion(id: HitID.more(group.slot), rectPt: bar, clipRectPt: clip, role: .button, label: label))
  }
}
