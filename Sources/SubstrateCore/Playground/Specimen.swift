import CoreGraphics
import Foundation
import ZeroKitCore
import ZeroKitMotion
import ZeroKitStyle

/// What the playground shows of a token by itself: small in the grid, and large above what uses it.
@MainActor
struct Specimen {
  let ctx: RenderContext
  let box: CGRect
  /// In the grid: just enough to know it by.
  let isSmall: Bool
  /// In the strip, there's only room for a hint.
  private var isTiny: Bool { box.width < 60 }
  private var corner: Float { isTiny ? 7 : isSmall ? 9 : 14 }

  private static let words = "Invoice 1042"

  func draw(_ item: CatalogItem, _ preview: Preview, _ lanes: MotionLanes) {
    switch item.kind {
    case .color(let color): swatch(color.value)
    case .strength(let token): strength(StoryPaint.strength(token).swatch, isWhite: AppTokens.Palette.whites.contains(token))
    case .text(let style): text(style)
    case .size(let token): size(token, item)
    case .motion(let preset): if isSmall { curve(preset.spec) } else { lanes.draw(ctx, in: box) }
    case .icon(let icon): self.icon(icon, preview)
    case .glass(let id): glass(id)
    case .primitive(let primitive): _ = ctx.drawSymbol(primitive.symbol, centerXPt: Float(box.midX), centerYPt: Float(box.midY), pointSize: 20, role: .regular, color: Theme.ink(0.6))
    case .story(let story): parts(of: story)
    }
  }

  // MARK: Words

  private func words(_ words: String, _ style: TextStyle, midX: CGFloat, midY: CGFloat, _ color: SIMD4<Float>) {
    let width = style.width(words, ctx.atlas), room = box.width - (isTiny ? 4 : 24)
    ctx.drawText(words, xPt: Float((width > room ? box.minX + 12 : midX - width / 2).rounded()), yPt: Float(style.drawnTop(centringCapsOn: midY, scale: CGFloat(ctx.scale))),
                 role: style.role, sizePt: style.size, color: color, maxWidthPt: width > room ? room : nil, features: style.features)
  }

  private func text(_ token: TextToken) {
    let style = token.value
    if isSmall { return words("Aa", TextStyle(style.role, min(30, style.size * 1.6), tracking: style.features.trackingPt * 1.6), midX: box.midX, midY: box.midY, Theme.ink) }
    // Large, to see its shapes, and as it is.
    let zoom = min(4, (box.width - 48) / max(1, style.width(Self.words, ctx.atlas)), (box.height - 70) / style.size)
    let large = TextStyle(style.role, style.size * zoom, tracking: style.features.trackingPt * zoom, tabular: style.features.tabularFigures)
    words(Self.words, large, midX: box.midX, midY: box.midY - 18, Theme.ink)
    words("\(Self.words) · Due Jan 15 · $12,480.00", style, midX: box.midX, midY: box.maxY - 26, Theme.ink)
  }

  // MARK: Colours

  /// Squares under a colour that can be seen through.
  private func checks(_ box: CGRect, radius: Float) {
    ctx.addRect(box, radiusPt: radius, fill: Theme.white)
    let side: CGFloat = isSmall ? 8 : 14
    ctx.withClip(box) {
      for y in 0..<Int((box.height / side).rounded(.up)) {
        for x in stride(from: y % 2, to: Int((box.width / side).rounded(.up)), by: 2) {
          // The corners are round.
          let isEnd = (x == 0 || CGFloat(x + 1) * side >= box.width) && (y == 0 || CGFloat(y + 1) * side >= box.height)
          if isEnd { continue }
          ctx.addRect(CGRect(x: box.minX + CGFloat(x) * side, y: box.minY + CGFloat(y) * side, width: side, height: side), fill: Theme.ink(0.06))
        }
      }
    }
  }

