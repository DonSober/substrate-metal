import CoreGraphics
import ZeroKitCore

/// A colour by what it's for. It's settled as it's drawn, so it follows light and dark, and a tuned token.
public struct Paint: Sendable {
  /// Where its colour comes from.
  public enum Source: Sendable {
    case palette(Name)
    case fixed(SIMD4<Float>)
    case token(ColorToken)
    case computed(@Sendable (RenderContext) -> SIMD4<Float>)
  }
  /// One of the palette's.
  public enum Name: String, CaseIterable, Sendable {
    case canvas, surface, elevated, subtle, border, borderStrong, primary, secondary, muted, accent, accentSoft, good, warn, danger
  }

  public let source: Source
  /// How much of its source's own opacity it has.
  public private(set) var strength: Float = 1

  public init(_ name: Name) { source = .palette(name) }
  /// A colour of your own, the same in light and dark.
  public init(_ color: SIMD4<Float>) { source = .fixed(color) }
  /// As CSS writes one: `Paint(0x7dcf9f)`, or `Paint(0xffffff, 0.14)`.
  public init(_ hex: UInt32, _ opacity: Float = 1) {
    source = .fixed(SIMD4(Float(hex >> 16 & 255) / 255, Float(hex >> 8 & 255) / 255, Float(hex & 255) / 255, opacity))
  }
  public init(_ token: ColorToken) { source = .token(token) }
  /// Anything worked out as it's drawn.
  public init(_ compute: @escaping @Sendable (RenderContext) -> SIMD4<Float>) { source = .computed(compute) }

  /// The palette's, for what's under everything, and what lies on that.
  public static let canvas = Paint(.canvas), surface = Paint(.surface), elevated = Paint(.elevated), subtle = Paint(.subtle)
  public static let border = Paint(.border), borderStrong = Paint(.borderStrong)
  /// Text and icons.
  public static let primary = Paint(.primary), secondary = Paint(.secondary), muted = Paint(.muted)
  public static let accent = Paint(.accent), accentSoft = Paint(.accentSoft)
  public static let good = Paint(.good), warn = Paint(.warn), danger = Paint(.danger)
  public static let white = Paint(SIMD4(1, 1, 1, 1)), black = Paint(SIMD4(0, 0, 0, 1)), clear = Paint(SIMD4(0, 0, 0, 0))

  /// The same colour, this strong.
  public func opacity(_ strength: Float) -> Paint {
    var paint = self
    paint.strength *= strength
    return paint
  }

  public func color(_ ctx: RenderContext) -> SIMD4<Float> {
    var color: SIMD4<Float>
    switch source {
    case .fixed(let fixed): color = fixed
    case .token(let token): color = token.value
    case .computed(let compute): color = compute(ctx)
    case .palette(let name):
      color = switch name {
      case .canvas: ctx.palette.canvasBg
      case .surface: ctx.palette.surface
      case .elevated: ctx.palette.surfaceElevated
      case .subtle: ctx.palette.surfaceSubtle
      case .border: ctx.palette.border
      case .borderStrong: ctx.palette.borderStrong
      case .primary: ctx.palette.textPrimary
      case .secondary: ctx.palette.textSecondary
      case .muted: ctx.palette.textMuted
      case .accent: ctx.palette.accent
      case .accentSoft: ctx.palette.accentSoft
      case .good: ctx.palette.good
      case .warn: ctx.palette.warn
      case .danger: ctx.palette.danger
      }
    }
    color.w *= strength
    return color
  }
}
