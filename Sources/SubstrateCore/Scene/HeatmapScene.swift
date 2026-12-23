import CoreGraphics
import Foundation
import Metal
import MetalKit
import ZeroKitCore

/// The heat map's colours (`heatmap.tsx` `HEAT_RANGE`, `EMPTY_FILL`), mixed in OKLCH as CSS's
/// `color-mix(in oklch, …)` does, then shown in Display P3.
enum HeatColors {
  /// A day with no activity: ink at 4%.
  static var empty: SIMD4<Float> { Theme.ink(Float(AppTokens.HeatPalette.empty.value)) }
  /// `.hm-cell`'s inset hairline: ink at 12%. A hovered tile's outline: ink at 31%.
  static var edge: SIMD4<Float> { Theme.ink(Float(AppTokens.HeatPalette.edge.value)) }
  static var outline: SIMD4<Float> { Theme.ink(Float(AppTokens.HeatPalette.outline.value)) }

  /// From the quietest day's colour, `oklch(88.226% 0.06206 228.403)`, to the busiest's,
  /// `oklch(73.92% 0.1576 235.34)`.
  static func fill(_ heat: Double?) -> SIMD4<Float> {
    guard let t = heat else { return empty }
    func parts(_ c: ColorToken) -> (l: Double, c: Double, h: Double) { (c.l.value, c.c.value, c.h.value) }
    let quiet = parts(AppTokens.HeatPalette.quiet), busy = parts(AppTokens.HeatPalette.busy)
    // The busiest colour at t, the quietest at 1 − t; hues the short way round.
    let l = quiet.l + (busy.l - quiet.l) * t
    let c = quiet.c + (busy.c - quiet.c) * t
    let turn = (busy.h - quiet.h + 540).truncatingRemainder(dividingBy: 360) - 180
    let h = abs(busy.h - quiet.h) <= 180 ? quiet.h + (busy.h - quiet.h) * t : quiet.h + turn * t
    return DisplayColor.oklch(l, c, h)
  }

}

/// A diagonal hatch, `repeating-linear-gradient(135deg, colour 0 1px, transparent 1px 4px)`, cut
/// to a rounded rectangle: over future days (`.hm-cell[data-future]`, ink at 12%), and with a fill
/// and an inset edge, the timeline's whole brush. Painted once per size, colours and pixel scale,
/// supersampled 4 × 4, as premultiplied Display P3 written straight into the texture (no colour
/// matching on the way).
@MainActor
final class HatchTexture {
  struct Edge: Hashable {
    let color: SIMD4<Float>
    let width: CGFloat
  }

  private var cache: [String: MTLTexture] = [:]

  func texture(size: CGSize, radius: CGFloat, color: SIMD4<Float>, fill: SIMD4<Float>? = nil, edge: Edge? = nil,
               scale: CGFloat, device: MTLDevice) -> MTLTexture? {
    let key = "\(size.width)x\(size.height):\(radius):\(color):\(String(describing: fill)):\(String(describing: edge)):\(scale)"
    if let texture = cache[key] { return texture }
    let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
    guard width > 0, height > 0 else { return nil }
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height,
                                                              mipmapped: false)
    descriptor.usage = .shaderRead
    guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let samples = 4
    let inner = edge.map { CGRect(x: $0.width, y: $0.width, width: size.width - 2 * $0.width,
                                  height: size.height - 2 * $0.width) }
    /// `top` over `under`, both premultiplied.
    func over(_ top: SIMD4<Float>, _ under: SIMD4<Float>) -> SIMD4<Float> { top + under * (1 - top.w) }
    func premultiplied(_ c: SIMD4<Float>) -> SIMD4<Float> { SIMD4(c.x * c.w, c.y * c.w, c.z * c.w, c.w) }
    let base = fill.map(premultiplied) ?? .zero
    let stripe = premultiplied(color)
    for py in 0..<height {
      for px in 0..<width {
        var sum = SIMD4<Float>.zero
        for sy in 0..<samples {
          for sx in 0..<samples {
            let x = (CGFloat(px) + (CGFloat(sx) + 0.5) / CGFloat(samples)) / scale
            let y = (CGFloat(py) + (CGFloat(sy) + 0.5) / CGFloat(samples)) / scale
            guard Self.inRoundedRect(x, y, CGRect(origin: .zero, size: size), radius: radius) else { continue }
            // The gradient runs toward the bottom right from the top-left corner: a point's place on
            // it is (x + y) / √2, and the colour covers the first 1 pt of every 4.
            let along = ((x + y) / 2.squareRoot()).truncatingRemainder(dividingBy: 4)
            var c = along < 1 ? over(stripe, base) : base
            if let edge, let inner, !Self.inRoundedRect(x, y, inner, radius: max(0, radius - edge.width)) {
              c = over(premultiplied(edge.color), c)
            }
            sum += c
          }
        }
        let c = sum / Float(samples * samples)
        let o = (py * width + px) * 4
        for k in 0..<4 { bytes[o + k] = UInt8((min(1, max(0, c[k])) * 255).rounded()) }
      }
    }
    texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes,
                    bytesPerRow: width * 4)
    // A handful of sizes at most: the tiles', and the brush's as its width rounds either way.
    if cache.count >= 8 { cache.removeAll() }
    cache[key] = texture
    return texture
  }

  private static func inRoundedRect(_ x: CGFloat, _ y: CGFloat, _ rect: CGRect, radius: CGFloat) -> Bool {
    guard rect.contains(CGPoint(x: x, y: y)) else { return false }
    let cx = min(max(x, rect.minX + radius), rect.maxX - radius)
    let cy = min(max(y, rect.minY + radius), rect.maxY - radius)
    let dx = x - cx, dy = y - cy
    return dx * dx + dy * dy <= radius * radius
  }
}

