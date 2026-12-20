import CoreGraphics
import ZeroKitCore

/// The two surfaces every control in the bar and toolbar is built from, and text placement.
enum Chrome {
  /// `drawText` takes the top of the line; this puts 13 pt text on a rect's midline.
  static let textTopOffset: Float = -8

  /// A group tray: ink at 2% inside a hairline (`--group-bg`, `--hairline`).
  static func tray(_ ctx: RenderContext, _ rect: CGRect, layer: RenderLayer = .baseChrome) {
    ctx.addRect(rect, radiusPt: Float(min(PeriodBarMetrics.trayRadius, rect.height / 2)), fill: Theme.groupFill,
                border: Theme.hairline, borderWidthPt: Theme.hairlineWidth, layer: layer)
  }

  /// A raised pill: white at 40%, a hairline inside, a faint shadow under (`--pill-bg`).
  static func pill(_ ctx: RenderContext, _ rect: CGRect, opacity: Float = 1, layer: RenderLayer = .baseChrome) {
    guard rect.width > 0.5, opacity > 0.002 else { return }
    let radius = Float(rect.height / 2)
    // `--pill-shadow`: `0 1px 1px` and `1px 3px 4px`, ink at 2%, neither drawn under the pill.
    ctx.addSoftShadow(rect, radiusPt: radius, sigmaPt: 0.5, offsetYPt: 1, color: Theme.pillShadow, opacity: opacity,
                      clipsToShape: true, layer: layer)
    ctx.addSoftShadow(rect, radiusPt: radius, sigmaPt: 2, offsetYPt: 3, offsetXPt: 1, color: Theme.pillShadow,
                      opacity: opacity, clipsToShape: true, layer: layer)
    ctx.addRect(rect, radiusPt: radius, fill: Theme.pillFill, border: Theme.hairline,
                borderWidthPt: Theme.hairlineWidth, opacity: opacity, layer: layer)
  }

  /// A button's face. Returns the layer its label or icon must be drawn on: glass composites on
  /// its own layer, so content drawn beneath it would sit under the glass.
  @discardableResult
  static func buttonFace(_ ctx: RenderContext, _ rect: CGRect, surface: Appearance.ButtonSurface,
                         opacity: Float = 1, layer: RenderLayer = .baseChrome) -> RenderLayer {
    switch surface {
    case .web:
      pill(ctx, rect, opacity: opacity, layer: layer)
      return layer
    case .glass:
      ctx.addLiquidGlass(rect, radiusPt: Float(rect.height / 2), opacity: opacity, layer: .glassChrome)
      return .glassChrome
    }
  }

  /// A period-bar label (13 pt medium, tracked, tabular) starting at `x`, centred vertically on `rect`.
  static func label(_ ctx: RenderContext, _ text: String, x: CGFloat, in rect: CGRect,
                    color: SIMD4<Float> = Theme.labelInk, opacity: Float = 1, layer: RenderLayer = .baseChrome) {
    ctx.drawText(text, xPt: Float(x), yPt: Float(rect.midY) + textTopOffset, role: PeriodBarMetrics.fontRole,
                 sizePt: PeriodBarMetrics.fontSize, color: color, opacity: opacity, layer: layer,
                 features: PeriodBarMetrics.textFeatures)
  }

  /// A period-bar label centred in `rect`, its left edge on a whole pixel as the web snaps it.
  static func centredLabel(_ ctx: RenderContext, _ text: String, in rect: CGRect,
                           color: SIMD4<Float> = Theme.labelInk, opacity: Float = 1, layer: RenderLayer = .baseChrome) {
    let width = ctx.atlas.measureWidth(text: text, role: PeriodBarMetrics.fontRole, sizePt: PeriodBarMetrics.fontSize,
                                       features: PeriodBarMetrics.textFeatures)
    label(ctx, text, x: snapX(rect.midX - width / 2), in: rect, color: color, opacity: opacity, layer: layer)
  }

  /// One button's hit region, with the label VoiceOver reads.
  static func button(_ ctx: RenderContext, id: String, rect: CGRect, label: String, isSelected: Bool = false) {
    ctx.registerHit(HitRegion(id: id, rectPt: rect, role: .button, label: label, isSelected: isSelected))
  }
}
