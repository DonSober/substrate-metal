import ZeroKitCore
import ZeroKitStyle
import simd

/// What the app draws in: a named colour (`ColorRole`), and black and white at the strength a control's state gives them. All of it
/// can be tuned while the app runs, so read it each time it's drawn: a `static let` made from one keeps the old colour.
public enum Theme {
  /// `Theme.color(.data.text.primary)`.
  static func color(_ role: ColorRole) -> SIMD4<Float> { role.color }

  /// The page behind everything.
  public static var canvas: SIMD4<Float> { color(.container.background.base) }
  public static var hairlineWidth: Float { Float(AppTokens.Size.hairline.value) }
  public static var panelRadius: Float { Float(AppTokens.Page.panelRadius.value) }

  static var black: SIMD4<Float> { AppTokens.Palette.black.value }
  static var white: SIMD4<Float> { AppTokens.Palette.white.value }
  /// At a strength that isn't a named colour's: a state's (`StateLook`), or one on its way to another.
  static func black(_ strength: Float) -> SIMD4<Float> { faded(black, strength) }
  static func white(_ strength: Float) -> SIMD4<Float> { faded(white, strength) }
  private static func faded(_ color: SIMD4<Float>, _ strength: Float) -> SIMD4<Float> { SIMD4(color.x, color.y, color.z, strength) }

  /// A text field's words, and those in it while it's empty.
  static var fieldColors: TextEditorColors { TextEditorColors(text: color(.input.text.primary), placeholder: color(.input.text.secondary)) }

  /// `from` to `to` at `t`, as premultiplied colours mix (a CSS colour transition, in sRGB).
  public static func mix(_ from: SIMD4<Float>, _ to: SIMD4<Float>, _ t: Float) -> SIMD4<Float> {
    let alpha = from.w + (to.w - from.w) * t
    guard alpha > 0 else { return .zero }
    let rgb = (SIMD3(from.x, from.y, from.z) * from.w * (1 - t) + SIMD3(to.x, to.y, to.z) * to.w * t) / alpha
    return SIMD4(rgb.x, rgb.y, rgb.z, alpha)
  }

  /// A row under the pointer.
  static var rowHover: SIMD4<Float> { black(Float(AppTokens.States.row.settled(.shade, in: .hover).value)) }
  /// The tab behind a column's name, from white at rest (0) to a shade under the pointer (1).
  static func headerTabFill(_ t: Float) -> SIMD4<Float> { mix(white(0.1), black(0.02), t) }
}