extension Heatmap {
  /// `.hm-tip`: 10 / 12 padding, radius 10, at least 200 wide; rows 12 tall, 6 apart.
  static let tipPadding = CGSize(width: 12, height: 10)
  static var tipRadius: CGFloat { AppTokens.Heatmap.tipRadius.cg }
  static var tipMinWidth: CGFloat { AppTokens.Heatmap.tipWidth.cg }
  static let tipLine: CGFloat = 12
  static let tipGap: CGFloat = 6
  static let tipTitleGap: CGFloat = 2
  static let tipColumnGap: CGFloat = 12
  /// `.chart-tooltip`: 450 12px; the title 600, values 500 tabular.
  static var tipTitle: TextStyle { AppTokens.Text.tipTitle.value }
  static var tipLabel: TextStyle { AppTokens.Text.tipLabel.value }
  static var tipValue: TextStyle { AppTokens.Text.tipValue.value }

  func draw(in ctx: RenderContext) {
    guard body.union(timeline.box).intersects(panel) || hover.tipIndex != nil else { return }
    drawMap(ctx)
    drawTimeline(ctx)
  }

  /// The map alone, with its tooltip.
  func drawMap(_ ctx: RenderContext) {
    let x = trackX
    drawDayLabels(ctx)
    drawMonths(ctx, trackX: x)
    drawTiles(ctx, trackX: x)
    drawTooltip(ctx)
    if let zone = swipeZone {
      ctx.registerScrollZone(id: Self.zoneID, rectPt: zone, isHorizontal: true)
    }
  }

  /// The scale to paint hatches at: the pixel scale or, in the zoomed component browser, the next
  /// power of two up (capped: a texture is painted on the CPU).
  func paintScale(_ ctx: RenderContext) -> CGFloat {
    let zoom = CGFloat(ctx.scale) / scale
    return zoom > 1.001 ? min(8, scale * pow(2, log2(zoom).rounded(.up))) : scale
  }

  private func drawDayLabels(_ ctx: RenderContext) {
    let style = Self.label
    for (row, text) in Self.dayLabels.enumerated() {
      let midY = tilesTop + CGFloat(row) * geometry.rowPitch + geometry.cell / 2
      // 13 wide, the letter centred.
      let width = style.width(text, measurer)
      ctx.drawText(text, xPt: Float(toPx(body.minX + (13 - width) / 2)),
                   yPt: Float(style.top(centringCapsOn: midY, scale: scale)), role: style.role, sizePt: style.size,
                   color: AppTokens.Inks.mapLabels.color, features: style.features)
    }
  }

