import simd

/// Colours from the web's `styles.css`. Ink is `oklch(30.92% 0 0)`. The ones the component browser
/// tunes read their token (`AppTokens.Palette`), so read them each time they're drawn: a `static let`
/// made from one keeps the old colour.
public enum Theme {
  public static var canvas: SIMD4<Float> { AppTokens.Palette.canvas.value }
  public static var ink: SIMD4<Float> { AppTokens.Palette.ink.value }
  public static let white = SIMD4<Float>(1, 1, 1, 1)

  public static func ink(_ alpha: Float) -> SIMD4<Float> {
    let ink = self.ink
    return SIMD4(ink.x, ink.y, ink.z, alpha)
  }
  private static func ink(_ strength: Token) -> SIMD4<Float> { ink(Float(strength.value)) }
  /// `from` to `to` at `t`, as premultiplied colours mix (a CSS colour transition, in sRGB).
  public static func mix(_ from: SIMD4<Float>, _ to: SIMD4<Float>, _ t: Float) -> SIMD4<Float> {
    let alpha = from.w + (to.w - from.w) * t
    guard alpha > 0 else { return .zero }
    let rgb = (SIMD3(from.x, from.y, from.z) * from.w * (1 - t) + SIMD3(to.x, to.y, to.z) * to.w * t) / alpha
    return SIMD4(rgb.x, rgb.y, rgb.z, alpha)
  }

  /// `--group-bg`: ink at 2%.
  public static var groupFill: SIMD4<Float> { ink(AppTokens.Palette.group) }
  /// `--hairline`: ink at 12%.
  public static var hairline: SIMD4<Float> { ink(AppTokens.Palette.hairline) }
  public static let hairlineWidth: Float = 0.5
  /// `--wash`: ink at 4%, the rail's hover and current-page fill.
  public static var wash: SIMD4<Float> { ink(0.04) }
  /// `.avatar`: `linear-gradient(45deg, …)` from `oklch(63.41% 0.2016 281.22)` at the bottom-left
  /// to `oklch(70.942% 0.15754 284.099)` at the top-right.
  public static let avatarStart = DisplayColor.oklch(0.6341, 0.2016, 281.22)
  public static let avatarEnd = DisplayColor.oklch(0.70942, 0.15754, 284.099)
  /// `.avatar` edge: ink at 20%.
  public static var avatarEdge: SIMD4<Float> { ink(0.2) }
  /// `.panel` corner radius.
  public static let panelRadius: Float = 19
  /// `--pill-bg`: white at 40%.
  public static let pillFill = SIMD4<Float>(1, 1, 1, 0.4)
  /// `--pill-shadow`'s two outer shadows (0 1px 1px and 1px 3px 4px), each ink at 2%.
  public static var pillShadow: SIMD4<Float> { ink(0.02) }
  /// Text and icons: 80% for labels and selected icons, 50% for secondary ones (`.view-toggle svg`).
  public static var labelInk: SIMD4<Float> { ink(AppTokens.Palette.label) }
  public static var mutedInk: SIMD4<Float> { ink(AppTokens.Palette.muted) }
  /// `.doc-secondary` and the like: 60%. A heading's subtitle: 40%.
  public static var secondaryInk: SIMD4<Float> { ink(AppTokens.Palette.secondary) }
  public static var faintInk: SIMD4<Float> { ink(AppTokens.Palette.faint) }
  /// `.new-invoice`: ink, darkening toward the bottom edge.
  public static var darkTray: SIMD4<Float> { ink }
  public static let darkTrayFoot = SIMD4<Float>(0.141, 0.141, 0.141, 1)
  /// `.new-invoice-face`: white at 5%.
  public static let newInvoiceFace = SIMD4<Float>(1, 1, 1, 0.05)

  // MARK: Tables

  /// `--surface-recessed`: the tray around a table, ink at 2%.
  public static var tray: SIMD4<Float> { ink(AppTokens.Palette.tray) }
  /// `.doc-table-body`: the card, white at 20%.
  public static var card: SIMD4<Float> { SIMD4(1, 1, 1, AppTokens.Palette.card.value.float) }
  /// Every second row while nothing is selected: ink at 2%.
  public static var stripe: SIMD4<Float> { ink(AppTokens.Palette.stripe) }
  /// `.doc-row-hover`: ink at 4% with `mix-blend-mode: hard-light`. Ink is under 50% grey, so
  /// hard light multiplies the backdrop, which over any backdrop is black at some alpha. On paper
  /// that is 4% × (1 − 2 × 0.188); Chrome's output measures 4% × 0.72, fill and edge alike.
  static let hardLightInk: Float = 0.72
  public static var rowHover: SIMD4<Float> { SIMD4(0, 0, 0, AppTokens.Palette.rowHover.value.float * hardLightInk) }
  /// Its inset hairline: the 12% hairline over the 4% fill (15.5%) blended the same way, drawn
  /// over the fill.
  public static var rowHoverEdge: SIMD4<Float> {
    let fill = AppTokens.Palette.rowHover.value, line = AppTokens.Palette.hairline.value
    let both = (line + fill - line * fill).float, over = 1 - fill.float * hardLightInk
    return SIMD4(0, 0, 0, 1 - (1 - both * hardLightInk) / over)
  }
  /// The header tab's fill, from 10% white at rest (0) to 2% ink under the pointer (1). Motion
  /// hands `oklch()` colours to the browser, which mixes them in Oklab, premultiplied.
  public static func headerTabFill(_ t: Float) -> SIMD4<Float> {
    let (l0, a0, l1, a1): (Float, Float, Float, Float) = (1, 0.1, 0.3092, 0.02)
    let alpha = a0 + (a1 - a0) * t
    let l = (l0 * a0 * (1 - t) + l1 * a1 * t) / alpha
    let linear = l * l * l
    let grey = linear <= 0.0031308 ? 12.92 * linear : 1.055 * pow(linear, 1 / 2.4) - 0.055
    return SIMD4(grey, grey, grey, alpha)
  }

  /// The header's column dividers: ink at 10%.
  public static var divider: SIMD4<Float> { ink(AppTokens.Palette.divider) }
  /// Overdue: `oklch(66.67% 0.2243 36.78)`.
  public static var overdue: SIMD4<Float> { AppTokens.Palette.overdue.value }
  /// Paid: `oklch(64.46% 0.1994 145.57)`.
  public static var paid: SIMD4<Float> { AppTokens.Palette.paid.value }
  /// A checked box: `oklch(66.9% 0.1837 248.81)`.
  public static var checked: SIMD4<Float> { AppTokens.Palette.checked.value }
  /// `.card-check`'s fill before it is checked: ink at 6%.
  public static var unchecked: SIMD4<Float> { ink(0.06) }
  /// The checkbox's 1 pt border from the UI kit: `oklch(64% 0 0)`, and `oklch(14.5% 0 0)` checked.
  public static let checkBorder = SIMD4<Float>(0.5489, 0.5489, 0.5489, 1)
  public static let checkedBorder = SIMD4<Float>(0.0394, 0.0394, 0.0394, 1)
  /// `--selected-tint`: `oklch(70.945% 0.16712 241.597 / 0.05)`.
  public static var selectedTint: SIMD4<Float> { AppTokens.Palette.selected.value }
  /// `.client-avatar`: its backdrop and its outer edge (ink 16% at 2x).
  public static let avatarFill = SIMD4<Float>(0.9608, 0.9608, 0.9608, 1)
  public static let avatarRing = SIMD4<Float>(0, 0, 0, 0.16)
}

private extension Double {
  var float: Float { Float(self) }
}
