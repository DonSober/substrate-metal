import simd
import ZeroKitCore

/// Finds an app's colour by its name ("palette.black"), for glass that's linked to one. Nil for a name that's gone.
public typealias NamedColors = @Sendable (_ name: String) -> ColorToken?

/// One drop shadow under a piece of glass, as CSS states a `box-shadow`: offset and blur in points,
/// its colour in OKLCH.
public struct GlassShadow: Codable, Equatable, Sendable {
  public var x: Float
  public var y: Float
  public var blur: Float
  public var opacity: Float
  public var lightness: Float
  public var chroma: Float
  public var hue: Float
  /// The named colour it's cast in ("palette.black"), looked up as it's drawn. The three numbers above
  /// are its own, used with no name or a name that's gone.
  public var color: String?

  public init(x: Float = 0, y: Float, blur: Float, opacity: Float, lightness: Float = 0, chroma: Float = 0, hue: Float = 0,
              color: String? = nil) {
    self.color = color
    self.x = x
    self.y = y
    self.blur = blur
    self.opacity = opacity
    self.lightness = lightness
    self.chroma = chroma
    self.hue = hue
  }

  /// With any linked colour written into its own numbers, and no link.
  public func unlinked(_ colors: NamedColors) -> GlassShadow {
    var shadow = self
    if let token = color.flatMap(colors) {
      shadow.lightness = Float(token.l.value)
      shadow.chroma = Float(token.c.value)
      shadow.hue = Float(token.h.value)
    }
    shadow.color = nil
    return shadow
  }

  /// As ZeroKit's liquid field takes it, its opacity scaled by `strength`.
  public func field(_ strength: Float, _ colors: NamedColors) -> LiquidFieldShadow {
    var color = self.color.flatMap(colors)?.value
      ?? DisplayColor.oklch(Double(lightness), Double(chroma), Double(hue))
    color.w = opacity * strength
    return LiquidFieldShadow(color: color, offsetPt: SIMD2(x, y), blurPt: blur)
  }
}

/// Everything about how a piece of glass is drawn: its material, the shadows it casts and how
/// near two faces come before they flow together.
public struct GlassStyle: Codable, Equatable, Sendable {
  /// What a liquid field draws.
  public static let maxShadows = 2
  /// The built-in merge: buttons 3 pt apart lean toward each other without
  /// merging at rest.
  public static let defaultMerge: Float = 5

  public var material: GlassMaterial
  public var shadows: [GlassShadow]
  /// The smooth-minimum radius between faces drawn as one group (pt). Two shapes join once their
  /// gap is under half of this.
  public var merge: Float
  /// The named colour its tint takes ("palette.blue"). The tint's strength stays its own, and so do
  /// its red, green and blue, used with no name or a name that's gone.
  public var tintColor: String?

  public init(material: GlassMaterial, shadows: [GlassShadow] = [], merge: Float = GlassStyle.defaultMerge,
              tintColor: String? = nil) {
    self.tintColor = tintColor
    self.material = material
    self.shadows = shadows
    self.merge = merge
  }

  /// As it draws: with its linked tint looked up.
  public func resolved(_ colors: NamedColors) -> GlassStyle {
    guard let linked = tintColor.flatMap(colors)?.value else { return self }
    var style = self
    (style.material.tint.x, style.material.tint.y, style.material.tint.z) = (linked.x, linked.y, linked.z)
    return style
  }

  /// Back to its own tint, starting as the colour it was linked to.
  public func unlinkedTint(_ colors: NamedColors) -> GlassStyle {
    var style = resolved(colors)
    style.tintColor = nil
    return style
  }

  /// The shadows that show, as ZeroKit's liquid field takes them.
  public func fieldShadows(_ strength: Float = 1, _ colors: NamedColors) -> [LiquidFieldShadow] {
    shadows.filter { $0.opacity * strength > 0.001 }.prefix(Self.maxShadows).map { $0.field(strength, colors) }
  }

  /// `a` to `b` at `t`, for a surface that morphs from one style to another (a select opening).
  public static func mix(_ a: GlassStyle, _ b: GlassStyle, _ t: Float, _ colors: NamedColors) -> GlassStyle {
    if t <= 0 { return a }
    if t >= 1 { return b }
    var material = a.material
    let rows: [WritableKeyPath<GlassMaterial, SIMD4<Float>>] = [
      \.lens, \.innerRefraction, \.outerRefraction, \.frost, \.blurProfile, \.faceDark, \.faceLight, \.faceLightFill,
      \.edgeBleed, \.bleedDark, \.bleedLight, \.ringShadow, \.tint, \.tintModel, \.specular, \.diffuse, \.bevel,
      \.bevelAxis, \.reducedDark, \.reducedLight,
    ]
    for row in rows { material[keyPath: row] = simd_mix(a.material[keyPath: row], b.material[keyPath: row], SIMD4(repeating: t)) }
    if t > 0.5 { material.dispersionStyle = b.material.dispersionStyle }
    // A shadow only one side has fades in place.
    func faded(_ s: GlassShadow) -> GlassShadow {
      var s = s
      s.opacity = 0
      return s
    }
    let shadows = (0..<max(a.shadows.count, b.shadows.count)).map { i in
      let from = i < a.shadows.count ? a.shadows[i] : faded(b.shadows[i])
      let to = i < b.shadows.count ? b.shadows[i] : faded(a.shadows[i])
      let (start, end) = (from.unlinked(colors), to.unlinked(colors))
      func lerp(_ x: Float, _ y: Float) -> Float { x + (y - x) * t }
      return GlassShadow(x: lerp(from.x, to.x), y: lerp(from.y, to.y), blur: lerp(from.blur, to.blur),
                         opacity: lerp(from.opacity, to.opacity), lightness: lerp(start.lightness, end.lightness),
                         chroma: lerp(start.chroma, end.chroma), hue: lerp(start.hue, end.hue))
    }
    return GlassStyle(material: material, shadows: shadows, merge: a.merge + (b.merge - a.merge) * t)
  }
}
