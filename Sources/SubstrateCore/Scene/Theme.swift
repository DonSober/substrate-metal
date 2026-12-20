import simd

/// Colours from the web's `styles.css`, converted from OKLCH to sRGB. Ink is `oklch(30.92% 0 0)`.
public enum Theme {
  public static let canvas = SIMD4<Float>(0.949, 0.949, 0.949, 1)
  public static let ink = SIMD4<Float>(0.188, 0.188, 0.188, 1)
  public static let white = SIMD4<Float>(1, 1, 1, 1)

  public static func ink(_ alpha: Float) -> SIMD4<Float> { SIMD4(ink.x, ink.y, ink.z, alpha) }

  /// `--group-bg`: ink at 2%.
  public static let groupFill = ink(0.02)
  /// `--hairline`: ink at 12%.
  public static let hairline = ink(0.12)
  public static let hairlineWidth: Float = 0.5
  /// `--wash`: ink at 4%, the rail's hover and current-page fill.
  public static let wash = ink(0.04)
  /// `.avatar`: a 45° gradient between two violets (clipped to sRGB from the web's P3).
  public static let avatarTop = SIMD4<Float>(0.5922, 0.5686, 1, 1)
  public static let avatarBottom = SIMD4<Float>(0.4784, 0.4510, 1, 1)
  /// `.avatar` edge: ink at 20%.
  public static let avatarEdge = ink(0.2)
  /// `.panel` corner radius.
  public static let panelRadius: Float = 19
  /// `--pill-bg`: white at 40%.
  public static let pillFill = SIMD4<Float>(1, 1, 1, 0.4)
  /// `--pill-shadow`'s two outer shadows (1px 3px 4px and 0 1px 1px at ink 2%), folded into one.
  public static let pillShadow = ink(0.05)
  /// Text and icons: 80% for labels and selected icons, 50% for secondary ones (`.view-toggle svg`).
  public static let labelInk = ink(0.8)
  public static let mutedInk = ink(0.5)
  /// `.new-invoice`: ink, darkening toward the bottom edge.
  public static let darkTray = ink
  public static let darkTrayFoot = SIMD4<Float>(0.141, 0.141, 0.141, 1)
  /// `.new-invoice-face`: white at 5%.
  public static let newInvoiceFace = SIMD4<Float>(1, 1, 1, 0.05)
}
