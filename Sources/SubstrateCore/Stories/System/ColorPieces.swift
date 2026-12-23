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

/// The 11 colours in one strip, and the 19 ink strengths beside them as ramps, faintest first.
/// Pressing a chip picks it.
@MainActor
final class SwatchPiece: DrawnPiece {
  let info = StoryInfo(id: "swatchPiece", name: "Swatches", tier: .system, description: "The palette.")
  private let env: StoryEnvironment
  /// The colour or strength picked in the panel, to ring its chip.
  var picked: () -> String = { "" }
  var pick: (String) -> Void = { _ in }
  private lazy var controls_ = env.pageControls(info.id) { [unowned self] in pick($0) }

  init(_ env: StoryEnvironment) { self.env = env }

  private static let chip: CGFloat = 28, step: CGFloat = 34, perRow = 10
  var size: CGSize { CGSize(width: CGFloat(AppTokens.namedColors.count) * Self.step + 12, height: 180) }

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
    func chip(_ paint: Paint, at origin: CGPoint) {
      let rect = CGRect(origin: origin, size: CGSize(width: Self.chip, height: Self.chip))
      ctx.addRect(rect, radiusPt: 7, fill: paint.swatch, border: Theme.hairline, borderWidthPt: Theme.hairlineWidth)
      if paint.name == picked() {
        ctx.addRect(rect.insetBy(dx: -3, dy: -3), radiusPt: 9, fill: .zero, border: DialStyle.focus, borderWidthPt: 1.5)
      }
      if pointer.map(rect.contains) == true { named = paint.label }
      controls_.button(ctx, id: paint.name, rect: rect, label: paint.label)
    }
    for (i, color) in AppTokens.namedColors.enumerated() {
      chip(.color(color), at: CGPoint(x: box.minX + 9 + CGFloat(i) * Self.step, y: box.minY + 10))
    }
    for (i, strength) in ramp.enumerated() {
      let origin = CGPoint(x: box.minX + 9 + CGFloat(i % Self.perRow) * Self.step,
                           y: box.minY + 50 + CGFloat(i / Self.perRow) * 52)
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

/// Tray, card, stripe, hover and selected, stacked as a table stacks them.
@MainActor
final class FillsPiece: DrawnPiece {
  let info = StoryInfo(id: "fillsPiece", name: "Fills", tier: .system, description: "A table's fills, stacked.")
  let size = CGSize(width: 240, height: 194)
  var paints: [Paint] {
    typealias P = AppTokens.Palette
    return [.color(P.ink), .color(P.canvas), .color(P.selected), .strength(P.tray), .strength(P.card),
            .strength(P.stripe), .strength(P.rowHover), .strength(P.hairline)]
  }

  func draw(_ ctx: RenderContext, in box: CGRect, pointer: CGPoint?) {
    ctx.addRect(box, radiusPt: 15, fill: Theme.canvas)
    ctx.addRect(box, radiusPt: 15, fill: Theme.tray, border: Theme.hairline, borderWidthPt: Theme.hairlineWidth)
    caption(ctx, "Tray", x: box.minX + 12, midY: box.minY + 14)
    let card = CGRect(x: box.minX + 3, y: box.minY + 28, width: box.width - 6, height: box.height - 31)
    ctx.addRect(card, radiusPt: 12, fill: Theme.card, border: Theme.hairline, borderWidthPt: Theme.hairlineWidth)
    let rows: [(String, SIMD4<Float>)] = [("Card", .zero), ("Stripe", Theme.stripe), ("Hover", Theme.rowHover),
                                          ("Selected", Theme.selectedTint)]
    for (i, row) in rows.enumerated() {
      let rect = CGRect(x: card.minX + 2, y: card.minY + 2 + CGFloat(i) * 40, width: card.width - 4, height: 40)
      if row.1.w > 0 { ctx.addRect(rect, radiusPt: 10, fill: row.1) }
      caption(ctx, row.0, x: rect.minX + 10, midY: rect.midY, size: 12, color: Theme.secondaryInk)
    }
  }
}

/// Three rows of the app's own table, heading and all: one overdue, one paid and one still to come.
@MainActor
final class TablePiece: DrawnPiece {
  let info = StoryInfo(id: "tablePiece", name: "Table", tier: .system, description: "A heading and rows.")
  private let env: StoryEnvironment
  private let docs: [Doc]
  let swaps: Swaps
  let paints: [Paint]
  let styles: [TextToken]

  init(_ env: StoryEnvironment, inks: [InkUse], paints: [Paint], styles: [TextToken]) {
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
