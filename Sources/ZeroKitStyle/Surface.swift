import CoreGraphics
import ZeroKitCore

/// Whether controls are drawn as flat shapes or in liquid glass.
public enum Finish: Sendable {
  case flat, glass

  /// The layer what lies on a surface goes on: glass composites on its own, over the one it was asked for.
  public func content(on layer: RenderLayer) -> RenderLayer {
    self == .glass && layer.rawValue < RenderLayer.glassChrome.rawValue ? .glassChrome : layer
  }
}

/// An icon by the name the glyph atlas knows it by: an SF Symbol, or one the app's own rasterizer answers.
public struct Symbol: Hashable, Sendable {
  public let name: String
  /// Its longest side in points.
  public let size: CGFloat

  public init(_ name: String, size: CGFloat = 14) {
    self.name = name
    self.size = size
  }
}

extension RenderContext {
  /// Draws `symbol` centred on `center`.
  public func draw(_ symbol: Symbol, center: CGPoint, color: SIMD4<Float>, opacity: Float = 1, clip: CGRect? = nil,
                   layer: RenderLayer = .baseChrome) {
    drawSymbol(symbol.name, centerXPt: Float(center.x), centerYPt: Float(center.y), pointSize: symbol.size,
               color: color, opacity: opacity, clipPt: clip, layer: layer)
  }
}

/// The shapes and text controls are built from. Each is handed its colours and sizes; an app keeps its own in one place.
public enum Surface {
  /// A thin line inside a shape's edge.
  public struct Hairline: Sendable {
    public var color: SIMD4<Float>
    public var width: Float

    public init(_ color: SIMD4<Float>, width: Float = 1) {
      self.color = color
      self.width = width
    }
  }

  /// A soft shadow under a shape, drawn only outside it. `sigma` is half a CSS blur.
  public struct Shadow: Sendable {
    public var color: SIMD4<Float>
    public var x: Float
    public var y: Float
    public var sigma: Float

    public init(_ color: SIMD4<Float>, x: Float = 0, y: Float, sigma: Float) {
      self.color = color
      self.x = x
      self.y = y
      self.sigma = sigma
    }
  }

  /// What a state lays over a control: `StateLook` has how strongly each shows.
  public struct WashColors: Sendable {
    /// The colour of `StateLook.white`.
    public var light: SIMD4<Float>
    /// The colour of `shade` and `edge`.
    public var dark: SIMD4<Float>
    public var edgeWidth: Float

    public init(light: SIMD4<Float> = SIMD4(1, 1, 1, 1), dark: SIMD4<Float>, edgeWidth: Float = 1) {
      self.light = light
      self.dark = dark
      self.edgeWidth = edgeWidth
    }
  }

  // MARK: Flat

  /// A group's tray: a fill inside a hairline.
  public static func tray(_ ctx: RenderContext, _ rect: CGRect, radius: CGFloat, fill: SIMD4<Float>, hairline: Hairline,
                          opacity: Float = 1, layer: RenderLayer = .baseChrome) {
    ctx.addRect(rect, radiusPt: Float(min(radius, rect.height / 2)), fill: fill, border: hairline.color,
                borderWidthPt: hairline.width, opacity: opacity, layer: layer)
  }

  /// A raised pill: a fully round shape with a hairline inside and `shadows` under it.
  public static func pill(_ ctx: RenderContext, _ rect: CGRect, fill: SIMD4<Float>, hairline: Hairline, shadows: [Shadow] = [],
                          opacity: Float = 1, layer: RenderLayer = .baseChrome) {
    guard rect.width > 0.5, opacity > 0.002 else { return }
    let radius = Float(rect.height / 2)
    for shadow in shadows {
      ctx.addSoftShadow(rect, radiusPt: radius, sigmaPt: shadow.sigma, offsetYPt: shadow.y, offsetXPt: shadow.x, color: shadow.color,
                        opacity: opacity, clipsToShape: true, layer: layer)
    }
    ctx.addRect(rect, radiusPt: radius, fill: fill, border: hairline.color, borderWidthPt: hairline.width, opacity: opacity, layer: layer)
  }

