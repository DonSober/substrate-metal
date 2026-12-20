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
  /// `.avatar`: `linear-gradient(45deg, …)` from `oklch(63.41% 0.2016 281.22)` at the bottom-left
  /// to `oklch(70.942% 0.15754 284.099)` at the top-right, clipped to sRGB.
  public static let avatarStart = SIMD4<Float>(0.4784, 0.4510, 1, 1)
  public static let avatarEnd = SIMD4<Float>(0.5922, 0.5686, 1, 1)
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

  // MARK: Tables

  /// `--surface-recessed`: the tray around a table, ink at 2%.
  public static let tray = ink(0.02)
  /// `.doc-table-body`: the card, white at 20%.
  public static let card = SIMD4<Float>(1, 1, 1, 0.2)
  /// Every second row while nothing is selected: ink at 2%.
  public static let stripe = ink(0.02)
  /// `.doc-row-hover`: ink at 4% with `mix-blend-mode: hard-light`. Ink is under 50% grey, so
  /// hard light multiplies the backdrop, which over any backdrop is black at some alpha. On paper
  /// that is 4% × (1 − 2 × 0.188); Chrome's output measures 4% × 0.72, fill and edge alike.
  static let hardLightInk: Float = 0.72
  public static let rowHover = SIMD4<Float>(0, 0, 0, 0.04 * hardLightInk)
  /// Its inset hairline: the 12% hairline over the 4% fill (15.5%) blended the same way, drawn
  /// over the fill.
  public static let rowHoverEdge = SIMD4<Float>(0, 0, 0, 1 - (1 - 0.1552 * hardLightInk) / (1 - 0.04 * hardLightInk))
  /// The header's column dividers: ink at 10%.
  public static let divider = ink(0.1)
  /// Overdue: `oklch(66.67% 0.2243 36.78)`, clipped to sRGB.
  public static let overdue = SIMD4<Float>(1, 0.298, 0, 1)
  /// Paid: `oklch(64.46% 0.1994 145.57)`, clipped to sRGB.
  public static let paid = SIMD4<Float>(0, 0.6705, 0.2001, 1)
  /// A checked box: `oklch(66.9% 0.1837 248.81)`, clipped to sRGB.
  public static let checked = SIMD4<Float>(0, 0.5999, 1, 1)
  /// `.client-avatar`: its backdrop and its outer edge (ink 16% at 2x).
  public static let avatarFill = SIMD4<Float>(0.9608, 0.9608, 0.9608, 1)
  public static let avatarRing = SIMD4<Float>(0, 0, 0, 0.16)
}
