import CoreGraphics
import simd
import ZeroKitCore

extension Tray {
  /// A raised pill in a tray: where it is and how much of it shows.
  public struct Pill: Sendable {
    public var frame: CGRect
    public var opacity: Float

    public init(frame: CGRect, opacity: Float = 1) {
      self.frame = frame
      self.opacity = opacity
    }
  }

  /// What a kind draws its tray and pills with. Glass goes on `glass`, anything else on `layer`.
  public struct Drawing {
    public let ctx: RenderContext
    public let finish: Finish
    public let opacity: Float
    public let glass: RenderLayer
    public let layer: RenderLayer
  }

  /// A kind of tray and the pills that go in it: their sizes, ink and text, and how both are drawn. An app declares
  /// its own, and a tray that has to differ is a new kind, not numbers of a control's own.
  ///
  ///     extension Tray.Kind {
  ///       static let bar = Tray.Kind("bar", height: Sizes.bar.cg, …, tray: { … }, pills: { … })
  ///     }
  ///
  /// It's known by its name. Every value is read again each time it's needed, so write a token's `value` and a
  /// change to it shows in the next frame.
  public struct Kind: Hashable, Sendable {
    public let name: String
    /// How its pills look in each state, where an element doesn't say.
    public let style: StateStyle
    private let heights: @Sendable () -> CGFloat
    private let paddings: @Sendable () -> CGFloat
    private let pillHeights: @Sendable () -> CGFloat
    private let pillPaddings: @Sendable () -> CGFloat
    private let gaps: @Sendable () -> CGFloat
    private let wordPaddings: @Sendable () -> CGFloat
    private let wordInks: @Sendable () -> Float
    private let texts: @Sendable () -> TextStyle
    private let inks: @Sendable (RenderContext) -> SIMD4<Float>
    private let washes: @Sendable (RenderContext) -> Surface.WashColors
    private let isAlwaysFlat: Bool
    private let drawTray: @MainActor @Sendable (Drawing, CGRect) -> Void
    private let drawPills: @MainActor @Sendable (Drawing, [Pill]) -> Void

    /// - Parameters:
    ///   - padding: How near its ends the elements come.
    ///   - pillPadding: The space a pill brings on each side of what's on it.
    ///   - gap: Between pills that belong together.
    ///   - wordPadding: The space a word between pills brings on each side.
    ///   - wordInk: How strongly such a word shows, 0 to 1.
    ///   - ink: What text and icons are drawn in, at the strength of their look's ink.
    ///   - wash: What a pill's state lays over it.
    ///   - isAlwaysFlat: It's never drawn in glass, whatever finish it's asked for.
    ///   - pills: Draws all its raised pills at once, since near pieces of glass lean into each other.
    public init(_ name: String, height: @autoclosure @escaping @Sendable () -> CGFloat,
                padding: @autoclosure @escaping @Sendable () -> CGFloat, pillHeight: @autoclosure @escaping @Sendable () -> CGFloat,
                pillPadding: @autoclosure @escaping @Sendable () -> CGFloat, gap: @autoclosure @escaping @Sendable () -> CGFloat,
                wordPadding: @autoclosure @escaping @Sendable () -> CGFloat = 6,
                wordInk: @autoclosure @escaping @Sendable () -> Float = 0.5, text: @autoclosure @escaping @Sendable () -> TextStyle,
                style: StateStyle, isAlwaysFlat: Bool = false, ink: @escaping @Sendable (RenderContext) -> SIMD4<Float>,
                wash: @escaping @Sendable (RenderContext) -> Surface.WashColors,
                tray: @escaping @MainActor @Sendable (Drawing, CGRect) -> Void,
                pills: @escaping @MainActor @Sendable (Drawing, [Pill]) -> Void) {
      self.name = name
      self.style = style
      self.isAlwaysFlat = isAlwaysFlat
      heights = height
      paddings = padding
      pillHeights = pillHeight
      pillPaddings = pillPadding
      gaps = gap
      wordPaddings = wordPadding
      wordInks = wordInk
      texts = text
      inks = ink
      washes = wash
      drawTray = tray
      drawPills = pills
    }

