import ZeroKitCore
import simd

/// Colours from the web's `styles.css`. Ink is `oklch(30.92% 0 0)`. The ones the component browser
/// tunes read their token (`AppTokens.Palette`), so read them each time they're drawn: a `static let`
/// made from one keeps the old colour.
public enum Theme {
  public static var canvas: SIMD4<Float> { AppTokens.Palette.canvas.value }
  public static var ink: SIMD4<Float> { AppTokens.Palette.ink.value }
  public static let white = SIMD4<Float>(1, 1, 1, 1)

  /// A text field's words and placeholder in ink, as strong as ZeroKit would draw them.
  @MainActor static func fieldColors(_ ctx: RenderContext) -> TextEditorColors {
    TextEditorColors(text: ink(ctx.palette.textPrimary.w), placeholder: ink(ctx.palette.textMuted.w))
  }

  public static func ink(_ alpha: Float) -> SIMD4<Float> {
    let ink = self.ink
    return SIMD4(ink.x, ink.y, ink.z, alpha)
  }
  private static func ink(_ strength: Token) -> SIMD4<Float> { ink(Float(strength.value)) }
  /// White at a tuned strength.
  static func white(_ strength: Token) -> SIMD4<Float> { SIMD4(1, 1, 1, Float(strength.value)) }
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
  public static var hairlineWidth: Float { Float(AppTokens.Page.hairline.value) }
  /// `--wash`: ink at 4%, the rail's hover and current-page fill.
  public static var wash: SIMD4<Float> { ink(AppTokens.Palette.railHover) }
  /// `.avatar`: `linear-gradient(45deg, …)` from `oklch(63.41% 0.2016 281.22)` at the bottom-left
  /// to `oklch(70.942% 0.15754 284.099)` at the top-right.
  public static var avatarStart: SIMD4<Float> { AppTokens.Palette.avatarStart.value }
  public static var avatarEnd: SIMD4<Float> { AppTokens.Palette.avatarEnd.value }
  /// `.avatar` edge: ink at 20%.
  public static var avatarEdge: SIMD4<Float> { ink(AppTokens.Palette.avatarEdge) }
  /// `.panel` corner radius.
  public static var panelRadius: Float { Float(AppTokens.Page.panelRadius.value) }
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
  public static var darkTrayFoot: SIMD4<Float> {
    let ink = self.ink
    return SIMD4(ink.x * 0.75, ink.y * 0.75, ink.z * 0.75, 1)
  }
  /// `.new-invoice-face`: white at 5%.
  public static let newInvoiceFace = SIMD4<Float>(1, 1, 1, 0.05)

  /// `.search-field:focus-within`'s edge: ink at 24%.
  public static var searchEdge: SIMD4<Float> { ink(AppTokens.Palette.searchEdge) }

  // MARK: Tables

  /// `--surface-recessed`: the tray around a table, ink at 2%.
  public static var tray: SIMD4<Float> { ink(AppTokens.Palette.tray) }
  /// `.doc-table-body`: the card, white at 20%.
  public static var card: SIMD4<Float> { white(AppTokens.Palette.card) }
  /// White washes under the pointer: a selection bar button (40%), a row's menu button (25%) and
  /// Show more (20%).
  public static var buttonHover: SIMD4<Float> { white(AppTokens.Palette.buttonHover) }
  public static var rowButton: SIMD4<Float> { white(AppTokens.Palette.rowButton) }
  public static var moreHover: SIMD4<Float> { white(AppTokens.Palette.moreHover) }
  /// Every second row while nothing is selected: ink at 2%.
  public static var stripe: SIMD4<Float> { ink(AppTokens.Palette.stripe) }
  /// `.doc-row-hover`: ink at 4% and its inset hairline. (The web blends both with hard light,
  /// which only darkens evenly for a grey ink; laid on plainly, they follow any ink.)
  public static var rowHover: SIMD4<Float> { ink(AppTokens.Palette.rowHover) }
  public static var rowHoverEdge: SIMD4<Float> { ink(AppTokens.Palette.hairline) }
  /// The header tab's fill, from 10% white at rest (0) to 2% ink under the pointer (1). Motion
  /// hands `oklch()` colours to the browser, which mixes them in Oklab, premultiplied.
  public static func headerTabFill(_ t: Float) -> SIMD4<Float> {
    let ink = AppTokens.Palette.ink
    let hue = ink.h.value * .pi / 180
    let (white, under) = (SIMD3<Double>(1, 0, 0), SIMD3(ink.l.value, ink.c.value * cos(hue), ink.c.value * sin(hue)))
    let (a0, a1) = (0.1, 0.02)
    let alpha = a0 + (a1 - a0) * Double(t)
    let lab = (white * a0 * Double(1 - t) + under * a1 * Double(t)) / alpha
    let chroma = (lab.y * lab.y + lab.z * lab.z).squareRoot()
    return DisplayColor.oklch(lab.x, chroma, atan2(lab.z, lab.y) * 180 / .pi, alpha: Float(alpha))
  }

  /// The header's column dividers: ink at 10%.
  public static var divider: SIMD4<Float> { ink(AppTokens.Palette.divider) }
  /// The “|” in a table's heading: ink at 20%. The paid ring's track: 10%.
  public static var headingDivider: SIMD4<Float> { ink(AppTokens.Palette.headingDivider) }
  public static var ringTrack: SIMD4<Float> { ink(AppTokens.Palette.ringTrack) }
  /// Overdue: `oklch(66.67% 0.2243 36.78)`.
  public static var overdue: SIMD4<Float> { AppTokens.Palette.overdue.value }
  /// Paid: `oklch(64.46% 0.1994 145.57)`.
  public static var paid: SIMD4<Float> { AppTokens.Palette.paid.value }
  /// A checked box: `oklch(66.9% 0.1837 248.81)`.
  public static var checked: SIMD4<Float> { AppTokens.Palette.checked.value }
  /// `.card-check`'s fill before it is checked: ink at 6%.
  public static var unchecked: SIMD4<Float> { ink(AppTokens.Palette.unchecked) }
  /// The checkbox's 1 pt border from the UI kit: `oklch(64% 0 0)`, and `oklch(14.5% 0 0)` checked.
  public static var checkBorder: SIMD4<Float> { AppTokens.Palette.checkBorder.value }
  public static var checkedBorder: SIMD4<Float> { AppTokens.Palette.checkedBorder.value }
  public static var tick: SIMD4<Float> { AppTokens.Palette.tick.value }
  /// `--selected-tint`: `oklch(70.945% 0.16712 241.597 / 0.05)`.
  public static var selectedTint: SIMD4<Float> { AppTokens.Palette.selected.value }
  /// `.client-avatar`: its backdrop and its outer edge (ink 16% at 2x).
  public static var avatarFill: SIMD4<Float> { AppTokens.Palette.avatarFill.value }
  public static var avatarRing: SIMD4<Float> { ink(AppTokens.Palette.avatarRing) }
}