  /// What a control's state lays over it: white, ink and an edge.
  public static func wash(_ ctx: RenderContext, _ rect: CGRect, radius: CGFloat, _ look: StateLook, _ colors: WashColors,
                          opacity: Float = 1, clip: CGRect? = nil, layer: RenderLayer = .baseChrome) {
    func at(_ strength: Float, _ color: SIMD4<Float>) -> SIMD4<Float> { SIMD4(color.x, color.y, color.z, strength) }
    if look.white > 0 {
      ctx.addRect(rect, radiusPt: Float(radius), fill: at(look.white, colors.light), opacity: opacity, clipPt: clip, layer: layer)
    }
    if look.shade > 0 {
      ctx.addRect(rect, radiusPt: Float(radius), fill: at(look.shade, colors.dark), opacity: opacity, clipPt: clip, layer: layer)
    }
    if look.edge > 0 {
      ctx.addRect(rect, radiusPt: Float(radius), fill: .zero, border: at(look.edge, colors.dark), borderWidthPt: colors.edgeWidth,
                  opacity: opacity, clipPt: clip, layer: layer)
    }
  }

  // MARK: Glass

  /// One rounded rect of glass in `style`, with its shadows at `shadows` strength.
  public static func glass(_ ctx: RenderContext, _ rect: CGRect, radius: CGFloat, style: GlassStyle, colors: NamedColors = { _ in nil },
                           opacity: Float = 1, shadows: Float = 1, layer: RenderLayer = .glassChrome) {
    ctx.addLiquidGlass(rect, radiusPt: Float(radius), material: style.material, shadows: style.fieldShadows(shadows, colors),
                       opacity: opacity, layer: layer)
  }

  /// Buttons that share one piece of liquid glass: a smooth-minimum field over their capsules,
  /// so neighbours flow together as they near each other. Returns the layer their labels and
  /// icons go on (glass composites on its own). `onHouse`: they lie on another piece of glass,
  /// which they then refract along with the page.
  @discardableResult
  public static func glassFaces(_ ctx: RenderContext, _ rects: [CGRect], style: GlassStyle, colors: NamedColors = { _ in nil },
                                onHouse: Bool = false, opacity: Float = 1, layer: RenderLayer = .glassChrome) -> RenderLayer {
    let faces = rects.filter { $0.width > 0.5 && $0.height > 0.5 }
    guard let first = faces.first, opacity > 0.002 else { return layer }
    let shadows = style.fieldShadows(1, colors)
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

  /// A tray's raised pills in glass. At rest they share one piece, so near ones lean together. One coming or
  /// going has its own opacity, which a shared piece can't give it.
  public static func glassPills(_ ctx: RenderContext, _ pills: [Tray.Pill], style: GlassStyle, colors: NamedColors = { _ in nil },
                                opacity: Float = 1, layer: RenderLayer = .glassChrome) {
    glassFaces(ctx, pills.filter { $0.opacity >= 1 }.map(\.frame), style: style, colors: colors, onHouse: true, opacity: opacity, layer: layer)
    for pill in pills where pill.opacity < 1 {
      glassFaces(ctx, [pill.frame], style: style, colors: colors, onHouse: true, opacity: opacity * pill.opacity, layer: layer)
    }
  }

  // MARK: Text

  /// `drawText` takes the top of the line; this puts text on a rect's midline: 8 up at 13 pt.
  private static func textTopOffset(size: CGFloat) -> Float { -8 - Float((size - 13) * 0.65) }

  /// A line of text starting at `x`, centred vertically on `rect`.
  public static func label(_ ctx: RenderContext, _ text: String, _ style: TextStyle, x: CGFloat, in rect: CGRect, color: SIMD4<Float>,
                           opacity: Float = 1, layer: RenderLayer = .baseChrome) {
    ctx.drawText(text, xPt: Float(x), yPt: Float(rect.midY) + textTopOffset(size: style.size), role: style.role,
                 sizePt: style.size, color: color, opacity: opacity, layer: layer, features: style.features)
  }

  /// A line of text centred in `rect`, its left edge on a whole pixel as the web snaps it.
  public static func centredLabel(_ ctx: RenderContext, _ text: String, _ style: TextStyle, in rect: CGRect, color: SIMD4<Float>,
                                  opacity: Float = 1, layer: RenderLayer = .baseChrome) {
    let width = style.width(text, ctx.atlas)
    label(ctx, text, style, x: (rect.midX - width / 2).rounded(), in: rect, color: color, opacity: opacity, layer: layer)
  }
}
