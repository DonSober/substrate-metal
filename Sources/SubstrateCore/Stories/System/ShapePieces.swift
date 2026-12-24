import CoreGraphics
import ZeroKitCore

/// A gap or an inset on the canvas, with its number. Dragging it tunes the token.
struct SpacingGuide {
  let token: Token
  /// The gap itself, and where its number goes.
  let band: CGRect
  let tag: CGRect
  /// What a point's drag adds to the value: right or left, down or up.
  let grows: CGVector

  func contains(_ p: CGPoint) -> Bool {
    // A gap of 2 pt still has something to take hold of.
    let thin = CGSize(width: max(0, 8 - band.width) / 2, height: max(0, 8 - band.height) / 2)
    return tag.insetBy(dx: -4, dy: -4).contains(p) || band.insetBy(dx: -thin.width, dy: -thin.height).contains(p)
  }

  /// The value a drag of `by` from `start` comes to, on the token's own steps.
  func value(from start: Double, draggedBy by: CGVector) -> Double {
    let v = start + Double(by.dx * grows.dx + by.dy * grows.dy)
    return token.usable((v / token.step).rounded() * token.step)
  }
}

/// Two short tables on the end of a page with the selection bar docked under them: the only place
/// the gap between tables and the one under the bar can be seen. They work as on the page.
@MainActor
final class TablesPiece: DrawnPiece {
  let info = StoryInfo(id: "tablesPiece", name: "Tables", tier: .system, description: "Two short tables and the selection bar.")
  private let env: StoryEnvironment
  private let tables: [StoryTable]
  private let bar: SelectionBarStory
  private static let limit = 2, width: CGFloat = 440, margin: CGFloat = 28, top: CGFloat = 20

  /// The value picked. One that only shows under the pointer is shown as if it were there.
  var picked: () -> String = { "" }
  var guided: () -> Bool = { false }
  /// Something opened over the bar: its words would show through the glass.
  var isBarCovered: () -> Bool = { false }
  private(set) var guides: [SpacingGuide] = []
  private var pointer: CGPoint?
  private var given: CGPoint?
  private var selectedCount = 0
  private var isSelected = false

  /// The Paid column, with its ring, is dropped at this width.
  let tokens: [Token] = AppTokens.DocRow.all.filter { ![AppTokens.DocRow.ring, AppTokens.DocRow.ringGap].contains($0) }
    + AppTokens.DocTable.all + AppTokens.SectionHeader.all
    + AppTokens.TableHeader.all + AppTokens.SelectionBar.all + [AppTokens.Page.panelRadius, AppTokens.Page.hairline]

  init(_ env: StoryEnvironment) {
    self.env = env
    func table(_ n: Int, _ docs: [Doc], _ label: SectionLabel) -> StoryTable {
      let table = StoryTable(env, story: "tables.\(n)", docs: docs, label: label, limit: Self.limit)
      table.setWidth(Self.width)
      return table
    }
    // Enough for a full batch to leave some behind, when Show less and Show more are side by side.
    tables = [
      table(0, Array(env.docs.prefix(9)), SectionLabel(title: "Overdue", subtitle: "Previous 30 days")),
      table(1, Array(env.docs.dropFirst(9).prefix(1)), SectionLabel(title: "Week", subtitle: "7 days")),
    ]
    bar = SelectionBarStory(env)
    bar.set("behind", to: Double(StoryBackdrop.canvas.rawValue))
  }

  // MARK: Layout

  private func frames(in box: CGRect) -> [GroupFrame] {
    var top = box.minY + Self.top
    return tables.map { table in
      let frame = GroupFrame(top: top, width: Self.width, x: box.minX + Self.margin, rows: table.shownCount,
                             hasMore: table.docs.count > Self.limit)
      top += frame.fullHeight
      return frame
    }
  }

  var size: CGSize {
    let foot = frames(in: .zero).last?.tray.maxY ?? 0
    return CGSize(width: Self.width + 2 * Self.margin, height: foot + SelectionBarLayout.dockedPanelPadding)
  }

  // MARK: Drawing

