import ZeroKitCore
import simd

/// Colours from `styles.css` (OKLCH converted to sRGB). Ink is the web's `oklch(30.92% 0 0)`.
enum Theme {
  static let canvas = SIMD4<Float>(0.949, 0.949, 0.949, 1)
  static let ink = SIMD4<Float>(0.188, 0.188, 0.188, 1)

  static func ink(_ alpha: Float) -> SIMD4<Float> { SIMD4(0.188, 0.188, 0.188, alpha) }

  /// `--group-bg`: ink at 2%.
  static let groupFill = ink(0.02)
  /// `--hairline`: ink at 12%.
  static let hairline = ink(0.12)
  /// `--pill-bg`: white at 40%.
  static let pillFill = SIMD4<Float>(1, 1, 1, 0.4)
  /// `--pill-shadow`'s outer shadows: 1px 3px 4px and 0 1px 1px, both at ink 2%.
  static let pillShadow = ink(0.05)
  static let labelInk = ink(0.8)
  static let mutedInk = ink(0.5)
  static let placeholderInk = ink(0.4)
  static let darkTray = ink
  static let darkTrayFoot = SIMD4<Float>(0.141, 0.141, 0.141, 1)
  static let white = SIMD4<Float>(1, 1, 1, 1)
}