  private func swatch(_ color: SIMD4<Float>) {
    if isSmall {
      if color.w < 0.999 { checks(box, radius: corner) }
      return ctx.addRect(box, radiusPt: corner, fill: color)
    }
    // The colour, then words in it on white, and on ink.
    let third = ((box.width - 24) / 4).rounded(), main = CGRect(x: box.minX, y: box.minY, width: box.width - third * 2 - 24, height: box.height)
    if color.w < 0.999 { checks(main, radius: 14) }
    ctx.addRect(main, radiusPt: 14, fill: color, border: Theme.ink(0.08), borderWidthPt: 1)
    for (i, ground) in [Theme.white, Theme.ink].enumerated() {
      let card = CGRect(x: main.maxX + 12 + CGFloat(i) * (third + 12), y: box.minY, width: third, height: box.height)
      ctx.addRect(card, radiusPt: 14, fill: ground, border: Theme.ink(0.08), borderWidthPt: 1)
      words("Aa", TextStyle(.semibold, 34), midX: card.midX, midY: card.midY, color)
    }
  }

  private func strength(_ color: SIMD4<Float>, isWhite: Bool) {
    if isWhite { ctx.addRect(box, radiusPt: corner, fill: Theme.canvas) }
    if isTiny { return ctx.addDot(CGPoint(x: box.midX, y: box.midY), radiusPt: 12, color: color) }
    if isSmall {
      let dot = CGRect(x: box.midX - 38, y: box.midY - 14, width: 28, height: 28)
      ctx.addRect(dot, radiusPt: 8, fill: color, border: Theme.ink(0.06), borderWidthPt: 1)
      return words("Aa", TextStyle(.medium, 20), midX: box.midX + 18, midY: box.midY, color)
    }
    let side = min(box.height - 40, 120), square = CGRect(x: box.midX - side - 40, y: box.midY - side / 2, width: side, height: side)
    ctx.addRect(square, radiusPt: 16, fill: color, border: Theme.ink(0.06), borderWidthPt: 1)
    words("Aa", TextStyle(.semibold, 56), midX: box.midX + side / 2 + 20, midY: box.midY, color)
  }

  // MARK: Sizes

  private func size(_ token: Token, _ item: CatalogItem) {
    let group = item.group
    let value = CGFloat(token.value), fill = Theme.ink(0.14), edge = Theme.ink(0.5), accent = DialStyle.focus
    // What isn't a length is its number.
    guard token.unit == "pt", group != .type, group != .motion else {
      return words(isTiny ? String(item.value.prefix { $0 != " " }) : item.value, TextStyle(.semibold, isTiny ? 12 : isSmall ? 17 : 52, tracking: isSmall ? 0 : -1), midX: box.midX, midY: box.midY, Theme.ink)
    }
    let room = CGSize(width: box.width - (isTiny ? 8 : isSmall ? 24 : 80), height: box.height - (isTiny ? 14 : isSmall ? 20 : 48))
    switch group {
    case .radius:
      // One corner, close enough to see its curve.
      let zoom = isSmall ? 1.5 : max(1, min(6, room.height / max(1, value) * 0.7)), side = min(room.width, room.height)
      let corner = CGRect(x: box.midX - side / 2, y: box.midY - side / 2, width: side * 2, height: side * 2)
      ctx.withClip(CGRect(x: corner.minX - 1, y: corner.minY - 1, width: side + 1, height: side + 1)) {
        ctx.addRect(corner, radiusPt: Float(min(side, value * zoom)), fill: Theme.ink(0.06), border: edge, borderWidthPt: isSmall ? 1.5 : 2)
      }
    case .spacing:
      let gap = abs(value), zoom = min(isSmall ? 2 : 6, max(0.1, (room.width - (isTiny ? 16 : 40)) / max(1, gap))), width = max(1, gap * zoom), height = min(room.height, isSmall ? 28 : 110)
      let block = isTiny ? 8.0 : isSmall ? 18.0 : 70.0, y = box.midY - height / 2
      ctx.addRect(CGRect(x: box.midX - width / 2 - block, y: y, width: block, height: height), radiusPt: isSmall ? 4 : 10, fill: fill)
      ctx.addRect(CGRect(x: box.midX + width / 2, y: y, width: block, height: height), radiusPt: isSmall ? 4 : 10, fill: fill)
      ctx.addRect(CGRect(x: box.midX - width / 2, y: y, width: width, height: height), fill: SIMD4(accent.x, accent.y, accent.z, 0.18))
    default:
      let isTall = token.name.lowercased().contains("height"), length = isTall ? room.height : room.width
      let zoom = min(isSmall ? 1 : 4, length / max(1, value)), long = max(1, value * zoom), short: CGFloat = isTiny ? 12 : isSmall ? 22 : 72
      let bar = isTall ? CGRect(x: box.midX - short, y: box.midY - long / 2, width: short * 2, height: long) : CGRect(x: box.midX - long / 2, y: box.midY - short / 2, width: long, height: short)
      ctx.addRect(bar, radiusPt: Float(min(8, min(bar.width, bar.height) / 2)), fill: fill)
      let ends = isTall ? [bar.minY, bar.maxY] : [bar.minX, bar.maxX]
      for end in ends {
        ctx.addRect(isTall ? CGRect(x: bar.minX, y: end - 0.75, width: bar.width, height: 1.5) : CGRect(x: end - 0.75, y: bar.minY, width: 1.5, height: bar.height), fill: accent)
      }
    }
  }

