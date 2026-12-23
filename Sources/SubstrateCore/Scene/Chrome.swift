import CoreGraphics
import ZeroKitCore

/// The two surfaces every control in the bar and toolbar is built from, and text placement.
enum Chrome {
  /// `drawText` takes the top of the line; this puts text on a rect's midline: 8 up at 13 pt.
  static func textTopOffset(size: CGFloat) -> Float { -8 - Float((size - 13) * 0.65) }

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
      return glassFaces(ctx, [rect], opacity: opacity)
    }
  }

  /// The pill preset's fallback: clear Liquid Glass, as the system draws top-level controls
  /// (`frost` 0: the page shows through sharp, refracted at the rims).
  static let glassFrost: Float = 0
  /// How close two faces of one group must come to flow into each other (the smooth-minimum
  /// radius). Two shapes join once their gap is under half of this, so the pager's buttons, 3 pt
  /// apart, lean toward each other without merging at rest.
  static let glassBlend: Float = 5
  /// The pill preset's fallback tint: white at 33% strength over the glass's face.
  static let glassTint = SIMD4<Float>(1, 1, 1, 0.33)
  /// Two stacked shadows, black at 2%: `0 1px 1px` and `1px 3px 4px` (in points).
  static let glassShadows = [
    LiquidFieldShadow(color: SIMD4(0, 0, 0, 0.02), offsetPt: SIMD2(0, 1), blurPt: 1),
    LiquidFieldShadow(color: SIMD4(0, 0, 0, 0.02), offsetPt: SIMD2(1, 3), blurPt: 4),
  ]
  /// Room around a field for its shadows (offset plus three σ) and rim.
  private static let glassOutset: CGFloat = 12

  /// The lower of the two glass surfaces (`GlassPreset.house`): holds pills, and opens into a panel
  /// of rows. It casts no shadow of its own; a floating one draws its own under it.
  static func glassHouse(_ ctx: RenderContext, _ rect: CGRect, radius: CGFloat = PeriodBarMetrics.trayRadius,
                         opacity: Float = 1, layer: RenderLayer = .glassChrome) {
    ctx.addLiquidGlass(rect, radiusPt: Float(radius), material: GlassPreset.house.material, opacity: opacity, layer: layer)
  }

  /// Buttons that share one piece of liquid glass (`GlassPreset.pill`): a smooth-minimum field over their capsules,
  /// so neighbours flow together as they near each other. Returns the layer their labels and
  /// icons go on (glass composites on its own). `onHouse`: they lie on a `glassHouse`, which
  /// they then refract along with the page.
  @discardableResult
  static func glassFaces(_ ctx: RenderContext, _ rects: [CGRect], onHouse: Bool = false,
                         opacity: Float = 1, layer: RenderLayer = .glassChrome) -> RenderLayer {
    let faces = rects.filter { $0.width > 0.5 && $0.height > 0.5 }
    guard let first = faces.first, opacity > 0.002 else { return layer }
    let shapes = faces.map { r in
      (centerPt: SIMD2<Float>(Float(r.midX), Float(r.midY)), halfSizePt: SIMD2<Float>(Float(r.width / 2), Float(r.height / 2)),
       radiusPt: Float(min(r.width, r.height) / 2), angleRad: Float(0))
    }
    let bounds = faces.dropFirst().reduce(first) { $0.union($1) }.insetBy(dx: -glassOutset, dy: -glassOutset)
    ctx.addLiquidField(boundsPt: bounds, shapes: shapes, smoothKPt: glassBlend, shadows: glassShadows,
                       material: GlassPreset.pill.material, raised: onHouse, opacity: opacity, layer: layer)
    return layer
  }

  /// A period-bar label (13 pt medium, tracked, tabular) starting at `x`, centred vertically on `rect`.
  static func label(_ ctx: RenderContext, _ text: String, x: CGFloat, in rect: CGRect,
                    color: SIMD4<Float> = Theme.labelInk, opacity: Float = 1, layer: RenderLayer = .baseChrome) {
    let style = PeriodBarMetrics.text
    ctx.drawText(text, xPt: Float(x), yPt: Float(rect.midY) + textTopOffset(size: style.size), role: style.role,
                 sizePt: style.size, color: color, opacity: opacity, layer: layer, features: style.features)
  }

  /// A period-bar label centred in `rect`, its left edge on a whole pixel as the web snaps it.
  static func centredLabel(_ ctx: RenderContext, _ text: String, in rect: CGRect,
                           color: SIMD4<Float> = Theme.labelInk, opacity: Float = 1, layer: RenderLayer = .baseChrome) {
    let width = PeriodBarMetrics.text.width(text, ctx.atlas)
    label(ctx, text, x: snapX(rect.midX - width / 2), in: rect, color: color, opacity: opacity, layer: layer)
  }

  /// One button: a ZeroKitUI button on the page, and only its hit region in the component browser's
  /// stories, which read presses by point.
  @MainActor
  static func button(_ ctx: RenderContext, _ controls: PageControls?, id: String, rect: CGRect, label: String,
                     isSelected: Bool = false) {
    if let controls { return controls.button(ctx, id: id, frame: rect, label: label) }
    ctx.registerHit(HitRegion(id: id, rectPt: rect, role: .button, label: label, isSelected: isSelected))
  }
}
