import CoreGraphics
import Foundation
import ZeroKitCore
import ZeroKitUIAdapter

/// A piece a view draws itself, and what Color's canvas draws besides the app's own components: the palette in a strip, a colour as
/// glass, and the fills of a table stacked up. Each says which colours and strengths it `paints`, so
/// picking one outlines it.
@MainActor
protocol DrawnPiece: ComponentStory {
  var size: CGSize { get }
  func draw(_ ctx: RenderContext, in box: CGRect, pointer: CGPoint?)
}

extension DrawnPiece {
  var controls: [StoryControl] { [] }
  func set(_ key: String, to value: Double) {}

  func contentBounds(in stage: CGRect) -> CGRect? {
    CGRect(x: (stage.midX - size.width / 2).rounded(), y: (stage.midY - size.height / 2).rounded(),
           width: size.width, height: size.height)
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    draw(ctx, in: contentBounds(in: stage)!, pointer: pointer)
  }
}

@MainActor
private func caption(_ ctx: RenderContext, _ text: String, x: CGFloat, midY: CGFloat, size: CGFloat = 11,
                     color: SIMD4<Float> = DialStyle.textSecondary, layer: RenderLayer = .baseChrome) {
  _ = ctx.drawText(text, xPt: Float(x.rounded()),
                   yPt: DialStyle.top(centringCapsOn: midY, size: size, scale: CGFloat(ctx.scale)),
                   role: .systemMedium, sizePt: size, color: color, layer: layer)
}

/// The colours in one strip, and under them the strengths of ink and white as ramps, faintest first.
/// Both wrap. Pressing a chip picks it.
@MainActor
final class SwatchPiece: DrawnPiece {
  let info = StoryInfo(id: "swatchPiece", name: "Swatches", tier: .system, description: "The palette.")
  private let env: StoryEnvironment
  /// The colour or strength picked in the panel, to ring its chip.
  var picked: () -> String = { "" }
  var pick: (String) -> Void = { _ in }
  private lazy var controls_ = env.pageControls(info.id) { [unowned self] in pick($0) }

  init(_ env: StoryEnvironment) { self.env = env }

  private static let chip: CGFloat = 28, step: CGFloat = 34, perRow = 17
  private static let colorRow: CGFloat = 40, strengthRow: CGFloat = 52
  private static func rows(_ count: Int) -> CGFloat { CGFloat((count + perRow - 1) / perRow) }
  private static var strengthsTop: CGFloat { 10 + rows(AppTokens.namedColors.count) * colorRow }
  var size: CGSize {
    CGSize(width: CGFloat(Self.perRow) * Self.step + 12,
           height: Self.strengthsTop + Self.rows(AppTokens.strengths.count) * Self.strengthRow + 26)
  }

  /// By the saved value, so a chip doesn't move from under a slider being dragged.
  private var ramp: [Token] {
    let saved = TokenLibrary.shared.saved
    return AppTokens.strengths.enumerated().sorted {
      (saved[$0.element.name] ?? $0.element.fallback, $0.offset) < (saved[$1.element.name] ?? $1.element.fallback, $1.offset)
    }.map(\.element)
  }

  func draw(_ ctx: RenderContext, in box: CGRect, pointer: CGPoint?) {
    ctx.addRect(box, radiusPt: 12, fill: Theme.canvas, border: Theme.hairline, borderWidthPt: Theme.hairlineWidth)
    var named: String?
    func chip(_ paint: StoryPaint, at origin: CGPoint) {
      let rect = CGRect(origin: origin, size: CGSize(width: Self.chip, height: Self.chip))
      ctx.addRect(rect, radiusPt: 7, fill: paint.swatch, border: Theme.hairline, borderWidthPt: Theme.hairlineWidth)
      if paint.name == picked() {
        ctx.addRect(rect.insetBy(dx: -3, dy: -3), radiusPt: 9, fill: .zero, border: DialStyle.focus, borderWidthPt: 1.5)
      }
      if pointer.map(rect.contains) == true { named = paint.label }
      controls_.button(ctx, id: paint.name, rect: rect, label: paint.label)
    }
    for (i, color) in AppTokens.namedColors.enumerated() {
      chip(.color(color), at: CGPoint(x: box.minX + 9 + CGFloat(i % Self.perRow) * Self.step,
                                      y: box.minY + 10 + CGFloat(i / Self.perRow) * Self.colorRow))
    }
    for (i, strength) in ramp.enumerated() {
      let origin = CGPoint(x: box.minX + 9 + CGFloat(i % Self.perRow) * Self.step,
                           y: box.minY + Self.strengthsTop + CGFloat(i / Self.perRow) * Self.strengthRow)
      chip(.strength(strength), at: origin)
      let value = "\(Int((strength.value * 100).rounded()))%"
      let width = ctx.atlas.measureWidth(text: value, role: .systemMedium, sizePt: 10)
      caption(ctx, value, x: origin.x + (Self.chip - width) / 2, midY: origin.y + Self.chip + 9, size: 10)
    }
    let name = named ?? AppTokens.namedColors.first { $0.name == picked() }?.label
      ?? AppTokens.strengths.first { $0.name == picked() }?.label ?? ""
    caption(ctx, name, x: box.minX + 10, midY: box.maxY - 14, size: 12, color: DialStyle.textPrimary)
  }
}