  // MARK: The rest

  private func curve(_ spec: MotionSpec) {
    let plot = box.insetBy(dx: max(isTiny ? 5 : 12, (box.width - 72) / 2), dy: isTiny ? 10 : 14), count = 40
    let samples: [Double] = switch spec.kind {
    case .tween(_, let ease): (0...count).map { ease.function(Double($0) / Double(count)) }
    case .spring(let p): p.curve.samples
    case .inertia, .instant: [0, 1]
    }
    let points = samples.enumerated().map { i, v in CGPoint(x: plot.minX + plot.width * CGFloat(i) / CGFloat(samples.count - 1), y: plot.maxY - plot.height * CGFloat(v)) }
    ctx.addPolyline(points, widthPt: 2, color: Theme.ink)
  }

  private func icon(_ icon: CatalogIcon, _ preview: Preview) {
    guard !isSmall else { return ctx.draw(Symbol(icon.symbol, size: icon.size * 1.25), center: CGPoint(x: box.midX, y: box.midY), color: Theme.ink) }
    let color = preview.iconInks[preview.iconInk].color, isLight = preview.iconInks[preview.iconInk].isLight
    if isLight { ctx.addRect(box, radiusPt: 14, fill: Theme.ink) }
    ctx.draw(Symbol(icon.symbol, size: CGFloat(preview.iconSize)), center: CGPoint(x: box.midX, y: box.midY - 28), color: color)
    // The sizes the app has room for.
    let sizes: [CGFloat] = [12, 14, 16, 20, 24, 32], step: CGFloat = 56, left = box.midX - step * CGFloat(sizes.count - 1) / 2
    for (i, size) in sizes.enumerated() {
      let x = left + CGFloat(i) * step
      ctx.draw(Symbol(icon.symbol, size: size), center: CGPoint(x: x, y: box.maxY - 62), color: color)
      words("\(Int(size))", TextStyle(.regular, 11), midX: x, midY: box.maxY - 28, isLight ? Theme.white(0.6) : Theme.ink(0.42))
    }
  }

  private func glass(_ id: String) {
    guard let preset = GlassPresetLibrary.shared.preset(id) else { return }
    ctx.addRect(box, radiusPt: corner, fill: DisplayColor.oklch(0.80, 0.13, 250), fillBottom: DisplayColor.oklch(0.90, 0.10, 40), gradientAxis: 2)
    let face = isTiny ? CGSize(width: 28, height: 20) : CGSize(width: 76, height: 38)
    if !isTiny { words("Glass bends it", TextStyle(.semibold, 15), midX: box.midX, midY: box.midY, Theme.ink) }
    Chrome.glass(ctx, CGRect(x: box.midX - face.width / 2, y: box.midY - face.height / 2, width: face.width, height: face.height), radius: isTiny ? 8 : 14, style: preset.style.resolved)
  }

