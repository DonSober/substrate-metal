import CoreGraphics
import ZeroKitCore

extension Tray {
  /// The kinds of tray, each with the pills that go in it. A tray that has to differ is a new kind here,
  /// not numbers of a control's own.
  enum Kind: CaseIterable {
    /// In the page's bars.
    case standard
    /// Bigger, and over everything on the page: the selection bar.
    case floating
    /// Ink, with white on it: New invoice.
    case dark

    var height: CGFloat {
      switch self {
      case .standard: AppTokens.Page.controlHeight.cg
      case .floating: AppTokens.SelectionBar.height.cg
      case .dark: AppTokens.Page.controlHeight.cg - 2
      }
    }
    /// How near its ends the elements come.
    var padding: CGFloat {
      switch self {
      case .standard: AppTokens.Tray.padding.cg
      case .floating: AppTokens.SelectionBar.padding.cg
      case .dark: 2
      }
    }
    var pillHeight: CGFloat { self == .floating ? AppTokens.SelectionBar.buttonHeight.cg : AppTokens.Page.pillHeight.cg }
    var pillPadding: CGFloat { self == .floating ? AppTokens.SelectionBar.buttonPadding.cg : AppTokens.Pill.padding.cg }
    /// Between pills that belong together.
    var gap: CGFloat { self == .floating ? AppTokens.SelectionBar.gap.cg : AppTokens.Pill.gap.cg }
    /// What text and icons are drawn in, at the strength of their ink.
    var ink: SIMD4<Float> { self == .dark ? Theme.white : Theme.ink }

    /// The layer what lies on it goes on. Glass composites on its own, over anything below `.glassChrome`.
    func content(_ surface: Appearance.ButtonSurface, _ layer: RenderLayer) -> RenderLayer {
      self == .dark ? layer : Chrome.content(surface, layer)
    }

    // MARK: Drawing

    /// The tray itself. Glass goes on `glass`, anything else on `layer`.
    @MainActor
    func house(_ ctx: RenderContext, _ frame: CGRect, _ surface: Appearance.ButtonSurface, opacity: Float = 1,
               glass: RenderLayer = .glassChrome, layer: RenderLayer = .baseChrome) {
      let radius = self == .floating ? frame.height / 2 : min(PeriodBarMetrics.trayRadius, frame.height / 2)
      switch (self, surface) {
      case (.dark, _):
        ctx.addRect(frame, radiusPt: Float(radius), fill: Theme.darkTray, fillBottom: Theme.darkTrayFoot, gradientAxis: 0,
                    opacity: opacity, layer: layer)
      case (_, .glass):
        Chrome.glass(ctx, frame, radius: radius, style: (self == .floating ? GlassSurface.selectionBar : .tray).style,
                     opacity: opacity, layer: glass)
      case (.standard, .web): Chrome.tray(ctx, frame, opacity: opacity, layer: layer)
      case (.floating, .web):
        Self.lift(ctx, frame, [(0, 3, 2, 0.04), (0, 1, 0.5, 0.04)], fill: (0.6, 0.8), edge: 0.8009, opacity: opacity, layer: layer)
      }
    }

    /// Raised pills. At rest they share one piece of glass, so near ones lean together. One coming or
    /// going has its own opacity, which a shared piece can't give it.
    @MainActor
    func pills(_ ctx: RenderContext, _ pills: [(frame: CGRect, opacity: Float)], _ surface: Appearance.ButtonSurface,
               opacity: Float, glass: RenderLayer, layer: RenderLayer) {
      if self != .dark, surface == .glass {
        Chrome.glassFaces(ctx, pills.filter { $0.opacity >= 1 }.map(\.frame), surface: .pill, onHouse: true, opacity: opacity, layer: glass)
        for pill in pills where pill.opacity < 1 {
          Chrome.glassFaces(ctx, [pill.frame], surface: .pill, onHouse: true, opacity: opacity * pill.opacity, layer: glass)
        }
        return
      }
      for (frame, own) in pills {
        switch self {
        case .standard: Chrome.pill(ctx, frame, opacity: opacity * own, layer: layer)
        case .floating:
          Self.lift(ctx, frame, [(0, 1, 0.5, 0.02), (1, 3, 2, 0.02)], fill: (0.4, 0.6), edge: 0.7880, opacity: opacity * own, layer: layer)
        case .dark:
          ctx.addRect(frame, radiusPt: Float(frame.height / 2), fill: Theme.darkPill, opacity: opacity * own, layer: layer)
        }
      }
    }

    /// The web's floating pill: shadows, white brightening toward the foot, and a hairline from a light
    /// grey at the top to ink at the bottom. ZeroKit's borders take one colour, so that's drawn in bands.
    /// (The web also blurs what's behind by 4 px; ZeroKit has no backdrop blur yet.)
    @MainActor
    private static func lift(_ ctx: RenderContext, _ rect: CGRect, _ shadows: [(x: Float, y: Float, sigma: Float, ink: Float)],
                             fill: (top: Float, bottom: Float), edge: Float, opacity: Float, layer: RenderLayer) {
      let radius = Float(rect.height / 2)
      for shadow in shadows {
        ctx.addSoftShadow(rect, radiusPt: radius, sigmaPt: shadow.sigma, offsetYPt: shadow.y, offsetXPt: shadow.x,
                          color: Theme.ink(shadow.ink), opacity: opacity, clipsToShape: true, layer: layer)
      }
      ctx.addRect(rect, radiusPt: radius, fill: Theme.white(fill.top), fillBottom: Theme.white(fill.bottom), gradientAxis: 0,
                  opacity: opacity, layer: layer)
      let bands = 8, band = rect.height / CGFloat(bands), top = SIMD4<Float>(edge, edge, edge, 0.2), bottom = Theme.ink(0.2)
      for i in 0..<bands {
        let clip = CGRect(x: rect.minX - 1, y: rect.minY + CGFloat(i) * band, width: rect.width + 2, height: band)
        ctx.addRect(rect, radiusPt: radius, fill: .zero, border: top + (bottom - top) * ((Float(i) + 0.5) / Float(bands)),
                    borderWidthPt: Theme.hairlineWidth, opacity: opacity, clipPt: clip, layer: layer)
      }
    }
  }
}
