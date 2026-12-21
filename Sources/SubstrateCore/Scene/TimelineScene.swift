import CoreGraphics
import ZeroKitCore

/// The timeline's colours (`heatmap.css`, `.hm-timeline`).
enum TimelineColors {
  /// `.hm-brush`: `oklch(97.69% 0.0153 222.68)` with a 1 px `oklch(73.689% 0.15821 235.851)` edge
  /// and a hatch of the edge colour at 12%, the whole of it blended `multiply` over the track.
  static let brushFill = DisplayColor.oklch(0.9769, 0.0153, 222.68)
  static let brushEdge = DisplayColor.oklch(0.73689, 0.15821, 235.851)
  static let brushHatch = DisplayColor.oklch(0.73689, 0.15821, 235.851, alpha: 0.12)
  /// `.hm-tick`: ink at 12%.
  static let tick = Theme.ink(0.12)
  /// `.hm-year`: ink at 50%, 75% for the years the map shows.
  static let year = Theme.ink(0.5)
  static let currentYear = Theme.ink(0.75)
}

extension Heatmap {
  /// `.hm-year`: 500 11px, 0.24px tracking.
  static let yearStyle = TextStyle(.medium, 11, tracking: 0.24)

  /// The timeline: its tray, the track with quarter ticks, the brush over the weeks on show, and
  /// the years.
  func drawTimeline(_ ctx: RenderContext) {
    guard timeline.box.intersects(panel) else { return }
    typealias G = TimelineGeometry
    // `.hm-timeline`: the group tray.
    ctx.addRect(timeline.box, radiusPt: Float(G.radius), fill: Theme.groupFill, border: Theme.hairline,
                borderWidthPt: Theme.hairlineWidth)
    // `.hm-timeline-track`: white at 20% with `--pill-shadow` (a hairline inside, two faint
    // shadows under, neither drawn beneath it).
    let track = timeline.track
    let radius = Float(G.trackRadius)
    ctx.addSoftShadow(track, radiusPt: radius, sigmaPt: 0.5, offsetYPt: 1, color: Theme.pillShadow, clipsToShape: true)
    ctx.addSoftShadow(track, radiusPt: radius, sigmaPt: 2, offsetYPt: 3, offsetXPt: 1, color: Theme.pillShadow,
                      clipsToShape: true)
    ctx.addRect(track, radiusPt: radius, fill: Theme.card, border: Theme.hairline, borderWidthPt: Theme.hairlineWidth)

    // The brush, a hair taller while held: its fill, hatch and edge as one sprite, multiplied
    // over the track and the ticks as the web's `mix-blend-mode: multiply` blends the element.
    // Painted at the unstretched size and stretched with the brush, as the web's `scale` does.
    for i in 0...G.quarters {
      ctx.addRect(timeline.tick(i), radiusPt: 0, fill: TimelineColors.tick)
    }
    let base = brushRect
    let brush = base.insetBy(dx: 0, dy: -base.height * (brushScaleY - 1) / 2)
    if let texture = hatch.texture(size: base.size, radius: G.brushRadius, color: TimelineColors.brushHatch,
                                   fill: TimelineColors.brushFill,
                                   edge: .init(color: TimelineColors.brushEdge, width: 1), scale: scale,
                                   device: ctx.atlas.device) {
      ctx.addIconSprite(brush, texture: texture, blend: .multiply, layer: .baseChrome)
    }

    // `.hm-years`: every other column carries a year; the ones the map shows are darker.
    let style = Self.yearStyle
    let shown = windowYears
    for i in stride(from: 0, to: G.quarters / 2, by: 2) {
      let year = strip.firstYear + i / 2
      let text = String(year)
      let column = timeline.yearColumn(i)
      let width = style.width(text, measurer)
      ctx.drawText(text, xPt: Float(toPx(column.midX - width / 2)),
                   yPt: Float(style.top(centringCapsOn: column.midY, scale: scale)), role: style.role,
                   sizePt: style.size,
                   color: shown.contains(year) ? TimelineColors.currentYear : TimelineColors.year,
                   features: style.features)
    }
  }
}