  func draw(_ ctx: RenderContext, in box: CGRect, pointer: CGPoint?) {
    ctx.addRect(box, radiusPt: Theme.panelRadius, fill: Theme.canvas, border: Theme.hairline, borderWidthPt: Theme.hairlineWidth)
    let frames = frames(in: box)
    for (table, frame) in zip(tables, frames) {
      // A story's table starts 20 pt down its stage, and scrolls if the stage is too short for it.
      table.draw(in: ctx, stage: CGRect(x: box.minX, y: frame.top - 20, width: box.width, height: frame.fullHeight + 40))
    }
    if !isSelected {
      isSelected = true
      for (table, frame) in zip(tables, frames) where table.shownCount > 0 {
        table.press(at: CGPoint(x: frame.row(0).minX + 4, y: frame.row(0).midY))
      }
    }
    point(at: self.pointer ?? pose(frames))
    let count = tables.reduce(0) { $0 + $1.selectedCount }
    if count != selectedCount {
      selectedCount = count
      if count > 0 { bar.set("count", to: Double(count)) } else { bar.set("shown", to: 0) }
    }
    if !isBarCovered() { drawBar(ctx, box) }
    guides = guided() ? guides(frames, in: box, ctx) : []
    guides.forEach { draw(ctx, $0) }
  }

  private func drawBar(_ ctx: RenderContext, _ box: CGRect) {
    let height = SelectionBarLayout.height, middle = box.maxY - SelectionBarLayout.bottomInset - height / 2
    bar.draw(in: ctx, stage: CGRect(x: box.minX, y: middle - height, width: box.width, height: 2 * height), pointer: nil)
  }

  /// Where the pointer would have to be for the picked value to show.
  private func pose(_ frames: [GroupFrame]) -> CGPoint? {
    guard let frame = frames.first else { return nil }
    switch picked() {
    case AppTokens.DocTable.moreRadius.name: return frame.more.map { CGPoint(x: $0.midX, y: $0.midY) }
    case AppTokens.TableHeader.tabRadius.name, AppTokens.TableHeader.tabEdgeRadius.name, AppTokens.TableHeader.glyph.name,
         AppTokens.TableHeader.glyphRadius.name, AppTokens.TableHeader.glyphGap.name:
      return CGPoint(x: frame.headerRow.minX + 60, y: frame.headerRow.midY)
    case AppTokens.DocRow.menuRadius.name:
      let button = DocTableScene.menuButton(in: frame.row(max(0, frame.rowCount - 1)))
      return CGPoint(x: button.midX, y: button.midY)
    case AppTokens.DocRow.radius.name:
      let row = frame.row(max(0, frame.rowCount - 1))
      return CGPoint(x: row.midX, y: row.midY)
    default: return nil
    }
  }

  private func point(at p: CGPoint?) {
    guard p != given else { return }
    given = p
    tables.forEach { $0.pointerMoved(to: p) }
  }

  /// Brings back whatever has to be there for `name` to show.
  func reveal(_ name: String) {
    if AppTokens.SelectionBar.all.contains(where: { $0.name == name }) { bar.set("count", to: Double(max(1, selectedCount))) }
    if name == AppTokens.DocTable.moreButtonGap.name, tables[0].shownCount <= Self.limit { tables[0].showMore() }
  }

  // MARK: Guides

  private static let tagHeight: CGFloat = 14

