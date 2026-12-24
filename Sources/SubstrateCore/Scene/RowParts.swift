import CoreGraphics
import ZeroKitCore

/// The small parts a row is made of, drawn on their own: `DocTableScene` puts them in its cells and
/// the component browser shows each as a story.
@MainActor
enum RowParts {
  private typealias M = DocTableMetrics

  /// `.card-check`'s box. `fill`: 0 … 1 as its colour fades to the checked one
  /// (`background-color 120ms`); the border and the tick change at once.
  static func checkbox(_ ctx: RenderContext, _ box: CGRect, isChecked: Bool, fill: Float, _ look: StateLook = StateLook(), opacity: Float = 1,
                       clip: CGRect? = nil) {
    guard opacity > 0 else { return }
    ctx.withScale(look.size, pivotPt: CGPoint(x: box.midX, y: box.midY)) {
      drawCheckbox(ctx, box, isChecked: isChecked, fill: fill, look, opacity: opacity, clip: clip)
    }
  }

  private static func drawCheckbox(_ ctx: RenderContext, _ box: CGRect, isChecked: Bool, fill: Float, _ look: StateLook,
                                   opacity: Float, clip: CGRect?) {
    ctx.addRect(box, radiusPt: Float(M.checkboxRadius), fill: Theme.mix(Theme.unchecked, Theme.checked, fill),
                border: isChecked ? Theme.checkedBorder : Theme.checkBorder, borderWidthPt: 1, opacity: opacity,
                clipPt: clip)
    Chrome.wash(ctx, box, radius: M.checkboxRadius, look, opacity: opacity, clip: clip)
    // The inset hairline sits inside the border.
    ctx.addRect(box.insetBy(dx: 1, dy: 1), radiusPt: Float(M.checkboxRadius - 1), fill: .zero, border: Theme.hairline,
                borderWidthPt: Theme.hairlineWidth, opacity: opacity, clipPt: clip)
    if isChecked {
      ctx.draw(.check, center: CGPoint(x: box.midX, y: box.midY), color: Theme.tick, opacity: opacity, clip: clip)
    }
  }

  /// A client's avatar, with an outer stroke outside its box.
  static func avatar(_ ctx: RenderContext, _ avatars: Avatars, _ clientId: String, in rect: CGRect, clip: CGRect? = nil) {
    let radius = Float(rect.width / 2)
    if let texture = avatars.texture(clientId, size: rect.width, scale: paintScale(CGFloat(ctx.scale), size: rect.width),
                                     device: ctx.atlas.device) {
      ctx.addIconSprite(rect, texture: texture, clipPt: clip, layer: .baseChrome)
    } else {
      ctx.addRect(rect, radiusPt: radius, fill: Theme.avatarFill, clipPt: clip)
    }
    let edge = Theme.hairlineWidth
    ctx.addRect(rect.insetBy(dx: CGFloat(-edge), dy: CGFloat(-edge)), radiusPt: radius + edge, fill: .zero,
                border: Theme.avatarRing, borderWidthPt: edge, clipPt: clip)
  }

  /// The scale an avatar is painted at. Above 2x (the browser's canvas zoom) it is the next power of
  /// two, up to 1024 px, so a pinch doesn't paint and keep a texture for every step.
  private static func paintScale(_ scale: CGFloat, size: CGFloat) -> CGFloat {
    var painted: CGFloat = 2
    guard scale > painted else { return scale }
    while painted < scale, size * painted * 2 <= 1024 { painted *= 2 }
    return painted
  }

  /// `.paid-ring`: a 2 pt track, and the paid share over it from the top, clockwise, round-capped.
  /// Under half a percent the fill isn't drawn (a round cap would leave a dot); a sweep's
  /// overshoot below zero draws nothing either.
  static func ring(_ ctx: RenderContext, center: CGPoint, fraction: Double, clip: CGRect? = nil) {
    // 6 pt in the web's 14 pt box.
    let radius = Float(M.ring / 2 - 1)
    ctx.addArc(center: center, radiusPt: radius, startRad: 0, sweepRad: 2 * .pi, lineWidthPt: 2, color: Theme.ringTrack,
               clipPt: clip)
    let share = Float(min(1, fraction))
    guard share * 100 >= 0.5 else { return }
    ctx.addArc(center: center, radiusPt: radius, startRad: -.pi / 2, sweepRad: 2 * .pi * share, lineWidthPt: 2,
               color: Theme.overdue, clipPt: clip)
  }

  /// A status's icon and label ink: overdue and paid in their colours, the rest at 60% ink.
  static func statusInk(_ tone: Doc.Tone) -> (SIMD4<Float>, Float) {
    switch tone {
    case .due: (Theme.overdue, 1)
    case .paid: (Theme.paid, 1)
    default: (Theme.ink, AppTokens.Inks.statusQuiet.alpha)
    }
  }
}