  /// What a component is drawn in: its colours, or its text.
  private func parts(of story: any ComponentStory) {
    let swatches = story.paints.map(\.swatch).prefix(isTiny ? 3 : 5)
    guard !swatches.isEmpty else {
      let style = story.styles.first?.value
      return words(style == nil ? "—" : "Aa", TextStyle(style?.role ?? .regular, 20), midX: box.midX, midY: box.midY, Theme.ink(0.7))
    }
    let size: CGFloat = isTiny ? 16 : 26, step: CGFloat = isTiny ? 9 : 18, width = size + step * CGFloat(swatches.count - 1)
    for (i, color) in swatches.enumerated() {
      let dot = CGRect(x: box.midX - width / 2 + CGFloat(i) * step, y: box.midY - size / 2, width: size, height: size)
      ctx.addRect(dot.insetBy(dx: -1.5, dy: -1.5), radiusPt: Float(size / 2 + 1.5), fill: Theme.white)
      ctx.addRect(dot, radiusPt: Float(size / 2), fill: color, border: Theme.ink(0.1), borderWidthPt: 1)
    }
  }
}

/// How the playground shows things. None of it is saved.
@MainActor
final class Preview {
  let glass = GlassBench()
  /// How fast motion plays.
  var speed = 1.0
  var iconSize = 96.0
  var iconInk = 0
  var iconInks: [(name: String, color: SIMD4<Float>, isLight: Bool)] {
    [("Ink", Theme.ink, false), ("Quiet", Theme.ink(0.5), false), ("White", Theme.white, true)]
  }
}

/// Move, scale, fade and colour on plain shapes, all on one transition.
@MainActor
final class MotionLanes {
  private var progress = MotionValue(0)
  private var isForward = false

  /// To the other end, from wherever they are.
  func play(_ spec: MotionSpec) {
    isForward.toggle()
    progress.animate(to: isForward ? 1 : 0, spec: spec)
  }

  func advance(dtMs: Double) -> Bool { progress.advance(dtMs: dtMs) }

  func draw(_ ctx: RenderContext, in rect: CGRect) {
    let v = progress.value, part = min(1, max(0, v)), height = rect.height / 4, name = TextStyle(.regular, 12)
    let body = CGRect(x: rect.minX + 76, y: rect.minY, width: rect.width - 92, height: rect.height), side = min(height - 10, 34)
    ctx.withClip(rect) {
      for (i, words) in ["Move", "Scale", "Fade", "Color"].enumerated() {
        let midY = rect.minY + height * (CGFloat(i) + 0.5), middle = CGRect(x: body.midX - side / 2, y: midY - side / 2, width: side, height: side)
        ctx.drawText(words, xPt: Float(rect.minX + 16), yPt: Float(name.drawnTop(centringCapsOn: midY, scale: CGFloat(ctx.scale))), role: name.role, sizePt: name.size, color: Theme.ink(0.5))
        switch i {
        case 0:
          ctx.addRect(CGRect(x: body.minX, y: midY - 1, width: body.width, height: 2), radiusPt: 1, fill: Theme.ink(0.08))
          // Room at the end for a spring to go past it.
          ctx.addDot(CGPoint(x: body.minX + 12 + (body.width * 0.85 - 24) * CGFloat(v), y: midY), radiusPt: 11, color: Theme.ink)
        case 1: ctx.withScale(Float(max(0, 0.35 + 0.65 * v)), pivotPt: CGPoint(x: middle.midX, y: midY)) { ctx.addRect(middle, radiusPt: 9, fill: Theme.ink) }
        case 2: ctx.addRect(middle.offsetBy(dx: 0, dy: CGFloat(1 - v) * 8), radiusPt: 9, fill: Theme.ink, opacity: Float(part))
        default: ctx.addRect(middle, radiusPt: 9, fill: Theme.mix(DialStyle.focus, DisplayColor.oklch(0.72, 0.17, 55), Float(part)))
        }
      }
    }
  }
}