  private func guides(_ frames: [GroupFrame], in box: CGRect, _ ctx: RenderContext) -> [SpacingGuide] {
    typealias M = DocTableMetrics
    guard frames.count == 2 else { return [] }
    var guides: [SpacingGuide] = []
    enum Place { case left(CGFloat), right(CGFloat), at(CGFloat, CGFloat) }
    func add(_ token: Token, _ band: CGRect, _ place: Place, grows: CGVector) {
      let width = ctx.atlas.measureWidth(text: Self.number(token), role: .systemMedium, sizePt: 10) + 8
      let middle: CGPoint = switch place {
      case .left(let y): CGPoint(x: box.minX + Self.margin / 2, y: y)
      case .right(let y): CGPoint(x: box.maxX - Self.margin / 2, y: y)
      case .at(let x, let y): CGPoint(x: x, y: y)
      }
      guides.append(SpacingGuide(token: token, band: band, tag: CGRect(
        x: (middle.x - width / 2).rounded(), y: (middle.y - Self.tagHeight / 2).rounded(), width: width, height: Self.tagHeight),
        grows: grows))
    }
    let right = CGVector(dx: 1, dy: 0), left = CGVector(dx: -1, dy: 0), down = CGVector(dx: 0, dy: 1)
    let first = frames[0], last = frames[1], row = first.row(0), tray = first.tray, card = first.card

    add(AppTokens.SectionHeader.inset, CGRect(x: first.label.minX, y: first.label.minY, width: M.labelInset, height: first.label.height),
        .left(first.label.midY), grows: right)
    add(AppTokens.SectionHeader.gapBelow, CGRect(x: tray.minX, y: first.label.maxY, width: tray.width, height: M.labelGap),
        .right(first.label.maxY + M.labelGap / 2), grows: down)
    add(AppTokens.DocTable.trayInset, CGRect(x: tray.minX, y: card.minY, width: M.trayInset, height: card.height),
        .left(row.midY), grows: right)
    add(AppTokens.DocTable.cardPadding, CGRect(x: card.minX, y: row.minY, width: M.cardPadding, height: card.maxY - row.minY - M.cardPadding),
        .left(row.midY + max(M.rowHeight, 18)), grows: right)
    add(AppTokens.DocRow.moreInset, CGRect(x: row.maxX - M.moreIconRight, y: row.minY, width: M.moreIconRight, height: row.height),
        .right(row.midY), grows: left)
    if let more = first.more {
      add(AppTokens.DocTable.moreGap, CGRect(x: more.minX, y: card.maxY, width: more.width, height: M.moreGap),
          .right(card.maxY + M.moreGap / 2), grows: down)
    }
    add(AppTokens.DocTable.gapBelow, CGRect(x: tray.minX, y: tray.maxY, width: tray.width, height: M.groupBottom),
        .right(tray.maxY + max(M.groupBottom / 2, 8)), grows: down)
    let lastRow = last.row(last.rowCount - 1)
    let avatarEnd = last.tracksX + M.cellPadding(.client) + M.avatar
    add(AppTokens.DocRow.avatarGap, CGRect(x: avatarEnd, y: lastRow.minY, width: M.avatarGap, height: last.tray.maxY - lastRow.minY),
        .at(avatarEnd + M.avatarGap / 2, last.tray.maxY + 9), grows: right)

    guard selectedCount > 0, !isBarCovered() else { return guides }
    typealias B = SelectionBarLayout
    let bar = B(count: B.countText(selectedCount), panel: box, measurer: env.measurer), above = bar.bar.minY - 9
    let actions = bar.frame(HitID.selectionActions), floating = bar.tray.kind
    let countPadding = AppTokens.SelectionBar.countPadding.cg
    func tall(_ x: CGFloat, _ width: CGFloat) -> CGRect { CGRect(x: x, y: bar.bar.minY, width: width, height: bar.bar.height) }
    add(AppTokens.SelectionBar.countPadding, tall(actions.minX - countPadding, countPadding),
        .at(actions.minX - countPadding / 2, above), grows: left)
    add(AppTokens.SelectionBar.gap, tall(actions.maxX, floating.gap), .at(actions.maxX + floating.gap / 2, above), grows: right)
    add(AppTokens.SelectionBar.padding, tall(bar.bar.maxX - floating.padding, floating.padding),
        .at(bar.bar.maxX - floating.padding / 2, above), grows: left)
    add(AppTokens.SelectionBar.buttonPadding, tall(actions.minX, floating.pillPadding),
        .at(actions.minX + floating.pillPadding / 2, above - Self.tagHeight - 2), grows: right)
    add(AppTokens.SelectionBar.bottomInset, CGRect(x: bar.bar.midX - 40, y: bar.bar.maxY, width: 80, height: B.bottomInset),
        .at(bar.bar.midX + 56, box.maxY - max(B.bottomInset / 2, 8)), grows: down)
    return guides
  }

  private static func number(_ token: Token) -> String { String(token.formatted(token.value).dropLast(token.unit.count + 1)) }

