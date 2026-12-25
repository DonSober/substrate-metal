import CoreGraphics
import ZeroKitCore

extension Heatmap {
  static var yearStyle: TextStyle { AppTokens.Text.caption.value }

  /// The timeline: its tray, the track with quarter ticks, the brush over the weeks on show, and
  /// the years.
  func drawTimeline(_ ctx: RenderContext) {
    guard timeline.box.intersects(panel) else { return }
    if let zone = timelineSwipeZone {
      ctx.registerScrollZone(id: Self.timelineZoneID, rectPt: zone, isHorizontal: true)
    }
    typealias G = TimelineGeometry
    // `.hm-timeline`: the group tray.
    ctx.addRect(timeline.box, radiusPt: Float(G.radius), fill: Theme.color(.container.background.recessed), border: Theme.color(.container.border.faint),
                borderWidthPt: Theme.hairlineWidth)
    // `.hm-timeline-track`: white at 20% with `--pill-shadow` (a hairline inside, two faint
    // shadows under, neither drawn beneath it).
    let track = timeline.track
    let radius = Float(G.trackRadius)
    ctx.addSoftShadow(track, radiusPt: radius, sigmaPt: 0.5, offsetYPt: 1, color: Theme.color(.action.shadow.raised), clipsToShape: true)
    ctx.addSoftShadow(track, radiusPt: radius, sigmaPt: 2, offsetYPt: 3, offsetXPt: 1, color: Theme.color(.action.shadow.raised),
                      clipsToShape: true)
    ctx.addRect(track, radiusPt: radius, fill: Theme.color(.chart.background.raised), border: Theme.color(.chart.border.subtle), borderWidthPt: Theme.hairlineWidth)

    // The brush, a hair taller while held: its fill, hatch and edge as one sprite, multiplied
    // over the track and the ticks as the web's `mix-blend-mode: multiply` blends the element.
    // Painted at the unstretched size and stretched with the brush, as the web's `scale` does.
    for i in 0...G.quarters {
      ctx.addRect(timeline.tick(i), radiusPt: 0, fill: Theme.color(.chart.border.subtle))
    }
    let base = brushRect
    let brush = base.insetBy(dx: 0, dy: -base.height * (brushScaleY - 1) / 2)
    if let texture = hatch.texture(size: base.size, radius: G.brushRadius, color: Theme.color(.chart.border.subtle.selected),
                                   fill: Theme.color(.chart.background.base.selected),
                                   edge: .init(color: Theme.color(.chart.border.soft.selected), width: 1), scale: paintScale(ctx),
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
                   color: shown.contains(year) ? Theme.color(.chart.text.primary) : Theme.color(.chart.text.secondary),
                   features: style.features)
    }
  }
}
