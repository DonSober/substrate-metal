import CoreGraphics
import simd
import ZeroKitCore
import ZeroKitUIAdapter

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
    /// Kept by reference: a kind is handed from call to call, and copying each of its closures cost more than drawing.
    private final class Values: Sendable {
      let name: String
      let style: StateStyle
      let heights: @Sendable () -> CGFloat
      let paddings: @Sendable () -> CGFloat
      let pillHeights: @Sendable () -> CGFloat
      let pillPaddings: @Sendable () -> CGFloat
      let gaps: @Sendable () -> CGFloat
      let wordPaddings: @Sendable () -> CGFloat
      let wordInks: @Sendable () -> Float
      let texts: @Sendable () -> TextStyle
      let inks: @Sendable (RenderContext) -> SIMD4<Float>
      let washes: @Sendable (RenderContext) -> Surface.WashColors
      let isAlwaysFlat: Bool
      let drawTray: @MainActor @Sendable (Drawing, CGRect) -> Void
      let drawPills: @MainActor @Sendable (Drawing, [Pill]) -> Void

      init(name: String, style: StateStyle, heights: @escaping @Sendable () -> CGFloat, paddings: @escaping @Sendable () -> CGFloat,
           pillHeights: @escaping @Sendable () -> CGFloat, pillPaddings: @escaping @Sendable () -> CGFloat,
           gaps: @escaping @Sendable () -> CGFloat, wordPaddings: @escaping @Sendable () -> CGFloat,
           wordInks: @escaping @Sendable () -> Float, texts: @escaping @Sendable () -> TextStyle,
           inks: @escaping @Sendable (RenderContext) -> SIMD4<Float>, washes: @escaping @Sendable (RenderContext) -> Surface.WashColors,
           isAlwaysFlat: Bool, drawTray: @escaping @MainActor @Sendable (Drawing, CGRect) -> Void,
           drawPills: @escaping @MainActor @Sendable (Drawing, [Pill]) -> Void) {
        self.name = name
        self.style = style
        self.heights = heights
        self.paddings = paddings
        self.pillHeights = pillHeights
        self.pillPaddings = pillPaddings
        self.gaps = gaps
        self.wordPaddings = wordPaddings
        self.wordInks = wordInks
        self.texts = texts
        self.inks = inks
        self.washes = washes
        self.isAlwaysFlat = isAlwaysFlat
        self.drawTray = drawTray
        self.drawPills = drawPills
      }
    }
    private let values: Values

    public var name: String { values.name }
    /// How its pills look in each state, where an element doesn't say.
    public var style: StateStyle { values.style }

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
      values = Values(name: name, style: style, heights: height, paddings: padding, pillHeights: pillHeight, pillPaddings: pillPadding,
                      gaps: gap, wordPaddings: wordPadding, wordInks: wordInk, texts: text, inks: ink, washes: wash,
                      isAlwaysFlat: isAlwaysFlat, drawTray: tray, drawPills: pills)
    }

    public static func == (a: Kind, b: Kind) -> Bool { a.values === b.values || a.name == b.name }
    public func hash(into hasher: inout Hasher) { hasher.combine(name) }

    public var height: CGFloat { values.heights() }
    public var padding: CGFloat { values.paddings() }
    public var pillHeight: CGFloat { values.pillHeights() }
    public var pillPadding: CGFloat { values.pillPaddings() }
    public var gap: CGFloat { values.gaps() }
    public var wordPadding: CGFloat { values.wordPaddings() }
    public var wordInk: Float { values.wordInks() }
    public var text: TextStyle { values.texts() }
    public func ink(_ ctx: RenderContext) -> SIMD4<Float> { values.inks(ctx) }
    public func wash(_ ctx: RenderContext) -> Surface.WashColors { values.washes(ctx) }

    /// How wide a label is on a pill: to the nearest pixel, so what's beside it starts on one.
    public func width(_ label: String, _ measurer: TextMeasuring) -> CGFloat { text.width(label, measurer).rounded() }

    /// The layer what lies on it goes on.
    public func content(_ finish: Finish, _ layer: RenderLayer = .baseChrome) -> RenderLayer { values.isAlwaysFlat ? layer : finish.content(on: layer) }

    // MARK: Drawing

    /// The tray itself.
    @MainActor
    public func house(_ ctx: RenderContext, _ frame: CGRect, _ finish: Finish = .flat, opacity: Float = 1,
                      glass: RenderLayer = .glassChrome, layer: RenderLayer = .baseChrome) {
      values.drawTray(Drawing(ctx: ctx, finish: values.isAlwaysFlat ? .flat : finish, opacity: opacity, glass: glass, layer: layer), frame)
    }

    /// Its raised pills, all of them in one call.
    @MainActor
    public func pills(_ ctx: RenderContext, _ pills: [Pill], _ finish: Finish = .flat, opacity: Float = 1,
                      glass: RenderLayer = .glassChrome, layer: RenderLayer = .baseChrome) {
      values.drawPills(Drawing(ctx: ctx, finish: values.isAlwaysFlat ? .flat : finish, opacity: opacity, glass: glass, layer: layer), pills)
    }
  }
}

extension Tray.Kind {
  /// A tray in the context's own colours, light or dark, for before an app has designed one. Its sizes are the
  /// default look's (`LookTokens.standard`).
  public static let plain = Tray.Kind(
    "plain", height: LookTokens.standard.controlHeight, padding: 3, pillHeight: LookTokens.standard.rowHeight,
    pillPadding: LookTokens.standard.padding, gap: 3, text: TextStyle(.medium, LookTokens.standard.textSize), style: plainStyle,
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
