import CoreGraphics
import Foundation
import ZeroKitCore
import ZeroKitUIAdapter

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
  /// The invoice whose "…" menu is open.
  var menuOpen: String?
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
  /// The columns as they are on screen (settling after the rows change).
  let layout: ColumnLayout
  let sort: DocSort?
  /// Which of "Show less" and "Show more" the bar under the card offers.
  struct MoreButtons {
    var less: Bool
    var more: Bool

    /// Each button's place in `bar`.
    func boxes(in bar: CGRect, slot: TableSlot) -> [(label: String, id: String, up: Bool, box: CGRect)] {
      let buttons = [less ? (label: "Show less", id: HitID.less(slot), up: true) : nil,
                     more ? (label: "Show more", id: HitID.more(slot), up: false) : nil].compactMap { $0 }
      guard !buttons.isEmpty else { return [] }
      let width = (bar.width - M.moreButtonGap * CGFloat(buttons.count - 1)) / CGFloat(buttons.count)
      return buttons.enumerated().map { i, button in
        (button.label, button.id, button.up,
         CGRect(x: bar.minX + CGFloat(i) * (width + M.moreButtonGap), y: bar.minY, width: width, height: bar.height))
      }
    }
  }
  let more: MoreButtons
  /// A batch of rows coming or going.
  let batch: RowBatch?
  let days: Days
  let avatars: Avatars
  let hover: RowHover
  let rowStates: TableRowStates
  let header: HeaderMotion
  /// Each row's morph, by its place in the table: what it shows while the invoice in it changes.
  let morphs: [RowMorph]
  /// The section header's texts morphing, when its slot now holds another group.
  let labelMorph: LabelMorph?
  /// The panel's content box: nothing draws outside it.
  let clip: CGRect
  var controls: PageControls?
  /// What every row is kept in: a state held in the inspector.
  var heldRows: PartPhase?
  /// False where nothing sorts, so the column names are no buttons.
  var sorts = true

  /// What to draw: the whole table, or one of its headers on its own (in the playground).
  enum Part { case table, sectionHeader, columnHeader }

  func draw(in ctx: RenderContext, _ part: Part) {
    switch part {
    case .table: draw(in: ctx)
    case .sectionHeader: drawLabel(ctx)
    case .columnHeader:
      ctx.addRect(frame.headerRow.insetBy(dx: -M.trayInset, dy: -M.trayInset), radiusPt: Float(M.trayRadius), fill: Theme.color(.container.background.recessed),
                  border: Theme.color(.container.border.faint), borderWidthPt: Theme.hairlineWidth, clipPt: clip)
      drawHeader(ctx, layout.tracks(from: frame.tracksX))
    }
  }

  func draw(in ctx: RenderContext) {
    guard frame.tray.maxY > clip.minY, frame.top < clip.maxY else { return }
    drawLabel(ctx)
    ctx.addRect(frame.tray, radiusPt: Float(M.trayRadius), fill: Theme.color(.container.background.recessed), border: Theme.color(.container.border.faint),
                borderWidthPt: Theme.hairlineWidth, clipPt: clip)
    ctx.addRect(frame.card, radiusPt: Float(M.cardRadius), fill: Theme.color(.container.background.raised), border: Theme.color(.container.border.subtle),
                borderWidthPt: Theme.hairlineWidth, clipPt: clip)
    let columns = layout.tracks(from: frame.tracksX)
    drawHeader(ctx, columns)
    // The rows scroll under the pinned header, cut off along the card's top edge.
    let rows = frame.card.intersection(clip)
    // The card cuts the rows off at its top (pinned) and its foot (a batch coming or going).
    ctx.withClip(frame.card) {
      if let heldRows {
        drawHeldRows(ctx, heldRows)
      } else {
        drawSelectionFills(ctx)
        drawHoverFill(ctx)
      }
      for (i, doc) in docs.enumerated() {
        let row = frame.row(i)
        guard row.maxY > rows.minY, row.minY < rows.maxY else { continue }
        let look = batch?.look(i) ?? (opacity: 1, scale: 1)
        guard look.opacity > 0 else { continue }
        ctx.withOpacity(look.opacity) {
          ctx.withScale(look.scale, pivotPt: CGPoint(x: row.midX, y: row.midY)) {
            drawRow(ctx, doc, row: row, stripe: i % 2 == 1, columns: columns,
                    morph: morphs.indices.contains(i) ? morphs[i] : nil)
          }
        }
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
    let label = labelMorph?.label ?? SectionLabel(group, days: days)
    // 11 pt line boxes, centred in the header (4 pt down its 19).
    let boxTop = frame.label.minY + (M.labelHeight - 11) / 2
    let capsY = boxTop + 5.5
    func show(_ part: SectionLabel.Part, at x: CGFloat, end: CGFloat, color: SIMD4<Float>) {
      if let m = labelMorph?.parts[part] {
        // The title's box is the new title's width, as `.doc-name`'s is: the old one is cut at the
        // divider as it leaves.
        let box = part == .title ? clip.intersection(CGRect(x: x, y: -1e6, width: end - x, height: 2e6)) : clip
        drawLetters(ctx, m, style: part.style, anchor: x, capsOn: capsY, boxTop: boxTop,
                    boxHeight: LabelMorph.boxHeight, color: color, clip: box)
      } else if !label.text(part).isEmpty {
        text(ctx, label.text(part), part.style, x: x, capsOn: capsY, color: color)
      }
    }
    func width(_ s: String, _ style: TextStyle) -> CGFloat { s.isEmpty ? 0 : snapWidth(style.width(s, ctx.atlas)) }
    // Laid out for the new texts from the first frame, as the row cells are.
    var x = frame.label.minX + M.labelInset
    let titleWidth = width(label.title, M.sectionTitle)
    show(.title, at: x, end: x + titleWidth, color: Theme.color(.heading.text.primary))
    x += titleWidth + M.titleGap
    text(ctx, "|", M.sectionTitle, x: x, capsOn: capsY, color: Theme.color(.heading.border.soft))
    x += width("|", M.sectionTitle) + M.titleGap
    show(.subtitle, at: x, end: x + width(label.subtitle, M.sectionTitle), color: Theme.color(.heading.text.tertiary))
    // `DateRange`, right-aligned, each part snapped. Dates on their
    // way out keep the old layout.
    let rangeParts: [SectionLabel.Part] = [.start, .to, .end]
    var texts = rangeParts.map { label.text($0) }
    if texts.allSatisfy(\.isEmpty) { texts = rangeParts.map { labelMorph?.parts[$0]?.from ?? "" } }
    guard texts.contains(where: { !$0.isEmpty }) else { return }
    let widths = texts.map { width($0, M.dateRange) }
    var rx = frame.label.maxX - M.labelInset - widths.reduce(0, +) - M.titleGap * CGFloat(rangeParts.count - 1)
    for (part, w) in zip(rangeParts, widths) {
      show(part, at: rx, end: rx + w, color: part == .to ? Theme.color(.heading.text.tertiary) : Theme.color(.heading.text.secondary))
      rx += w + M.titleGap
    }
  }

  // MARK: Column header

  private func drawHeader(_ ctx: RenderContext, _ columns: [(column: DocColumn, minX: CGFloat, width: CGFloat)]) {
    let top = frame.headerRow.minY
    drawTab(ctx)
    for (column, minX, width) in columns {
      // A column coming or going fades with its track (table-fit.ts, "Columns coming or going").
      ctx.withOpacity(Float(layout.opacity(column))) {
        drawHeaderCell(ctx, column, minX: minX, width: width, top: top, isLast: column == columns.last?.column)
      }
    }
  }

  private func drawHeaderCell(_ ctx: RenderContext, _ column: DocColumn, minX: CGFloat, width: CGFloat, top: CGFloat,
                              isLast: Bool) {
    let label = column.title
    let labelWidth = snapWidth(M.header.width(label, ctx.atlas))
    let ink = Theme.black(controls?.states.held[AppTokens.States.headerLabel.id].map {
      Float(AppTokens.States.headerLabel.settled(.ink, in: $0).value)
    } ?? header.labelInk(column))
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
    // A 12 pt line box centred in the cell.
    let style = M.header
    ctx.drawText(label, xPt: Float(labelX), yPt: Float(style.top(lineTop: top + (M.headerRowHeight - 12) / 2, lineHeight: 12, scale: CGFloat(ctx.scale))),
                 role: style.role, sizePt: style.size, color: ink, clipPt: clip, features: style.features)
    if column != .client {
      ctx.addRect(CGRect(x: minX, y: top + M.dividerTop, width: 1, height: M.dividerHeight), fill: Theme.color(.data.border.subtle),
                  opacity: header.dividerOpacity(column), clipPt: clip)
    }
    if let key = column.sortKey {
      let box = CGRect(x: glyphX, y: top + M.sortGlyphTop, width: M.sortGlyph, height: M.sortGlyph)
      drawGlyph(ctx, header.glyph(key), clearInk: header.clearInk(key), box: box)
      if let dust = header.dust[key] { drawDust(ctx, dust, center: CGPoint(x: box.midX, y: box.midY)) }
    }
    if let key = column.sortKey {
      let reachStart = column == .client ? M.reachStart : 0
      let reachEnd = isLast ? M.reachEnd : 0
      let rect = CGRect(x: minX - reachStart, y: top, width: width + reachStart + reachEnd, height: M.headerRowHeight)
      if sorts { controls?.button(ctx, id: HitID.sort(group.slot, key), frame: rect, label: "Sort by \(column.title)", clip: clip) }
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
    ctx.addRect(rect, radiusPt: max(start, end), fill: Theme.headerTabFill(tab.fillProgress), border: Theme.color(.container.border.faint),
                borderWidthPt: Theme.hairlineWidth, opacity: tab.opacity, clipPt: clip,
                cornerRadiiPt: SIMD4(start, end, end, start))
  }

  /// The clearing line's dust, following the glyph's box, over everything and outside every clip
  /// (the web draws it on a fixed canvas over the page). Specks are as black as the line was.
  private func drawDust(_ ctx: RenderContext, _ dust: Dust, center: CGPoint) {
    let size = dust.size
    dust.forEachSpeck { p, opacity in
      ctx.addRect(CGRect(x: center.x + p.x - size / 2, y: center.y + p.y - size / 2, width: size, height: size),
                  fill: Theme.black, opacity: opacity, layer: .overlay)
    }
  }

  /// A sortable header's glyph box (`.doc-sort-glyph`): the arrow, which turns up for an ascending
  /// sort, and the line that clears it, swapping by shrinking and fading into each other.
  private func drawGlyph(_ ctx: RenderContext, _ g: HeaderMotion.GlyphMotion, clearInk: Float, box: CGRect) {
    let shown = Float(g.shown.value)
    guard shown > 0 else { return }
    ctx.addRect(box, radiusPt: Float(AppTokens.TableHeader.glyphRadius.value), fill: Theme.color(.action.background.recessed), border: Theme.color(.container.border.faint), borderWidthPt: Theme.hairlineWidth,
                opacity: shown, clipPt: clip)
    let center = CGPoint(x: box.midX, y: box.midY)
    let fade = Float(g.clearFade.value), scale = Float(g.clearScale.value)
    // Each blurs 2 pt as it goes (on the fade's curve); `scale` applies after `filter`, so the
    // blur shrinks with the glyph.
    let blur = Float(HeaderMotion.glyphBlur)
    // The glyphs are drawn for a 15 pt box.
    let size = Float(box.width / 15)
    let arrowScale = 1 - 0.5 * scale, clearScale = 0.5 + 0.5 * scale
    ctx.withRigidBody(offsetPt: .zero, pivotPt: center, angleRad: Float(g.turn.value) * .pi) {
      ctx.drawSymbol(Icon.sortArrow.symbolName, centerXPt: Float(center.x), centerYPt: Float(center.y),
                     pointSize: Icon.sortArrow.size, drawScale: arrowScale * size, color: Theme.black(Float(g.arrowInk.value)),
                     opacity: shown * (1 - fade), clipPt: clip, blurPt: blur * fade * arrowScale)
    }
    ctx.drawSymbol(Icon.sortClear.symbolName, centerXPt: Float(center.x), centerYPt: Float(center.y),
                   pointSize: Icon.sortClear.size, drawScale: clearScale * size, color: Theme.black, opacity: shown * fade * clearInk,
                   clipPt: clip, blurPt: blur * (1 - fade) * clearScale)
  }

  // MARK: Rows

  private func drawRow(_ ctx: RenderContext, _ doc: Doc, row: CGRect, stripe: Bool,
                       columns: [(column: DocColumn, minX: CGFloat, width: CGFloat)], morph: RowMorph?) {
    /// A cell's primary text: morphing while the row changes invoice, plain otherwise.
    func cell(_ cell: MorphCell, x: CGFloat, capsOn y: CGFloat, color: SIMD4<Float>, maxWidth: CGFloat? = nil) {
      if let m = morph?.cells[cell] {
        drawMorph(ctx, m, cell, anchor: x, capsOn: y, color: color, maxWidth: maxWidth)
        return
      }
      let text = cell.text(doc)
      let style = cell.style
      let left = cell.isRightAligned ? x - style.width(text, ctx.atlas) : x
      _ = ctx.drawText(text, xPt: Float(left), yPt: Float(style.top(centringCapsOn: y, scale: CGFloat(ctx.scale))),
                       role: style.role, sizePt: style.size, color: color, maxWidthPt: maxWidth, clipPt: clip,
                       features: style.features)
    }
    let shown = rowStates.shown(doc.id)
    // The hovered row drops its stripe, so the hover fill is never stacked on one; once anything
    // is selected every row does, and the selection fills carry the table.
    if stripe, shown < 1 {
      ctx.addRect(row, radiusPt: Float(M.rowRadius), fill: Theme.color(.data.background.base), opacity: 1 - shown, clipPt: clip)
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
      ctx.withOpacity(Float(layout.opacity(column))) {
        switch column {
        case .client:
          let avatar = CGRect(x: x, y: row.minY + (row.height - M.avatar) / 2, width: M.avatar, height: M.avatar)
          RowParts.avatar(ctx, avatars, doc.clientId, in: avatar, clip: clip)
          let textX = avatar.maxX + M.avatarGap
          let room = minX + width - pad - textX
          cell(.name, x: textX, capsOn: primaryY, color: Theme.color(.data.text.primary), maxWidth: room)
          text(ctx, doc.number, M.secondary, x: textX, capsOn: secondaryY, color: Theme.color(.data.text.secondary))
        case .amount:
          cell(.amount, x: x, capsOn: primaryY, color: Theme.color(.data.text.primary))
          text(ctx, doc.cells.items, M.secondary, x: x, capsOn: secondaryY, color: Theme.color(.data.text.secondary))
        case .paid:
          RowParts.ring(ctx, center: CGPoint(x: x + M.ring / 2, y: midY), fraction: morph?.ring.value ?? doc.paidFraction,
                        clip: clip)
          cell(.paid, x: x + M.ring + M.ringGap, capsOn: midY, color: Theme.color(.data.text.secondary))
        case .status:
          // The label takes the new tone's colour at once; the icon swaps on its own.
          let iconTone = morph?.tone ?? doc.tone
          let icon = Icon.status(iconTone)
          _ = ctx.drawSymbol(icon.symbolName, centerXPt: Float(x + M.statusIcon / 2), centerYPt: Float(midY), pointSize: M.statusIcon,
                         drawScale: Float(morph?.statusScale.value ?? 1), color: RowParts.colors(iconTone).icon,
                         opacity: Float(morph?.statusOpacity.value ?? 1), clipPt: clip)
          cell(.status, x: x + M.statusIcon + M.statusGap, capsOn: midY, color: RowParts.colors(doc.tone).text)
        case .issued:
          let right = minX + width - pad
          let note = M.secondary.width(doc.cells.note, ctx.atlas)
          cell(.issued, x: right, capsOn: primaryY, color: Theme.color(.data.text.primary))
          text(ctx, doc.cells.note, M.secondary, x: right - note, capsOn: secondaryY, color: Theme.color(.data.text.secondary))
        }
      }
    }
    // The actions track: the "more" button (`.row-more`), 14 pt from the row's end. Its menu open
    // keeps the pressed look.
    let menu = Self.menuButton(in: row)
    let menuID = HitID.rowMenu(group.slot, doc.id)
    let look = AppTokens.States.rowMenu.look(controls, menuID, isOn: rowStates.menuOpen == doc.id)
    Chrome.wash(ctx, menu, radius: AppTokens.DocRow.menuRadius.cg, look, clip: clip)
    Chrome.icon(ctx, .more, in: menu, look, clip: clip)
    controls?.rowMenu(ctx, slot: group.slot, doc: doc.id, frame: menu, label: "More actions for \(doc.name)", clip: clip)
  }

  /// A row's "more" button.
  static func menuButton(in row: CGRect) -> CGRect {
    CGRect(x: row.maxX - M.moreIconRight - M.moreButton, y: row.midY - M.moreButton / 2, width: M.moreButton, height: M.moreButton)
  }

  private func drawHeldRows(_ ctx: RenderContext, _ phase: PartPhase) {
    for i in docs.indices {
      if phase == .hover { drawHoverFill(ctx, frame.row(i), 1) }
      if phase == .on { drawSelectionFill(ctx, frame.row(i)) }
    }
  }

  /// `.doc-row-hover`: one fill per table, behind the rows, gliding to the hovered row.
  private func drawHoverFill(_ ctx: RenderContext) {
    let alpha = hover.fillAlpha
    guard alpha > 0, !docs.isEmpty else { return }
    let first = frame.row(0)
    drawHoverFill(ctx, first.offsetBy(dx: 0, dy: hover.fillOffset), alpha)
  }

  private func drawHoverFill(_ ctx: RenderContext, _ rect: CGRect, _ alpha: Float) {
    ctx.addRect(rect, radiusPt: Float(M.rowRadius), fill: Theme.rowHover, opacity: alpha, clipPt: clip)
    ctx.addRect(rect, radiusPt: Float(M.rowRadius), fill: .zero, border: Theme.color(.container.border.faint),
                borderWidthPt: Theme.hairlineWidth, opacity: alpha, clipPt: clip)
  }

  /// `.doc-select-fill`: one per run of selected rows, behind the rows and the hover fill.
  private func drawSelectionFills(_ ctx: RenderContext) {
    guard !docs.isEmpty else { return }
    let first = frame.row(0)
    for fill in rowStates.fills {
      drawSelectionFill(ctx, CGRect(x: first.minX, y: first.minY + fill.y, width: first.width, height: fill.height))
    }
  }

  private func drawSelectionFill(_ ctx: RenderContext, _ rect: CGRect) {
    ctx.addRect(rect, radiusPt: Float(M.rowRadius), fill: Theme.color(.data.background.base.selected), clipPt: clip)
    Chrome.wash(ctx, rect, radius: M.rowRadius, AppTokens.States.row.look(PartState(isOn: true)), clip: clip)
  }

  /// `.card-check` in the lead track, right-aligned 2 pt from its end: shown on hover and while
  /// selecting. It takes presses even while it can't be seen, as the web's does.
  private func drawCheckbox(_ ctx: RenderContext, _ doc: Doc, row: CGRect, opacity: Float) {
    let box = CGRect(x: row.minX + TableTracks.lead - M.checkInset - M.checkbox,
                     y: row.midY - M.checkbox / 2, width: M.checkbox, height: M.checkbox)
    let isChecked = rowStates.selected.contains(doc.id)
    controls?.checkbox(ctx, id: HitID.check(group.slot, doc.id), frame: box, label: "Select \(doc.name), \(doc.number)",
                       isChecked: isChecked, clip: clip)
    RowParts.checkbox(ctx, box, isChecked: isChecked, fill: rowStates.checked(doc.id),
                      AppTokens.States.checkbox.look(controls, HitID.check(group.slot, doc.id)), opacity: opacity, clip: clip)
  }

  /// A morphing cell (`letter-morph.ts`): the still start, the old rest leaving upward, the new
  /// letters rising, all inside the cell's line with room for ink above and below, fading over
  /// its last 0.15 em. `anchor` is the cell's start (its end for right-aligned text).
  private func drawMorph(_ ctx: RenderContext, _ m: LetterMorph, _ cell: MorphCell, anchor: CGFloat, capsOn y: CGFloat,
                         color: SIMD4<Float>, maxWidth: CGFloat?) {
    let style = cell.style
    // `.doc-name` hides its overflow, and its box is the new name's width from the first frame:
    // the old name is cut there as it leaves. The other cells don't clip sideways.
    var clip = self.clip
    if cell == .name {
      let width = min(style.width(m.to, ctx.atlas), maxWidth ?? .infinity)
      let box = CGRect(x: anchor, y: -1e6, width: max(0, width), height: 2e6)
      clip = clip.intersection(box)
    }
    let top = style.top(centringCapsOn: y, scale: CGFloat(ctx.scale))
    // The cell's box from its baseline: a 10 pt line puts the baseline 9.5 pt down (13 pt Geist,
    // ascent and descent rounded to 13 and 4), a 13 pt line 11 pt down; the name adds 4 pt above.
    let baseline = top + style.size * TextStyle.ascent
    let boxTop = baseline - (cell.boxHeight == 13 ? 11 : 9.5) - (cell == .name ? 4 : 0)
    drawLetters(ctx, m, style: style, anchor: anchor, capsOn: y, boxTop: boxTop, boxHeight: cell.boxHeight,
                color: color, clip: clip)
  }

  /// A letter morph in its line box (`boxTop`, `boxHeight`), with room for ink either side.
  private func drawLetters(_ ctx: RenderContext, _ m: LetterMorph, style: TextStyle, anchor: CGFloat,
                           capsOn y: CGFloat, boxTop: CGFloat, boxHeight: CGFloat, color: SIMD4<Float>,
                           clip: CGRect) {
    let top = style.top(centringCapsOn: y, scale: CGFloat(ctx.scale))
    let ink = LetterMorph.ink * style.size
    func draw(_ text: String, from x: CGFloat, _ range: Range<Int>, _ dy: CGFloat) {
      guard !range.isEmpty else { return }
      _ = ctx.drawText(text, xPt: Float(anchor + x), yPt: Float(top + dy), role: style.role, sizePt: style.size,
                       color: color, clipPt: clip, features: style.features, only: range)
    }
    ctx.withGlyphBand(topPt: boxTop - ink, bottomPt: boxTop + boxHeight + ink,
                      featherPt: LetterMorph.fade * style.size) {
      draw(m.to, from: m.startX, m.keptRange, 0)
      draw(m.from, from: m.oldStartX, m.oldRange, m.oldOffset)
      for (i, letter) in m.letters.enumerated() { draw(m.to, from: m.startX, letter.range, m.letterOffset(i)) }
    }
  }

  // MARK: Show more

  /// `.doc-more-bar`: "Show less" and "Show more" sharing the row, 3 pt apart, each centred in
  /// its half; one alone takes the whole row.
  private func drawMore(_ ctx: RenderContext, _ bar: CGRect) {
    for button in more.boxes(in: bar, slot: group.slot) {
      let box = button.box
      // `.doc-more:hover`: a white wash inside a hairline.
      let style = AppTokens.States.more, state = controls?.state(style, button.id) ?? .rest, look = style.look(state)
      if look.white > 0 || state.hover > 0 {
        var edge = Theme.color(.container.border.faint)
        edge.w *= max(state.hover, state.press)
        ctx.addRect(box, radiusPt: Float(M.moreRadius), fill: Theme.white(look.white), border: edge,
                    borderWidthPt: Theme.hairlineWidth, clipPt: clip)
      }
      if look.shade > 0 { ctx.addRect(box, radiusPt: Float(M.moreRadius), fill: Theme.black(look.shade), clipPt: clip) }
      let textWidth = M.more.width(button.label, ctx.atlas)
      let labelBox = textWidth + 2 * M.moreLabelPadding
      let start = box.midX - (labelBox + M.moreChevron) / 2
      text(ctx, button.label, M.more, x: start + M.moreLabelPadding, capsOn: box.midY, color: Theme.black(look.ink))
      // "Show less" points up (`scaleY(-1)`).
      let chevron = Icon.chevronDownSmall.symbolName + (button.up ? Icon.turnedSuffix : "")
      ctx.drawSymbol(chevron, centerXPt: Float(start + labelBox + M.moreChevron / 2), centerYPt: Float(box.midY),
                     pointSize: Icon.chevronDownSmall.size, color: Theme.black,
                     // As much darker than its own ink as the label is.
                     opacity: min(1, max(0, ColorRole.action.icon.secondary.alpha + look.ink - Float(style.rest(.ink)))), clipPt: clip)
      controls?.button(ctx, id: button.id, frame: box, label: button.label, clip: clip)
    }
  }
}