extension PageControls {
  /// A part of a picture that can be pressed.
  func button(_ ctx: RenderContext, id: String, rect: CGRect, label: String) {
    button(ctx, id: id, frame: rect, label: label)
  }
}

/// The picked colour as a tint on the three built-in presets, over a backdrop. Trying it here
/// never touches the app.
@MainActor
final class TintPiece: DrawnPiece {
  let info = StoryInfo(id: "tintPiece", name: "Glass", tier: .system, description: "The picked colour as a tint.")
  /// The picked colour, or nil when a strength is picked: each preset shows its own tint then.
  var color: () -> ColorToken? = { nil }
  var backdrop: () -> CanvasBackdrop? = { nil }
  let size = CGSize(width: 480, height: 132)

  func draw(_ ctx: RenderContext, in box: CGRect, pointer: CGPoint?) {
    if let backdrop = backdrop() {
      backdrop.draw(ctx, in: box)
    } else {
      ctx.addRect(box, radiusPt: 12, fill: Theme.canvas, border: Theme.hairline, borderWidthPt: Theme.hairlineWidth)
    }
    let width = (box.width - 16 * 4) / 3
    for (i, preset) in GlassPreset.builtIns.enumerated() {
      guard var style = GlassPresetLibrary.shared.preset(preset.id)?.style else { continue }
      if let color = color() { style.tintColor = color.name }
      let face = CGRect(x: box.minX + 16 + CGFloat(i) * (width + 16), y: box.minY + 16, width: width, height: 68)
      Chrome.glass(ctx, face, radius: 20, style: style.resolved)
      let textWidth = ctx.atlas.measureWidth(text: preset.name, role: .systemMedium, sizePt: 13)
      // Its name under it, where no tint can hide it.
      let name = CGRect(x: face.midX - textWidth / 2 - 8, y: face.maxY + 12, width: textWidth + 16, height: 22)
      ctx.addRect(name, radiusPt: 11, fill: SIMD4(1, 1, 1, 0.85), layer: .promotedCard)
      caption(ctx, preset.name, x: name.minX + 8, midY: name.midY, size: 13, color: Theme.ink, layer: .promotedCard)
    }
  }
}

/// Tray, card, stripe, hover and selected, stacked as a table stacks them, and under them the white
/// a row's menu button, Show more and a selection bar button take under the pointer. Beside
/// the tray's name, the focused search field's edge and a paid ring.
@MainActor
final class FillsPiece: DrawnPiece {
  let info = StoryInfo(id: "fillsPiece", name: "Fills", tier: .system, description: "A table's fills, stacked.")
  let size = CGSize(width: 240, height: 194)
  var paints: [StoryPaint] {
    typealias P = AppTokens.Palette
    return [.color(P.ink), .color(P.canvas), .color(P.selected), .strength(P.tray), .strength(P.card),
            .strength(P.stripe), .strength(P.hairline), .strength(P.ringTrack), .color(P.overdue)]
  }

  func draw(_ ctx: RenderContext, in box: CGRect, pointer: CGPoint?) {
    ctx.addRect(box, radiusPt: 15, fill: Theme.canvas)
    ctx.addRect(box, radiusPt: 15, fill: Theme.tray, border: Theme.hairline, borderWidthPt: Theme.hairlineWidth)
    caption(ctx, "Tray", x: box.minX + 12, midY: box.minY + 14)
    typealias S = AppTokens.States
    let hover = PartState(hover: 1)
    let search = CGRect(x: box.minX + 92, y: box.minY + 4, width: 114, height: 20)
    ctx.addRect(search, radiusPt: 10, fill: .zero, border: Theme.ink(S.searchField.look(PartState(focus: 1)).edge),
                borderWidthPt: Theme.hairlineWidth)
    caption(ctx, "Search, focused", x: search.minX + 12, midY: search.midY, color: Theme.secondaryInk)
    RowParts.ring(ctx, center: CGPoint(x: box.maxX - 17, y: box.minY + 14), fraction: 0.35)
    let card = CGRect(x: box.minX + 3, y: box.minY + 28, width: box.width - 6, height: box.height - 70)
    ctx.addRect(card, radiusPt: 12, fill: Theme.card, border: Theme.hairline, borderWidthPt: Theme.hairlineWidth)
    let rows: [(String, SIMD4<Float>)] = [("Card", .zero), ("Stripe", Theme.stripe), ("Hover", Theme.rowHover),
                                          ("Selected", Theme.selectedTint)]
    for (i, row) in rows.enumerated() {
      let rect = CGRect(x: card.minX + 2, y: card.minY + 2 + CGFloat(i) * 30, width: card.width - 4, height: 30)
      if row.1.w > 0 { ctx.addRect(rect, radiusPt: 10, fill: row.1) }
      caption(ctx, row.0, x: rect.minX + 10, midY: rect.midY, size: 12, color: Theme.secondaryInk)
    }
    // On a hovered row's fill, where the white shows.
    let strip = CGRect(x: box.minX + 3, y: card.maxY + 4, width: box.width - 6, height: 35)
    ctx.addRect(strip, radiusPt: 10, fill: Theme.rowHover)
    func wash(_ name: String, x: CGFloat, width: CGFloat, radius: CGFloat, fill: SIMD4<Float>, edged: Bool = false) {
      let rect = CGRect(x: strip.minX + x, y: strip.midY - 14, width: width, height: 28)
      ctx.addRect(rect, radiusPt: Float(radius), fill: fill, border: edged ? Theme.hairline : .zero,
                  borderWidthPt: edged ? Theme.hairlineWidth : 0)
      let text = ctx.atlas.measureWidth(text: name, role: .systemMedium, sizePt: 11)
      caption(ctx, name, x: rect.midX - text / 2, midY: rect.midY, color: Theme.secondaryInk)
    }
    wash("Menu", x: 6, width: 54, radius: AppTokens.DocRow.menuRadius.cg, fill: Theme.white(S.rowMenu.look(hover).white))
    wash("Show more", x: 68, width: 84, radius: DocTableMetrics.moreRadius, fill: Theme.white(S.more.look(hover).white), edged: true)
    wash("Actions", x: 160, width: 68, radius: 14, fill: Theme.white(S.selectionButton.look(hover).white))
  }
}

