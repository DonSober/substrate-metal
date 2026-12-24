import CoreGraphics
import ZeroKitCore
import ZeroKitUIAdapter

/// Substrate's trays, each with the pills that go in it. A tray that has to differ is a new kind here,
/// not numbers of a control's own.
extension Tray.Kind {
  static let all: [Tray.Kind] = [standard, floating, dark]

  /// In the page's bars.
  static let standard = Tray.Kind(
    "standard", height: AppTokens.Page.controlHeight.cg, padding: AppTokens.Tray.padding.cg,
    pillHeight: AppTokens.Page.pillHeight.cg, pillPadding: AppTokens.Pill.padding.cg, gap: AppTokens.Pill.gap.cg,
    wordPadding: AppTokens.Tray.wordPadding.cg, wordInk: AppTokens.Inks.word.alpha, text: PeriodBarMetrics.text,
    style: AppTokens.States.pill, ink: { _ in Theme.ink }, wash: { _ in Chrome.washColors },
    tray: { drawing, frame in
      switch drawing.finish {
      case .flat: Chrome.tray(drawing.ctx, frame, opacity: drawing.opacity, layer: drawing.layer)
      case .glass:
        Chrome.glass(drawing.ctx, frame, radius: min(PeriodBarMetrics.trayRadius, frame.height / 2), style: GlassSurface.tray.style,
                     opacity: drawing.opacity, layer: drawing.glass)
      }
    },
    pills: { drawing, pills in
      switch drawing.finish {
      case .flat:
        for pill in pills { Chrome.pill(drawing.ctx, pill.frame, opacity: drawing.opacity * pill.opacity, layer: drawing.layer) }
      case .glass: glassPills(drawing, pills)
      }
    })

  /// Bigger, and over everything on the page: the selection bar.
  static let floating = Tray.Kind(
    "floating", height: AppTokens.SelectionBar.height.cg, padding: AppTokens.SelectionBar.padding.cg,
    pillHeight: AppTokens.SelectionBar.buttonHeight.cg, pillPadding: AppTokens.SelectionBar.buttonPadding.cg,
    gap: AppTokens.SelectionBar.gap.cg, wordPadding: AppTokens.Tray.wordPadding.cg, wordInk: AppTokens.Inks.word.alpha,
    text: PeriodBarMetrics.text, style: AppTokens.States.pill, ink: { _ in Theme.ink }, wash: { _ in Chrome.washColors },
    tray: { drawing, frame in
      switch drawing.finish {
      case .flat: lift(drawing, frame, [(0, 3, 2, 0.04), (0, 1, 0.5, 0.04)], fill: (0.6, 0.8), edge: 0.8009, opacity: drawing.opacity)
      case .glass:
        Chrome.glass(drawing.ctx, frame, radius: frame.height / 2, style: GlassSurface.selectionBar.style, opacity: drawing.opacity,
                     layer: drawing.glass)
      }
    },
    pills: { drawing, pills in
      switch drawing.finish {
      case .flat:
        for pill in pills {
          lift(drawing, pill.frame, [(0, 1, 0.5, 0.02), (1, 3, 2, 0.02)], fill: (0.4, 0.6), edge: 0.7880, opacity: drawing.opacity * pill.opacity)
        }
      case .glass: glassPills(drawing, pills)
      }
    })

  /// Ink, with white on it: New invoice.
  static let dark = Tray.Kind(
    "dark", height: AppTokens.Page.controlHeight.cg - 2, padding: 2, pillHeight: AppTokens.Page.pillHeight.cg,
    pillPadding: AppTokens.Pill.padding.cg, gap: AppTokens.Pill.gap.cg, wordPadding: AppTokens.Tray.wordPadding.cg,
    wordInk: AppTokens.Inks.word.alpha, text: PeriodBarMetrics.text, style: AppTokens.States.pill, isAlwaysFlat: true,
    ink: { _ in Theme.white }, wash: { _ in Chrome.washColors },
    tray: { drawing, frame in
      drawing.ctx.addRect(frame, radiusPt: Float(min(PeriodBarMetrics.trayRadius, frame.height / 2)), fill: Theme.darkTray,
                          fillBottom: Theme.darkTrayFoot, gradientAxis: 0, opacity: drawing.opacity, layer: drawing.layer)
    },
    pills: { drawing, pills in
      for pill in pills {
        drawing.ctx.addRect(pill.frame, radiusPt: Float(pill.frame.height / 2), fill: Theme.darkPill,
                            opacity: drawing.opacity * pill.opacity, layer: drawing.layer)
      }
    })

  @MainActor
  private static func glassPills(_ drawing: Tray.Drawing, _ pills: [Tray.Pill]) {
    Surface.glassPills(drawing.ctx, pills, style: GlassSurface.pill.style, colors: AppTokens.color(named:), opacity: drawing.opacity,
                       layer: drawing.glass)
  }

  /// The web's floating pill: shadows, white brightening toward the foot, and a hairline from a light
  /// grey at the top to ink at the bottom. ZeroKit's borders take one colour, so that's drawn in bands.
  /// (The web also blurs what's behind by 4 px; ZeroKit has no backdrop blur yet.)
  @MainActor
  private static func lift(_ drawing: Tray.Drawing, _ rect: CGRect, _ shadows: [(x: Float, y: Float, sigma: Float, ink: Float)],
                           fill: (top: Float, bottom: Float), edge: Float, opacity: Float) {
    let ctx = drawing.ctx, layer = drawing.layer, radius = Float(rect.height / 2)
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

// MARK: In the page's bars, unless told otherwise

extension Tray {
  init(_ items: [Box<Element>], slide: CGFloat? = nil) { self.init(items, slide: slide, kind: .standard) }
}

extension Box where Content == Element {
  static func pill(inner: CGFloat, id: String? = nil, label: String? = nil, style: StateStyle? = nil, isRaised: Bool = true,
                   _ draw: @escaping @MainActor (Pen) -> Void) -> Box {
    pill(inner: inner, id: id, label: label, style: style, isRaised: isRaised, in: .standard, draw)
  }

  static func pill(_ icon: Icon, id: String? = nil, label: String? = nil, style: StateStyle? = nil, isRaised: Bool = true,
                   in tray: Tray.Kind = .standard) -> Box {
    pill(icon.symbol, id: id, label: label, style: style, isRaised: isRaised, in: tray)
  }

  static func pill(_ text: String, _ measurer: TextMeasuring, id: String? = nil, label: String? = nil) -> Box {
    pill(text, measurer, id: id, label: label, in: .standard)
  }

  static func slot(id: String? = nil, label: String? = nil, style: StateStyle? = nil, isRaised: Bool = false,
                   _ draw: @escaping @MainActor (Pen) -> Void) -> Box {
    slot(id: id, label: label, style: style, isRaised: isRaised, in: .standard, draw)
  }

  static func word(_ text: String, _ measurer: TextMeasuring) -> Box { word(text, measurer, in: .standard) }

  static func group(_ pills: [Box]) -> Box { group(pills, in: .standard) }
}

extension Pen {
  func icon(_ icon: Icon, ink: Float? = nil) { self.icon(icon.symbol, ink: ink) }
}