  private func draw(_ ctx: RenderContext, _ guide: SpacingGuide) {
    let isPicked = guide.token.name == picked()
    let color = isPicked ? DialStyle.focus : DisplayColor.srgb(0.93, 0.22, 0.5)
    // Above the bar's glass.
    ctx.addRect(guide.band, fill: SIMD4(color.x, color.y, color.z, isPicked ? 0.5 : 0.3), layer: .promotedCard)
    ctx.addRect(guide.tag, radiusPt: 4, fill: color, layer: .promotedCard)
    _ = ctx.drawText(Self.number(guide.token), xPt: Float(guide.tag.minX + 4),
                     yPt: DialStyle.top(centringCapsOn: guide.tag.midY, size: 10, scale: CGFloat(ctx.scale)),
                     role: .systemMedium, sizePt: 10, color: Theme.white, layer: .promotedCard)
  }

  // MARK: Input

  func pointerMoved(to point: CGPoint?) {
    pointer = point.flatMap { p in tables.contains { $0.contains(p) } ? p : nil }
    bar.pointerMoved(to: point)
  }
  func press(at point: CGPoint) { tables.forEach { $0.press(at: point) } }
  func advance(dtMs: Double) -> Bool {
    let moving = tables.reduce(false) { $1.advance(dtMs: dtMs) || $0 }
    return bar.advance(dtMs: dtMs) || moving
  }
  func tokensChanged() { tables.forEach { $0.tokensChanged() } }
  func leave() { pointerMoved(to: nil) }
}

/// Corners that sit inside one another, drawn large: a table's tray, card and row, and a glass menu
/// with its pill. A corner runs side by side with the one round it when it's rounded by that much
/// less than it, so a pair that doesn't match is marked.
@MainActor
final class CornersPiece: DrawnPiece {
  let info = StoryInfo(id: "cornersPiece", name: "Nested corners", tier: .system, description: "Corners inside corners.")
  var showsTable: () -> Bool = { true }
  var showsGlass: () -> Bool = { false }

  /// One corner, and what it should be to match the one round it.
  struct Corner: Equatable {
    let name: String
    let radius: Double
    /// Nil for the outermost.
    let fits: Double?
    var matches: Bool { fits.map { abs($0 - radius) < 0.01 } ?? true }
  }

  static var table: [Corner] {
    typealias T = AppTokens.DocTable
    let row = AppTokens.DocRow.radius
    return [
      Corner(name: "Tray", radius: T.trayRadius.value, fits: nil),
      Corner(name: "Card", radius: T.cardRadius.value, fits: max(0, T.trayRadius.value - T.trayInset.value)),
      Corner(name: "Row", radius: row.value, fits: max(0, T.cardRadius.value - T.cardPadding.value)),
    ]
  }

  /// A menu's pill is a capsule, so its height sets its corner.
  static var menu: [Corner] {
    let radius = AppTokens.Menu.radius.value
    return [
      Corner(name: "Menu", radius: radius, fits: nil),
      Corner(name: "Pill", radius: AppTokens.Menu.rowHeight.value / 2, fits: max(0, radius - Double(MenuLayout.inset))),
    ]
  }

  let tokens: [Token] = [
    AppTokens.DocTable.trayRadius, AppTokens.DocTable.cardRadius, AppTokens.DocRow.radius, AppTokens.Menu.radius,
    AppTokens.DocTable.trayInset, AppTokens.DocTable.cardPadding, AppTokens.Menu.rowHeight,
  ]
  /// What it shows with these toggles on.
  var shown: [Token] {
    let glass = [AppTokens.Menu.radius, AppTokens.Menu.rowHeight]
    return tokens.filter { glass.contains($0) ? showsGlass() : showsTable() }
  }

  private static let figure = CGSize(width: 264, height: 140), space: CGFloat = 12
  var size: CGSize {
    let count = CGFloat([showsTable(), showsGlass()].count { $0 })
    return CGSize(width: Self.figure.width, height: max(1, count) * (Self.figure.height + Self.space) - Self.space)
  }