/// The rail's parts: a section, the current one with the keyboard on it, your avatar, and a client's avatar as it shows
/// before its picture is painted.
@MainActor
final class RailPiece: DrawnPiece {
  let info = StoryInfo(id: "railPiece", name: "Rail", tier: .system, description: "The rail and the avatars.")
  let size = CGSize(width: 52, height: 180)
  private let env: StoryEnvironment
  let tokens: [Token] = [AppTokens.Page.railRadius]
  let swaps = Swaps(inks: [AppTokens.Inks.railIcon])
  var paints: [StoryPaint] {
    typealias P = AppTokens.Palette
    return [.color(P.ink), .color(P.canvas), .color(P.avatarStart), .color(P.avatarEnd), .color(P.avatarFill),
            .strength(P.avatarEdge), .strength(P.avatarRing), .strength(P.hairline), .strength(P.focusRing)]
  }

  init(_ env: StoryEnvironment) { self.env = env }

  func draw(_ ctx: RenderContext, in box: CGRect, pointer: CGPoint?) {
    ctx.addRect(box, radiusPt: 12, fill: Theme.canvas, border: Theme.hairline, borderWidthPt: Theme.hairlineWidth)
    for (i, item) in [NavItem.clients, .invoices].enumerated() {
      let rect = CGRect(x: box.midX - 18, y: box.minY + 8 + CGFloat(i) * 42, width: 36, height: 36)
      ShellScene.item(ctx, item, in: rect, AppTokens.States.rail.look(PartState(isOn: i == 0)))
      if i == 0 {
        ctx.addRect(rect, radiusPt: Float(AppTokens.Page.railRadius.value), fill: .zero, border: Theme.focusRing,
                    borderWidthPt: Float(AppTokens.Page.focusWidth.value))
      }
    }
    let client = DocTableMetrics.avatar
    // No client has this id, so there is no picture: the backing shows.
    RowParts.avatar(ctx, env.avatars, "", in: CGRect(x: box.midX - client / 2, y: box.minY + 118 - client / 2,
                                                     width: client, height: client))
    ShellScene.account(ctx, in: CGRect(x: box.midX - 12, y: box.maxY - 36, width: 24, height: 24))
  }
}

/// Three rows of the app's own table, heading and all: one overdue, one paid and one still to come.
@MainActor
final class TablePiece: DrawnPiece {
  let info = StoryInfo(id: "tablePiece", name: "Table", tier: .system, description: "A heading and rows.")
  private let env: StoryEnvironment
  private let docs: [Doc]
  let swaps: Swaps
  let paints: [StoryPaint]
  let styles: [TextToken]

  init(_ env: StoryEnvironment, inks: [InkUse], paints: [StoryPaint], styles: [TextToken]) {
    self.styles = styles
    self.env = env
    swaps = Swaps(inks: inks)
    self.paints = paints
    let wanted: [(Doc) -> Bool] = [{ $0.tone == .due }, { $0.tone == .paid }, { $0.tone != .due && $0.tone != .paid }]
    docs = wanted.compactMap { env.docs.first(where: $0) }
  }

  var size: CGSize {
    let height = GroupFrame(top: 0, width: 680, x: 0, rows: docs.count, hasMore: false).fullHeight
    return CGSize(width: 680, height: height)
  }

  func draw(_ ctx: RenderContext, in box: CGRect, pointer: CGPoint?) {
    let selected = Set(docs.dropFirst().prefix(1).map(\.id))
    _ = env.drawRows(ctx, box, DocRowStoryState(docs: docs, selected: selected, selecting: true, hovered: 2), nil)
  }
}
