import CoreGraphics
import ZeroKitCore

/// The two surfaces every control in the bar and toolbar is built from, and text placement.
enum Chrome {
  /// `drawText` takes the top of the line; this puts text on a rect's midline: 8 up at 13 pt.
  static func textTopOffset(size: CGFloat) -> Float { -8 - Float((size - 13) * 0.65) }

  /// A group tray: ink at 2% inside a hairline (`--group-bg`, `--hairline`).
  static func tray(_ ctx: RenderContext, _ rect: CGRect, opacity: Float = 1, layer: RenderLayer = .baseChrome) {
    ctx.addRect(rect, radiusPt: Float(min(PeriodBarMetrics.trayRadius, rect.height / 2)), fill: Theme.groupFill,
                border: Theme.hairline, borderWidthPt: Theme.hairlineWidth, opacity: opacity, layer: layer)
  }

  /// The layer what lies on a tray or a pill goes on: glass composites on its own, over the one it was asked for.
  static func content(_ surface: Appearance.ButtonSurface, _ layer: RenderLayer) -> RenderLayer {
    surface == .glass && layer.rawValue < RenderLayer.glassChrome.rawValue ? .glassChrome : layer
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

  /// The pill preset's built-in values: clear Liquid Glass, as the system draws top-level controls
  /// (`frost` 0: the page shows through sharp, refracted at the rims), with white at 33% strength
  /// over its face.
  nonisolated static let glassFrost: Float = 0
  nonisolated static let glassTint = SIMD4<Float>(1, 1, 1, 0.33)

  /// One rounded rect of glass in `style`, with its shadows at `shadows` strength.
  static func glass(_ ctx: RenderContext, _ rect: CGRect, radius: CGFloat = PeriodBarMetrics.trayRadius,
                    style: GlassStyle, opacity: Float = 1, shadows: Float = 1, layer: RenderLayer = .glassChrome) {
    ctx.addLiquidGlass(rect, radiusPt: Float(radius), material: style.material, shadows: style.fieldShadows(shadows),
                       opacity: opacity, layer: layer)
  }

  /// Buttons that share one piece of liquid glass: a smooth-minimum field over their capsules,
  /// so neighbours flow together as they near each other. Returns the layer their labels and
  /// icons go on (glass composites on its own). `onHouse`: they lie on another piece of glass,
  /// which they then refract along with the page.
  @discardableResult
  static func glassFaces(_ ctx: RenderContext, _ rects: [CGRect], surface: GlassSurface, onHouse: Bool = false,
                         opacity: Float = 1, layer: RenderLayer = .glassChrome) -> RenderLayer {
    let faces = rects.filter { $0.width > 0.5 && $0.height > 0.5 }
    guard let first = faces.first, opacity > 0.002 else { return layer }
    let style = surface.style, shadows = style.fieldShadows()
    let shapes = faces.map { r in
      (centerPt: SIMD2<Float>(Float(r.midX), Float(r.midY)), halfSizePt: SIMD2<Float>(Float(r.width / 2), Float(r.height / 2)),
       radiusPt: Float(min(r.width, r.height) / 2), angleRad: Float(0))
    }
    // Room for each shadow (its offset plus three σ) and the rim.
    let reach = shadows.map { max(abs($0.offsetPt.x), abs($0.offsetPt.y)) + $0.blurPt * 1.5 }.max() ?? 0
    let outset = max(12, CGFloat(reach) + 2)
    let bounds = faces.dropFirst().reduce(first) { $0.union($1) }.insetBy(dx: -outset, dy: -outset)
    ctx.addLiquidField(boundsPt: bounds, shapes: shapes, smoothKPt: max(0.01, style.merge), shadows: shadows,
                       material: style.material, raised: onHouse, opacity: opacity, layer: layer)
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

  /// What a control's state lays over it: white, ink and an edge.
  static func wash(_ ctx: RenderContext, _ rect: CGRect, radius: CGFloat, _ look: StateLook, opacity: Float = 1,
                   clip: CGRect? = nil, layer: RenderLayer = .baseChrome) {
    if look.white > 0 {
      ctx.addRect(rect, radiusPt: Float(radius), fill: Theme.white(look.white), opacity: opacity, clipPt: clip, layer: layer)
    }
    if look.shade > 0 {
      ctx.addRect(rect, radiusPt: Float(radius), fill: Theme.ink(look.shade), opacity: opacity, clipPt: clip, layer: layer)
    }
    if look.edge > 0 {
      ctx.addRect(rect, radiusPt: Float(radius), fill: .zero, border: Theme.ink(look.edge), borderWidthPt: Theme.hairlineWidth,
                  opacity: opacity, clipPt: clip, layer: layer)
    }
  }

  /// A control's icon, as dark and as big as its state has it.
  static func icon(_ ctx: RenderContext, _ icon: Icon, in rect: CGRect, _ look: StateLook, opacity: Float = 1,
                   clip: CGRect? = nil, layer: RenderLayer = .baseChrome) {
    let center = CGPoint(x: rect.midX, y: rect.midY)
    ctx.withScale(look.size, pivotPt: center) {
      ctx.draw(icon, center: center, color: Theme.ink, opacity: look.ink * opacity, clip: clip, layer: layer)
    }
  }

  /// One button, as a ZeroKitUI button. Without `controls` it's only part of a picture.
  @MainActor
  static func button(_ ctx: RenderContext, _ controls: PageControls?, id: String, rect: CGRect, label: String) {
    controls?.button(ctx, id: id, frame: rect, label: label)
  }
}
