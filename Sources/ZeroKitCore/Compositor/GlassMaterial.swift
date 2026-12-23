import Foundation
import simd

/// Every tunable value of the Liquid Glass material, one row per stage of the effect
/// (`docs/zerokit/glass-material.md`). Mirrored field for field by `GlassMaterial` in the MSL, so
/// both sides share one layout (`ShaderTests` holds the stride).
///
/// A material holds resolved numbers: anything that depends on frost or appearance-independent
/// presets is worked out here, on the CPU, so the shader only reads. Light/dark pairs stay pairs;
/// the shader picks by the frame's appearance, as it always has.
///
/// The frame interns each distinct material once (`RenderContext.internGlassMaterial`) and a glass
/// instance carries its index (`params2.y`).
public struct GlassMaterial: Equatable, Codable, Sendable {
  // MARK: Refraction

  /// x: inner amount (pt, negative pulls inward), y: inner height (pt), z: strength (scales every
  /// refraction and the rim), w: chromatic dispersion (0 none; the fraction by which blue bends
  /// further than green, and red less).
  public var innerRefraction: SIMD4<Float>
  /// x: outer amount (pt), y: outer height (pt), z: its opacity on the rim's last point,
  /// w: how many mip levels sharper than the inner blur it samples.
  public var outerRefraction: SIMD4<Float>
  /// x: magnification of everything seen through the glass, about its centre (1 none, at least 1),
  /// y: how dispersion colours its fringes (`DispersionStyle`), zw: unused.
  public var lens: SIMD4<Float>

  /// How the colours of a dispersed edge are made (`lens.y`).
  public enum DispersionStyle: Int, CaseIterable, Sendable {
    /// Red, green and blue each sampled once. Strokes thinner than the split show green and magenta.
    case spectrum
    /// A smooth spread held to red-yellow on one side of an edge and blue-cyan on the other, with no
    /// green or magenta. Stylised, not physical.
    case warmCool
  }

  public var dispersionStyle: DispersionStyle {
    get { DispersionStyle(rawValue: Int(lens.y.rounded())) ?? .spectrum }
    set { lens.y = Float(newValue.rawValue) }
  }

  // MARK: Frost

  /// x: frost (0 clear … 1 regular; kept for the lab, the rows below are already resolved by it),
  /// y: inner blur radius at full blur (pt), z: blur-fill radius (pt), w: blur fill's mix into the face.
  public var frost: SIMD4<Float>
  /// The inner blur's profile from the deep interior to the rim (`blurAlpha`): x deep, y mid,
  /// z rim, w: depth of the deep end (pt; 0 = the shape's own smallest half size).
  public var blurProfile: SIMD4<Float>

  // MARK: Face colour matrix

  /// Dark appearance: x max-luma complement, y white point, z black point, w saturation.
  public var faceDark: SIMD4<Float>
  /// Light appearance, the same four.
  public var faceLight: SIMD4<Float>
  /// The straight-alpha fill the light matrix mixes in.
  public var faceLightFill: SIMD4<Float>

  // MARK: Edge bleed

  /// x: reach (pt; its displacement, height and blur), y: opacity dark, z: opacity light, w: unused.
  public var edgeBleed: SIMD4<Float>
  /// The bled colour's matrix, dark: x white, y black, z saturation, w unused.
  public var bleedDark: SIMD4<Float>
  /// …and light.
  public var bleedLight: SIMD4<Float>

  // MARK: Ring shadow

  /// x: offset down (pt), y: blur (pt), z: band width (in blurs), w: opacity.
  public var ringShadow: SIMD4<Float>

  // MARK: Tint

  /// Straight-alpha RGB stain, strength in alpha (`appleApplyGlassTint`).
  public var tint: SIMD4<Float>
  /// The perceptual tint's tone ramp: x dark tone (× the tint), y light tone (mix toward white),
  /// z chroma kept under a dark tint, w under a light one.
  public var tintModel: SIMD4<Float>

  // MARK: Rim light

  /// x: width (pt), y: spread as a cosine (0 lights the whole half facing the light; lower
  /// reaches further round, as `cos` of a wider angle), z: intensity, w: meniscus catch-light where
  /// shapes fuse. Cosines rather than angles, like the bevel's, so the shader does no trig.
  public var specular: SIMD4<Float>
  /// x: depth (pt), y: spread as a cosine, z: falloff, w: intensity.
  public var diffuse: SIMD4<Float>

  // MARK: Outer bevel

  /// x: width (pt), y: darkening, z: spread cosine dark, w: spread cosine light.
  public var bevel: SIMD4<Float>
  /// xy: the direction the bevel is lit from (unit vector, y down), zw: unused.
  public var bevelAxis: SIMD4<Float>

  // MARK: Accessibility

  /// The opaque face under Reduce Transparency, dark and light (straight RGBA).
  public var reducedDark: SIMD4<Float>
  public var reducedLight: SIMD4<Float>

