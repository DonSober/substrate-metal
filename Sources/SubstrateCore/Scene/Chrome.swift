import CoreGraphics
import ZeroKitCore

/// ZeroKitStyle's surfaces and text in Substrate's colours, radius, hairline and text style.
enum Chrome {
  private static var hairline: Surface.Hairline { .init(Theme.hairline, width: Theme.hairlineWidth) }

  /// A group tray: ink at 2% inside a hairline (`--group-bg`, `--hairline`).
  static func tray(_ ctx: RenderContext, _ rect: CGRect, opacity: Float = 1, layer: RenderLayer = .baseChrome) {
    Surface.tray(ctx, rect, radius: PeriodBarMetrics.trayRadius, fill: Theme.groupFill, hairline: hairline, opacity: opacity, layer: layer)
  }

  /// A raised pill: white at 40%, a hairline inside, a faint shadow under (`--pill-bg`).
  static func pill(_ ctx: RenderContext, _ rect: CGRect, opacity: Float = 1, layer: RenderLayer = .baseChrome) {
    // `--pill-shadow`: `0 1px 1px` and `1px 3px 4px`, ink at 2%, neither drawn under the pill.
    let ink = Theme.pillShadow
    Surface.pill(ctx, rect, fill: Theme.pillFill, hairline: hairline, shadows: [.init(ink, y: 1, sigma: 0.5), .init(ink, x: 1, y: 3, sigma: 2)],
                 opacity: opacity, layer: layer)
  }

  /// The pill preset's built-in values: clear Liquid Glass, as the system draws top-level controls
  /// (`frost` 0: the page shows through sharp, refracted at the rims), with white at 33% strength
  /// over its face.
  nonisolated static let glassFrost: Float = 0
  nonisolated static let glassTint = SIMD4<Float>(1, 1, 1, 0.33)

  /// One rounded rect of glass in `style`, with its shadows at `shadows` strength.
  static func glass(_ ctx: RenderContext, _ rect: CGRect, radius: CGFloat = PeriodBarMetrics.trayRadius,
                    style: GlassStyle, opacity: Float = 1, shadows: Float = 1, layer: RenderLayer = .glassChrome) {
    Surface.glass(ctx, rect, radius: radius, style: style, colors: AppTokens.color(named:), opacity: opacity, shadows: shadows, layer: layer)
  }

  /// Buttons that share one piece of glass, in the preset `surface` has. Returns the layer their labels go on.
  @discardableResult
  static func glassFaces(_ ctx: RenderContext, _ rects: [CGRect], surface: GlassSurface, onHouse: Bool = false,
                         opacity: Float = 1, layer: RenderLayer = .glassChrome) -> RenderLayer {
    Surface.glassFaces(ctx, rects, style: surface.style, colors: AppTokens.color(named:), onHouse: onHouse, opacity: opacity, layer: layer)
  }

  /// A period-bar label (13 pt medium, tracked, tabular) starting at `x`, centred vertically on `rect`.
  static func label(_ ctx: RenderContext, _ text: String, x: CGFloat, in rect: CGRect,
                    color: SIMD4<Float> = Theme.labelInk, opacity: Float = 1, layer: RenderLayer = .baseChrome) {
    Surface.label(ctx, text, PeriodBarMetrics.text, x: x, in: rect, color: color, opacity: opacity, layer: layer)
  }

  static var washColors: Surface.WashColors { .init(light: Theme.white, dark: Theme.ink, edgeWidth: Theme.hairlineWidth) }

  /// What a control's state lays over it: white, ink and an edge.
  static func wash(_ ctx: RenderContext, _ rect: CGRect, radius: CGFloat, _ look: StateLook, opacity: Float = 1,
                   clip: CGRect? = nil, layer: RenderLayer = .baseChrome) {
    // Asked for every row, and nearly always there's nothing to lay: don't look the colours up for that.
    guard look.white > 0 || look.shade > 0 || look.edge > 0 else { return }
    Surface.wash(ctx, rect, radius: radius, look, washColors, opacity: opacity, clip: clip, layer: layer)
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