  /// Month labels slide with the tiles; the month at the left edge stays pinned there, like a
  /// sticky header, until the next month's label pushes it out.
  private func drawMonths(_ ctx: RenderContext, trackX: CGFloat) {
    let style = Self.label
    let week = geometry.week
    let edge = -trackX
    let months = strip.months
    var pinned = -1
    while pinned + 1 < months.count, CGFloat(months[pinned + 1].col) * week <= edge { pinned += 1 }
    // 1.2 line height, the capitals centred in it.
    let top = style.top(centringCapsOn: body.minY + style.size * 1.2 / 2, scale: scale)
    let clip = CGRect(x: viewport.minX, y: body.minY, width: viewport.width, height: HeatmapGeometry.monthsHeight)
      .intersection(panel)
    guard !clip.isEmpty else { return }
    ctx.withClip(clip) {
      for (i, month) in months.enumerated() {
        var x = CGFloat(month.col) * week
        let width = monthWidth(month.label)
        if i == pinned {
          let next = i + 1 < months.count ? CGFloat(months[i + 1].col) * week : .infinity
          x += toPx(max(0, min(edge - x, next - x - width - Self.monthSpace)))
        }
        let left = viewport.minX + trackX + x
        guard left + width > viewport.minX, left < viewport.maxX else { continue }
        ctx.drawText(month.label, xPt: Float(toPx(left)), yPt: Float(top), role: style.role, sizePt: style.size,
                     color: AppTokens.Inks.mapLabels.color, features: style.features)
      }
    }
  }

  private func drawTiles(_ ctx: RenderContext, trackX: CGFloat) {
    let first = Int((-trackX / geometry.week).rounded(.down)) - 1
    let device = ctx.atlas.device
    let hatch = self.hatch.texture(size: CGSize(width: geometry.cell, height: geometry.cell), radius: geometry.radius,
                                   color: Theme.ink(Float(AppTokens.HeatPalette.hatch.value)), scale: paintScale(ctx), device: device)
    let scaled = Set(hover.scaled)
    // Moving, the viewport cuts the columns sliding in and out; at rest only whole columns show,
    // so a hovered tile at either end can grow past the edge.
    let clip = motion.isMoving
      ? CGRect(x: viewport.minX, y: panel.minY, width: viewport.width, height: panel.height).intersection(panel)
      : panel
    let radius = Float(geometry.radius)
    func draw(_ i: Int, _ rect: CGRect) {
      ctx.addRect(rect, radiusPt: radius, fill: fills[i], border: HeatColors.edge, borderWidthPt: Theme.hairlineWidth)
      if strip.days[i].offset > 0, let hatch {
        ctx.addIconSprite(rect, texture: hatch, layer: .baseChrome)
      }
    }
    ctx.withClip(clip) {
      for col in max(0, first)...min(strip.weeks - 1, first + geometry.cols + 2) {
        let x = columnX(col, trackX: trackX)
        // At rest, only the columns wholly in view.
        guard x + geometry.cell > viewport.minX + 0.5, x < viewport.maxX - 0.5 else { continue }
        for row in 0..<7 {
          let i = col * 7 + row
          guard !scaled.contains(i) else { continue }
          draw(i, tile(i, trackX: trackX))
        }
      }
      for i in hover.scaled {
        let rect = tile(i, trackX: trackX)
        guard rect.maxX > viewport.minX + 0.5, rect.minX < viewport.maxX - 0.5 else { continue }
        ctx.withScale(Float(hover.scale(i)), pivotPt: CGPoint(x: rect.midX, y: rect.midY)) {
          if i == hover.index {
            // `outline`: just outside the tile.
            let ring = rect.insetBy(dx: -Theme.hairlineLength, dy: -Theme.hairlineLength)
            ctx.addRect(ring, radiusPt: radius + Theme.hairlineWidth, fill: .zero, border: HeatColors.outline,
                        borderWidthPt: Theme.hairlineWidth)
          }
          draw(i, rect)
        }
      }
    }
  }

  /// What the tooltip says about a day, and how big that makes it.
  struct Tip {
    let title: String
    let rows: [(String, String)]
    let size: CGSize
  }