  public init(innerRefraction: SIMD4<Float>, outerRefraction: SIMD4<Float>,
              lens: SIMD4<Float> = SIMD4(1, 0, 0, 0), frost: SIMD4<Float>,
              blurProfile: SIMD4<Float>, faceDark: SIMD4<Float>, faceLight: SIMD4<Float>,
              faceLightFill: SIMD4<Float>, edgeBleed: SIMD4<Float>, bleedDark: SIMD4<Float>,
              bleedLight: SIMD4<Float>, ringShadow: SIMD4<Float>, tint: SIMD4<Float>,
              tintModel: SIMD4<Float>, specular: SIMD4<Float>, diffuse: SIMD4<Float>,
              bevel: SIMD4<Float>, bevelAxis: SIMD4<Float>, reducedDark: SIMD4<Float>,
              reducedLight: SIMD4<Float>) {
    self.innerRefraction = innerRefraction
    self.outerRefraction = outerRefraction
    self.lens = lens
    self.frost = frost
    self.blurProfile = blurProfile
    self.faceDark = faceDark
    self.faceLight = faceLight
    self.faceLightFill = faceLightFill
    self.edgeBleed = edgeBleed
    self.bleedDark = bleedDark
    self.bleedLight = bleedLight
    self.ringShadow = ringShadow
    self.tint = tint
    self.tintModel = tintModel
    self.specular = specular
    self.diffuse = diffuse
    self.bevel = bevel
    self.bevelAxis = bevelAxis
    self.reducedDark = reducedDark
    self.reducedLight = reducedLight
  }

  /// Reads a saved material. A row the file doesn't have (saved before the row existed) keeps
  /// `liquidField`'s value, so adding one never makes older presets unreadable.
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self = .liquidField(frost: 0)
    func read(_ key: CodingKeys, _ row: WritableKeyPath<GlassMaterial, SIMD4<Float>>) throws {
      if let v = try c.decodeIfPresent(SIMD4<Float>.self, forKey: key) { self[keyPath: row] = v }
    }
    try read(.innerRefraction, \.innerRefraction)
    try read(.outerRefraction, \.outerRefraction)
    try read(.lens, \.lens)
    try read(.frost, \.frost)
    try read(.blurProfile, \.blurProfile)
    try read(.faceDark, \.faceDark)
    try read(.faceLight, \.faceLight)
    try read(.faceLightFill, \.faceLightFill)
    try read(.edgeBleed, \.edgeBleed)
    try read(.bleedDark, \.bleedDark)
    try read(.bleedLight, \.bleedLight)
    try read(.ringShadow, \.ringShadow)
    try read(.tint, \.tint)
    try read(.tintModel, \.tintModel)
    try read(.specular, \.specular)
    try read(.diffuse, \.diffuse)
    try read(.bevel, \.bevel)
    try read(.bevelAxis, \.bevelAxis)
    try read(.reducedDark, \.reducedDark)
    try read(.reducedLight, \.reducedLight)
  }

  /// The default material at `frost` (0 completely clear … 1 regular) with `tint`.
  public static func liquidField(frost: Float, tint: SIMD4<Float> = .zero) -> GlassMaterial {
    let f = max(0, min(1, frost))
    var m = GlassMaterial(
      innerRefraction: SIMD4(-60, 20, 1, 0),
      outerRefraction: SIMD4(49, 39.2, 0.6, 0.5),
      // Regular frost; `setFrost` below resolves these rows for `f`.
      frost: SIMD4(1, 5, 8, 0.5),
      blurProfile: SIMD4(0.8, 0.4, 0.5, 36),
      faceDark: SIMD4(0.65, 1.125, 0.125, 1.3),
      faceLight: SIMD4(1 - 0.94, 1.03, 0.40, 1.2),
      faceLightFill: SIMD4(1, 1, 1, 0.20),
      edgeBleed: SIMD4(68.6, 0.8, 0.5, 0),
      bleedDark: SIMD4(0.5, 0.125, 1.0, 0),
      bleedLight: SIMD4(1.0, 0.9, 1.2, 0),
      ringShadow: SIMD4(8, 5, 0.8, 0.06),
      tint: SIMD4(tint.x, tint.y, tint.z, max(0, min(1, tint.w))),
      tintModel: SIMD4(0.32, 0.58, 0.28, 0.55),
      specular: SIMD4(1, 0, 1, 0.35),
      // cos(0.65 × π/2): the diffuse glow spreads 65% as far round as the specular.
      diffuse: SIMD4(8, cos(Float(1.5707963) * 0.65), 11.3333, 1),
      bevel: SIMD4(0.5, 0.25, 0.25881904, -0.10452846),
      bevelAxis: SIMD4(0, -1, 0, 0),
      reducedDark: SIMD4(0.16, 0.19, 0.25, 1),
      reducedLight: SIMD4(0.92, 0.94, 0.97, 1)
    )
    m.setFrost(f)
    return m
  }

  /// The furthest this material reads the sharp backdrop from under itself (pt).
  var reachPt: Float {
    let strength = abs(innerRefraction.z)
    return max(abs(innerRefraction.x) * (1 + 1.45 * abs(innerRefraction.w)), abs(outerRefraction.x)) * strength
  }

  /// Re-resolves every frost-driven value for `frost`: both blurs, the face matrices, the light
  /// fill and the edge bleed. 0 is completely clear (no blur, the backdrop's colours untouched), 1
  /// regular frosted glass. Everything else, the tint included, is left as tuned.
  public mutating func setFrost(_ frost: Float) {
    let f = max(0, min(1, frost))
    self.frost = SIMD4(f, 5 * f, 8 * f, 0.5 * f)
    // Max-luma complement, white, black, saturation; (0, 1, 0, 1) changes nothing.
    let neutral = SIMD4<Float>(0, 1, 0, 1)
    faceDark = neutral + (SIMD4(0.65, 1.125, 0.125, 1.3) - neutral) * f
    faceLight = neutral + (SIMD4(1 - 0.94, 1.03, 0.40, 1.2) - neutral) * f
    faceLightFill.w = 0.20 * f
    edgeBleed.y = 0.8 * f
    edgeBleed.z = 0.5 * f
  }
}