  func draw(_ ctx: RenderContext, in box: CGRect, pointer: CGPoint?) {
    var figure = CGRect(origin: box.origin, size: Self.figure)
    if showsTable() {
      drawTable(ctx, figure)
      figure.origin.y += Self.figure.height + Self.space
    }
    if showsGlass() { drawMenu(ctx, figure) }
  }

  private static let mismatch = AppTokens.Palette.overdue

  private func drawTable(_ ctx: RenderContext, _ figure: CGRect) {
    ctx.addRect(figure, radiusPt: 12, fill: Theme.canvas, border: Theme.hairline, borderWidthPt: Theme.hairlineWidth)
    let window = CGRect(x: figure.minX + 12, y: figure.minY + 12, width: 132, height: figure.height - 13)
    let corners = Self.table, scale: CGFloat = 6
    let insets = [0, DocTableMetrics.trayInset, DocTableMetrics.cardPadding]
    let fills = [Theme.tray, Theme.card, Theme.rowHover]
    ctx.withClip(window) {
      var inset: CGFloat = 0
      for (i, corner) in corners.enumerated() {
        inset += insets[i]
        // Far larger than its window, so only the one corner shows.
        let rect = CGRect(x: window.minX + inset * scale, y: window.minY + inset * scale, width: 600, height: 600)
        ctx.addRect(rect, radiusPt: Float(corner.radius * scale), fill: fills[i], border: DialStyle.borderHover, borderWidthPt: 1)
        if let fits = corner.fits, !corner.matches {
          ctx.addRect(rect, radiusPt: Float(fits * scale), fill: .zero, border: Self.mismatch.value, borderWidthPt: 1.5)
        }
      }
    }
    labels(ctx, corners, x: figure.minX + 156, midY: figure.midY)
  }

  private func drawMenu(_ ctx: RenderContext, _ figure: CGRect) {
    ctx.addRect(figure, radiusPt: 12, fill: Theme.canvas, border: Theme.hairline, borderWidthPt: Theme.hairlineWidth)
    let corners = Self.menu, inset = MenuLayout.inset
    // A menu of one row, as large as there's room for.
    let height = AppTokens.Menu.rowHeight.cg + 2 * inset, scale = min(3, (figure.height - 32) / height)
    let panel = CGRect(x: figure.minX + 14, y: figure.midY - height * scale / 2, width: 124, height: height * scale)
    let radius = min(CGFloat(corners[0].radius) * scale, panel.height / 2)
    Chrome.glass(ctx, panel, radius: radius, style: GlassSurface.menuPanel.style)
    let pill = panel.insetBy(dx: inset * scale, dy: inset * scale)
    let layer = Chrome.glassFaces(ctx, [pill], surface: .menuHighlight, onHouse: true)
    if let fits = corners[1].fits, !corners[1].matches {
      ctx.addRect(pill, radiusPt: Float(min(fits * scale, pill.height / 2)), fill: .zero, border: Self.mismatch.value,
                  borderWidthPt: 1.5, layer: layer)
    }
    labels(ctx, corners, x: figure.minX + 156, midY: figure.midY)
  }

  private func labels(_ ctx: RenderContext, _ corners: [Corner], x: CGFloat, midY: CGFloat) {
    let step: CGFloat = 34, top = midY - step * CGFloat(corners.count - 1) / 2
    func text(_ s: String, _ y: CGFloat, _ size: CGFloat, _ color: SIMD4<Float>) {
      _ = ctx.drawText(s, xPt: Float(x), yPt: DialStyle.top(centringCapsOn: y, size: size, scale: CGFloat(ctx.scale)),
                       role: .systemMedium, sizePt: size, color: color)
    }
    for (i, corner) in corners.enumerated() {
      let y = (top + step * CGFloat(i)).rounded()
      text("\(corner.name) \(Self.number(corner.radius))", y - 7, 13, DialStyle.textPrimary)
      let note = corner.fits.map { corner.matches ? "Matches" : "\(Self.number($0)) would match" } ?? "Outermost"
      text(note, y + 8, 11, corner.matches ? DialStyle.textSecondary : Self.mismatch.value)
    }
  }

  private static func number(_ v: Double) -> String { v == v.rounded() ? "\(Int(v))" : String(format: "%.1f", v) }
}