    public static func == (a: Kind, b: Kind) -> Bool { a.name == b.name }
    public func hash(into hasher: inout Hasher) { hasher.combine(name) }

    public var height: CGFloat { heights() }
    public var padding: CGFloat { paddings() }
    public var pillHeight: CGFloat { pillHeights() }
    public var pillPadding: CGFloat { pillPaddings() }
    public var gap: CGFloat { gaps() }
    public var wordPadding: CGFloat { wordPaddings() }
    public var wordInk: Float { wordInks() }
    public var text: TextStyle { texts() }
    public func ink(_ ctx: RenderContext) -> SIMD4<Float> { inks(ctx) }
    public func wash(_ ctx: RenderContext) -> Surface.WashColors { washes(ctx) }

    /// How wide a label is on a pill: to the nearest pixel, so what's beside it starts on one.
    public func width(_ label: String, _ measurer: TextMeasuring) -> CGFloat { text.width(label, measurer).rounded() }

    /// The layer what lies on it goes on.
    public func content(_ finish: Finish, _ layer: RenderLayer) -> RenderLayer { isAlwaysFlat ? layer : finish.content(on: layer) }

    // MARK: Drawing

    /// The tray itself.
    @MainActor
    public func house(_ ctx: RenderContext, _ frame: CGRect, _ finish: Finish = .flat, opacity: Float = 1,
                      glass: RenderLayer = .glassChrome, layer: RenderLayer = .baseChrome) {
      drawTray(Drawing(ctx: ctx, finish: isAlwaysFlat ? .flat : finish, opacity: opacity, glass: glass, layer: layer), frame)
    }

    /// Its raised pills, all of them in one call.
    @MainActor
    public func pills(_ ctx: RenderContext, _ pills: [Pill], _ finish: Finish = .flat, opacity: Float = 1,
                      glass: RenderLayer = .glassChrome, layer: RenderLayer = .baseChrome) {
      drawPills(Drawing(ctx: ctx, finish: isAlwaysFlat ? .flat : finish, opacity: opacity, glass: glass, layer: layer), pills)
    }
  }
}

extension Tray.Kind {
  /// A tray in the context's own colours, light or dark, for before an app has designed one.
  public static let plain = Tray.Kind(
    "plain", height: 32, padding: 3, pillHeight: 26, pillPadding: 10, gap: 3, text: TextStyle(.medium, 13), style: plainStyle,
    ink: { at(1, $0.palette.textPrimary) }, wash: { Surface.WashColors(dark: at(1, $0.palette.textPrimary)) },
    tray: { drawing, frame in
      let ctx = drawing.ctx, colors = ctx.palette
      switch drawing.finish {
      case .flat:
        Surface.tray(ctx, frame, radius: frame.height / 2, fill: colors.surfaceSubtle, hairline: .init(colors.border),
                     opacity: drawing.opacity, layer: drawing.layer)
      case .glass:
        Surface.glass(ctx, frame, radius: frame.height / 2, style: GlassStyle(material: .liquidField(frost: 1, tint: colors.glassTint)),
                      opacity: drawing.opacity, layer: drawing.glass)
      }
    },
    pills: { drawing, pills in
      let ctx = drawing.ctx, colors = ctx.palette
      switch drawing.finish {
      case .flat:
        for pill in pills {
          Surface.pill(ctx, pill.frame, fill: colors.surfaceElevated, hairline: .init(colors.border),
                       shadows: [.init(SIMD4(0, 0, 0, 0.06), y: 1, sigma: 1)], opacity: drawing.opacity * pill.opacity, layer: drawing.layer)
        }
      case .glass:
        Surface.glassPills(ctx, pills, style: GlassStyle(material: .liquidField(frost: 1, tint: at(0.5, colors.surfaceElevated))),
                           opacity: drawing.opacity, layer: drawing.glass)
      }
    })

  private static let plainStyle = StateStyle(
    "plain.pill", "Pill", ink: .value(0.8), [.white, .shade, .edge, .ink, .size],
    [.hover: [.ink: 1, .shade: 0.05], .pressed: [.shade: 0.12, .size: 0.96]])

  private static func at(_ strength: Float, _ color: SIMD4<Float>) -> SIMD4<Float> { SIMD4(color.x, color.y, color.z, strength) }
}