  func tip(for index: Int) -> Tip {
    let day = strip.days[index]
    var title = Format.weekdayDay(day.iso, days: days)
    if day.iso == days.todayISO { title += " · today" }
    var rows: [(String, String)] = []
    if day.collected.count > 0 {
      rows.append(("\(Format.plural(day.collected.count, "payment")) landed", Format.moneyCompact(cents: day.collected.amount)))
    }
    if day.due.count > 0 {
      rows.append(("\(Format.plural(day.due.count, "invoice")) \(day.offset < 0 ? "due (now late)" : "due")",
                   Format.moneyCompact(cents: day.due.amount)))
    }
    if day.drafts.count > 0 {
      rows.append(("\(Format.plural(day.drafts.count, "draft")) due, unsent", Format.moneyCompact(cents: day.drafts.amount)))
    }
    let pad = Self.tipPadding
    var content = Self.tipTitle.width(title, measurer)
    for (label, value) in rows {
      content = max(content, Self.tipLabel.width(label, measurer) + Self.tipColumnGap + Self.tipValue.width(value, measurer))
    }
    if rows.isEmpty { content = max(content, Self.tipLabel.width("No activity", measurer)) }
    let width = max(Self.tipMinWidth, (content + 2 * pad.width).rounded(.up))
    let lines = max(1, rows.count)
    let height = 2 * pad.height + Self.tipLine + Self.tipTitleGap + CGFloat(lines) * (Self.tipGap + Self.tipLine)
    return Tip(title: title, rows: rows, size: CGSize(width: width, height: height))
  }

  /// The tooltip under the hovered tile.
  private func drawTooltip(_ ctx: RenderContext) {
    guard let index = hover.tipIndex, hover.tipOpacity > 0.002 else { return }
    let tip = tip(for: index)
    let width = tip.size.width, height = tip.size.height

    // Centred under its tile, shifted by what would stick out of the panel.
    let centerX = viewport.minX + tooltipTrackX + CGFloat(hover.tipColumn) * geometry.week + geometry.cell / 2
    let top = tilesTop + CGFloat(hover.tipRow + 1) * geometry.rowPitch + 4
    let lo = panel.minX + Self.tipEdge, hi = panel.maxX - Self.tipEdge
    let over = centerX + width / 2 - hi, under = lo - (centerX - width / 2)
    let shift = toPx(under > 0 ? under : min(0, -over))
    let raise = hover.tipRaise
    let box = CGRect(x: toPx(centerX - width / 2 + shift), y: top - 3 * (1 - raise), width: width, height: height)
    drawTip(ctx, tip, in: box, raise: raise, opacity: Float(hover.tipOpacity))
  }

  /// The tooltip itself, in `box`. `raise`: 0 (coming in: a little smaller) to 1.
  func drawTip(_ ctx: RenderContext, _ tip: Tip, in box: CGRect, raise: Double = 1, opacity: Float = 1) {
    let pad = Self.tipPadding
    let title = tip.title, rows = tip.rows
    // The popover's glass composites after the blurred base layers, so its text must draw on
    // `.overlay` (above `.glassChrome`) or the glass would cover it.
    let layer = RenderLayer.overlay

    func text(_ s: String, _ style: TextStyle, x: CGFloat, y: CGFloat, color: SIMD4<Float>) {
      ctx.drawText(s, xPt: Float(toPx(x)), yPt: Float(style.top(centringCapsOn: y + Self.tipLine / 2, scale: scale)),
                   role: style.role, sizePt: style.size, color: color, layer: layer, features: style.features)
    }
    ctx.withOpacity(opacity) {
      ctx.withScale(Float(0.97 + 0.03 * raise), pivotPt: CGPoint(x: box.midX, y: box.minY)) {
        // Liquid Glass background, on the glass layer so it refracts the tiles and other chrome
        // beneath it; the text above is on `.overlay`.
        Chrome.glass(ctx, box, radius: Self.tipRadius, style: GlassSurface.heatmapTooltip.style)
        var y = box.minY + pad.height
        text(title, Self.tipTitle, x: box.minX + pad.width, y: y, color: Theme.ink)
        y += Self.tipLine + Self.tipTitleGap
        guard !rows.isEmpty else {
          y += Self.tipGap
          text("No activity", Self.tipLabel, x: box.minX + pad.width, y: y, color: AppTokens.Inks.tipNames.color)
          return
        }
        for (label, value) in rows {
          y += Self.tipGap
          text(label, Self.tipLabel, x: box.minX + pad.width, y: y, color: AppTokens.Inks.tipNames.color)
          text(value, Self.tipValue, x: box.maxX - pad.width - Self.tipValue.width(value, measurer), y: y,
               color: AppTokens.Inks.tipAmounts.color)
          y += Self.tipLine
        }
      }
    }
  }
}

extension Theme {
  /// The hairline's width, in points.
  static var hairlineLength: CGFloat { CGFloat(hairlineWidth) }
}
