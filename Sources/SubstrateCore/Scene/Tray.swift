import CoreGraphics
import ZeroKitCore
import ZeroKitUIAdapter

/// What an element of a tray draws, and the control it's part of. How big it is and the space round it
/// are its `Box`'s, so an element brings its own spacing and a tray never has to know what it holds.
struct Element {
  /// The control it shows the state of, by `HitID`, and what finds its frame in a tray.
  var id: String?
  /// Set, the element is a button on its own, and this is what VoiceOver calls it.
  var label: String?
  /// How it looks in each state.
  var style: StateStyle?
  /// Whether it's on a raised pill.
  var isRaised = false
  var opacity: Float = 1
  /// How much of what's on the pill shows. The pill itself stays.
  var shown: Float = 1
  var draw: (@MainActor (Pen) -> Void)?
}

/// What an element draws itself with: its frame, its state's look and the layer it goes on.
@MainActor
struct Pen {
  let ctx: RenderContext
  let frame: CGRect
  let look: StateLook
  let opacity: Float
  let layer: RenderLayer
  /// The tray's ink, at full strength.
  var color = Theme.ink

  func icon(_ icon: Icon, ink: Float? = nil) {
    ctx.draw(icon, center: CGPoint(x: frame.midX, y: frame.midY), color: color, opacity: (ink ?? look.ink) * opacity, layer: layer)
  }

  /// `leads`: at the pill's start and not its middle, so it stays put while the pill changes width.
  func text(_ text: String, ink: Float? = nil, leads: Bool = false, opacity shown: Float = 1) {
    var color = color
    color.w = ink ?? look.ink
    let opacity = opacity * shown
    if leads {
      Chrome.label(ctx, text, x: frame.minX + AppTokens.Pill.padding.cg, in: frame, color: color, opacity: opacity, layer: layer)
    } else {
      Chrome.centredLabel(ctx, text, in: frame, color: color, opacity: opacity, layer: layer)
    }
  }

  /// Text in a style of its own, from `x`, its capitals on the element's middle.
  func text(_ text: String, _ style: TextStyle, x: CGFloat, ink: Float) {
    var color = color
    color.w = ink
    ctx.drawText(text, xPt: Float(x), yPt: Float(style.top(centringCapsOn: frame.midY, scale: CGFloat(ctx.scale))),
                 role: style.role, sizePt: style.size, color: color, opacity: opacity, layer: layer, features: style.features)
  }
}

/// The elements. Each has its space built in: drop one in a tray and the tray fits it.
extension Box where Content == Element {
  /// A pill round something `inner` wide.
  static func pill(inner: CGFloat, id: String? = nil, label: String? = nil, style: StateStyle = AppTokens.States.pill,
                   isRaised: Bool = true, in tray: Tray.Kind = .standard, _ draw: @escaping @MainActor (Pen) -> Void) -> Box {
    Box(Element(id: id, label: label, style: style, isRaised: isRaised, draw: draw), size: CGSize(width: inner, height: 0))
      .padding(x: tray.pillPadding).sized(height: .fixed(tray.pillHeight))
  }

  static func pill(_ icon: Icon, id: String? = nil, label: String? = nil, style: StateStyle = AppTokens.States.pill,
                   isRaised: Bool = true, in tray: Tray.Kind = .standard) -> Box {
    pill(inner: 16, id: id, label: label, style: style, isRaised: isRaised, in: tray) { $0.icon(icon) }
  }

  static func pill(_ text: String, _ measurer: TextMeasuring, id: String? = nil, label: String? = nil,
                   in tray: Tray.Kind = .standard) -> Box {
    pill(inner: PeriodBarMetrics.width(text, measurer), id: id, label: label, in: tray) { $0.text(text) }
  }

  /// A square, for something small: a caret, a ×. Raised, it's a round pill.
  static func slot(id: String? = nil, label: String? = nil, style: StateStyle? = nil, isRaised: Bool = false,
                   in tray: Tray.Kind = .standard, _ draw: @escaping @MainActor (Pen) -> Void) -> Box {
    Box(Element(id: id, label: label, style: style, isRaised: isRaised, draw: draw),
        size: CGSize(width: tray.pillHeight, height: tray.pillHeight))
  }

  /// A word between pills, like the “to” between two dates.
  static func word(_ text: String, _ measurer: TextMeasuring, in tray: Tray.Kind = .standard) -> Box {
    Box(Element { $0.text(text, ink: AppTokens.Inks.word.alpha) },
        size: CGSize(width: PeriodBarMetrics.width(text, measurer), height: 0))
      .padding(x: AppTokens.Tray.wordPadding.cg).sized(height: .fixed(tray.pillHeight))
  }

