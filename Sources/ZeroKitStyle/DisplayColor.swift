import Foundation
import simd

/// Colours for the canvas, which draws in Display P3: ZeroKit's `CAMetalLayer`, glyph atlas,
/// textures and snapshots are all tagged P3, so every colour handed to it is read as a
/// gamma-encoded Display P3 value. The web writes its colours in OKLCH (and the odd sRGB value);
/// these turn them into P3 values, so a colour shows as Chrome shows it on a Mac's P3 display,
/// wide colours included, rather than clipped to sRGB.
///
/// Greys need no conversion: sRGB and Display P3 share their white point and transfer curve.
public enum DisplayColor {
  /// `oklch(l c h / alpha)`, `l` from 0 to 1. Colours outside P3 are brought in as CSS Color 4
  /// maps them (`css-color-4` §13.2): chroma reduced at constant lightness and hue until clipping
  /// what's left changes it by less than a just-noticeable difference.
  public static func oklch(_ l: Double, _ c: Double, _ h: Double, alpha: Float = 1) -> SIMD4<Float> {
    let p3 = mapToP3(l: l, c: c, h: h)
    return SIMD4(Float(p3.x), Float(p3.y), Float(p3.z), alpha)
  }

  /// An sRGB colour, components 0 to 1, as the same colour in Display P3.
  public static func srgb(_ r: Double, _ g: Double, _ b: Double, alpha: Float = 1) -> SIMD4<Float> {
    let linear = srgbToP3 * SIMD3(decode(r), decode(g), decode(b))
    return SIMD4(Float(encode(linear.x)), Float(encode(linear.y)), Float(encode(linear.z)), alpha)
  }

  // MARK: Gamut mapping

  /// CSS Color 4's just-noticeable difference and binary-search precision, in OKLab.
  private static let jnd = 0.02
  private static let epsilon = 0.0001

  /// Gamma-encoded P3, inside the gamut.
  static func mapToP3(l: Double, c: Double, h: Double) -> SIMD3<Double> {
    if l >= 1 { return SIMD3(1, 1, 1) }
    if l <= 0 { return SIMD3(0, 0, 0) }
    let origin = lab(l, c, h)
    let p3 = linearP3(origin)
    if inGamut(p3) { return encoded(p3) }
    var clipped = clip(p3)
    if deltaEOK(oklab(clipped), origin) < jnd { return encoded(clipped) }
    var lo = 0.0, hi = c, loInGamut = true
    while hi - lo > epsilon {
      let chroma = (lo + hi) / 2
      let current = lab(l, chroma, h)
      let candidate = linearP3(current)
      if loInGamut && inGamut(candidate) {
        lo = chroma
        continue
      }
      clipped = clip(candidate)
      let e = deltaEOK(oklab(clipped), current)
      if e < jnd {
        if jnd - e < epsilon { return encoded(clipped) }
        loInGamut = false
        lo = chroma
      } else {
        hi = chroma
      }
    }
    return encoded(clipped)
  }

  // MARK: Conversions (Björn Ottosson's OKLab; CSS Color 4's matrices)

  private static func lab(_ l: Double, _ c: Double, _ h: Double) -> SIMD3<Double> {
    SIMD3(l, c * cos(h * .pi / 180), c * sin(h * .pi / 180))
  }

  /// OKLab to linear sRGB, then to linear Display P3.
  static func linearP3(_ lab: SIMD3<Double>) -> SIMD3<Double> {
    let l_ = lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z
    let m_ = lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z
    let s_ = lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z
    let lms = SIMD3(l_ * l_ * l_, m_ * m_ * m_, s_ * s_ * s_)
    let srgb = SIMD3(
      4.0767416621 * lms.x - 3.3077115913 * lms.y + 0.2309699292 * lms.z,
      -1.2684380046 * lms.x + 2.6097574011 * lms.y - 0.3413193965 * lms.z,
      -0.0041960863 * lms.x - 0.7034186147 * lms.y + 1.7076147010 * lms.z)
    return srgbToP3 * srgb
  }

  /// Linear Display P3 to OKLab.
  public static func oklab(_ p3: SIMD3<Double>) -> SIMD3<Double> {
    let s = p3ToSrgb * p3
    let l = 0.4122214708 * s.x + 0.5363325363 * s.y + 0.0514459929 * s.z
    let m = 0.2119034982 * s.x + 0.6806995451 * s.y + 0.1073969566 * s.z
    let t = 0.0883024619 * s.x + 0.2817188376 * s.y + 0.6299787005 * s.z
    let (l_, m_, s_) = (cbrt(l), cbrt(m), cbrt(t))
    return SIMD3(
      0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_,
      1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_,
      0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_)
  }

  /// Linear sRGB to linear Display P3 (both D65), and back.
  static let srgbToP3 = simd_double3x3(rows: [
    SIMD3(0.8224621209, 0.1775378791, 0),
    SIMD3(0.0331941990, 0.9668058010, 0),
    SIMD3(0.0170826307, 0.0723974407, 0.9105199286),
  ])
  static let p3ToSrgb = srgbToP3.inverse

  private static func inGamut(_ p3: SIMD3<Double>) -> Bool {
    let tolerance = 1e-6
    return (0...2).allSatisfy { p3[$0] >= -tolerance && p3[$0] <= 1 + tolerance }
  }

  /// Clips in the encoded space, as CSS does.
  private static func clip(_ p3: SIMD3<Double>) -> SIMD3<Double> {
    SIMD3(decode(min(1, max(0, encode(p3.x)))), decode(min(1, max(0, encode(p3.y)))),
          decode(min(1, max(0, encode(p3.z)))))
  }

  private static func encoded(_ p3: SIMD3<Double>) -> SIMD3<Double> {
    SIMD3(min(1, max(0, encode(p3.x))), min(1, max(0, encode(p3.y))), min(1, max(0, encode(p3.z))))
  }

  private static func deltaEOK(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
    let d = a - b
    return (d * d).sum().squareRoot()
  }

  /// The sRGB transfer curve, which Display P3 shares (extended through zero for negatives).
  public static func encode(_ x: Double) -> Double {
    let a = abs(x)
    let v = a <= 0.0031308 ? 12.92 * a : 1.055 * pow(a, 1 / 2.4) - 0.055
    return x < 0 ? -v : v
  }

  public static func decode(_ x: Double) -> Double {
    let a = abs(x)
    let v = a <= 0.04045 ? a / 12.92 : pow((a + 0.055) / 1.055, 2.4)
    return x < 0 ? -v : v
  }
}