  /// Pills that belong together, a little apart.
  static func group(_ pills: [Box], in tray: Tray.Kind = .standard) -> Box { Box(.row, gap: tray.gap, pills) }

  /// Room that takes up whatever is left.
  static var space: Box { Box().sized(width: .fill) }

  /// This element, changed.
  func with(_ change: (inout Element) -> Void) -> Box {
    var box = self
    if var element = box.content {
      change(&element)
      box.content = element
    }
    return box
  }
}

/// The house a row of elements lies in. It's as wide as they are, and all it decides is how near its
/// edge they come.
struct Tray {
  /// An element, and where it ended up.
  struct Placed {
    var element: Element
    var frame: CGRect
  }

  var items: [Box<Element>]
  /// For a tray with one raised pill that slides: which element it's under, between two on its way.
  var slide: CGFloat?
  var kind = Kind.standard

  init(_ items: [Box<Element>], slide: CGFloat? = nil, kind: Kind = .standard) {
    self.items = items
    self.slide = slide
    self.kind = kind
  }

  private var box: Box<Element> {
    Box(.row, items).padding(x: kind.padding).sized(height: .fixed(kind.height))
  }

  var size: CGSize { box.size }

  /// Where everything goes in a tray at `frame`.
  func place(in frame: CGRect) -> [Placed] { box.placed(in: frame) }

  /// Draws it and everything in it, with each element that's a button as one.
  @MainActor @discardableResult
  func draw(_ ctx: RenderContext, in frame: CGRect, _ surface: Appearance.ButtonSurface, layer: RenderLayer = .baseChrome,
            controls: PageControls?) -> [Placed] {
    kind.house(ctx, frame, surface, layer: layer)
    let placed = place(in: frame)
    Self.draw(ctx, placed, slide: slide, kind: kind, surface, layer: layer, controls: controls,
              whole: placed.count == 1 ? frame : nil)
    return placed
  }

  /// Draws elements that are already somewhere: a tray's, or ones on their way. `scale`: how much smaller
  /// or bigger than themselves their frames are, for a tray that comes and goes. `whole`: the tray, when
  /// all of it presses its one button.
  @MainActor
  static func draw(_ ctx: RenderContext, _ placed: [Placed], slide: CGFloat? = nil, kind: Kind = .standard,
                   _ surface: Appearance.ButtonSurface, opacity: Float = 1, scale: CGFloat = 1, glass: RenderLayer = .glassChrome,
                   layer: RenderLayer = .baseChrome, controls: PageControls?, whole: CGRect? = nil) {
    var faces = placed.filter(\.element.isRaised).map { (frame: $0.frame, opacity: $0.element.opacity) }
    if let slide { faces = [(between(placed, slide), 1)] }
    kind.pills(ctx, faces, surface, opacity: opacity, glass: glass, layer: layer)

    let content = kind.content(surface, layer)
    for (element, frame) in placed.lazy.map({ ($0.element, $0.frame) }) {
      let look = element.style.map { style in element.id.map { style.look(controls, $0) } ?? style.look(.rest) } ?? StateLook()
      let shown = opacity * element.opacity * element.shown
      if shown > 0.002, frame.width > 0.5 {
        Chrome.wash(ctx, frame, radius: frame.height / 2, look, opacity: shown, layer: content)
        if let draw = element.draw {
          let full = scale == 1 ? frame : frame.insetBy(dx: (frame.width - frame.width / scale) / 2, dy: (frame.height - frame.height / scale) / 2)
          ctx.withScale(look.size * Float(scale), pivotPt: CGPoint(x: frame.midX, y: frame.midY)) {
            draw(Pen(ctx: ctx, frame: full, look: look, opacity: shown, layer: content, color: kind.ink))
          }
        }
      }
      if let id = element.id, let label = element.label { controls?.button(ctx, id: id, frame: whole ?? frame, label: label) }
    }
  }

  private static func between(_ placed: [Placed], _ position: CGFloat) -> CGRect {
    guard let last = placed.indices.last else { return .zero }
    let at = min(max(0, position), CGFloat(last)), from = placed[Int(at)].frame, to = placed[min(Int(at) + 1, last)].frame
    let t = at - at.rounded(.down)
    return CGRect(x: from.minX + (to.minX - from.minX) * t, y: from.minY, width: from.width + (to.width - from.width) * t,
                  height: from.height)
  }
}

extension Box where Content == Element {
  func placed(in frame: CGRect) -> [Tray.Placed] {
    var placed: [Tray.Placed] = []
    place(in: frame) { placed.append(.init(element: $0, frame: $1)) }
    return placed
  }
}

extension [Tray.Placed] {
  /// Where the element with an id is.
  func frame(_ id: String) -> CGRect { first { $0.element.id == id }?.frame ?? .zero }
}
