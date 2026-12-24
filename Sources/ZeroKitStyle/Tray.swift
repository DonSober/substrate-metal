import CoreGraphics
import ZeroKitCore
import ZeroKitUIAdapter

/// What an element of a tray draws, and the control it's part of. How big it is and the space round it
/// are its `Box`'s, so an element brings its own spacing and a tray never has to know what it holds.
public struct Element {
  /// The control it shows the state of, by the id its `ElementControls` knows it by, and what finds its frame in a tray.
  public var id: String?
  /// Set, the element is a button on its own, and this is what VoiceOver calls it.
  public var label: String?
  /// How it looks in each state.
  public var style: StateStyle?
  /// Whether it's on a raised pill.
  public var isRaised = false
  public var opacity: Float = 1
  /// How much of what's on the pill shows. The pill itself stays.
  public var shown: Float = 1
  /// The name of the kind of tray it was measured for. Drawn in another, it stops a debug build.
  public let kind: String?
  public var draw: (@MainActor (Pen) -> Void)?

  public init(id: String? = nil, label: String? = nil, style: StateStyle? = nil, isRaised: Bool = false, opacity: Float = 1,
              shown: Float = 1, in tray: Tray.Kind? = nil, draw: (@MainActor (Pen) -> Void)? = nil) {
    self.id = id
    self.label = label
    self.style = style
    self.isRaised = isRaised
    self.opacity = opacity
    self.shown = shown
    kind = tray?.name
    self.draw = draw
  }
}

/// What an element draws itself with: its frame, its state's look and the layer it goes on.
@MainActor
public struct Pen {
  public let ctx: RenderContext
  public let frame: CGRect
  public let look: StateLook
  public let opacity: Float
  public let layer: RenderLayer
  /// The tray it's in, for its text style and spacing.
  public let kind: Tray.Kind
  /// The tray's ink, at full strength.
  public var color: SIMD4<Float>

  /// `color`: nil for the ink of its `kind`.
  public init(ctx: RenderContext, frame: CGRect, look: StateLook = StateLook(), opacity: Float = 1, layer: RenderLayer = .baseChrome,
              kind: Tray.Kind = .plain, color: SIMD4<Float>? = nil) {
    self.ctx = ctx
    self.frame = frame
    self.look = look
    self.opacity = opacity
    self.layer = layer
    self.kind = kind
    self.color = color ?? kind.ink(ctx)
  }

  public func icon(_ symbol: Symbol, ink: Float? = nil) {
    ctx.draw(symbol, center: CGPoint(x: frame.midX, y: frame.midY), color: color, opacity: (ink ?? look.ink) * opacity, layer: layer)
  }

  /// `leads`: at the pill's start and not its middle, so it stays put while the pill changes width.
  public func text(_ text: String, ink: Float? = nil, leads: Bool = false, opacity shown: Float = 1) {
    var color = color
    color.w = ink ?? look.ink
    let opacity = opacity * shown
    if leads {
      Surface.label(ctx, text, kind.text, x: frame.minX + kind.pillPadding, in: frame, color: color, opacity: opacity, layer: layer)
    } else {
      Surface.centredLabel(ctx, text, kind.text, in: frame, color: color, opacity: opacity, layer: layer)
    }
  }

  /// Text in a style of its own, from `x`, its capitals on the element's middle.
  public func text(_ text: String, _ style: TextStyle, x: CGFloat, ink: Float) {
    var color = color
    color.w = ink
    ctx.drawText(text, xPt: Float(x), yPt: Float(style.top(centringCapsOn: frame.midY, scale: CGFloat(ctx.scale))),
                 role: style.role, sizePt: style.size, color: color, opacity: opacity, layer: layer, features: style.features)
  }
}

/// The elements. Each has its space built in: drop one in a tray and the tray fits it. They're measured before
/// they're in it, so `in` has to be that tray's kind.
extension Box where Content == Element {
  /// A pill round something `inner` wide. `style`: nil for the look its tray's pills have.
  public static func pill(inner: CGFloat, id: String? = nil, label: String? = nil, style: StateStyle? = nil,
                          isRaised: Bool = true, in tray: Tray.Kind = .plain, _ draw: @escaping @MainActor (Pen) -> Void) -> Box {
    Box(Element(id: id, label: label, style: style ?? tray.style, isRaised: isRaised, in: tray, draw: draw), size: CGSize(width: inner, height: 0))
      .padding(x: tray.pillPadding).sized(height: .fixed(tray.pillHeight))
  }

  public static func pill(_ symbol: Symbol, id: String? = nil, label: String? = nil, style: StateStyle? = nil,
                          isRaised: Bool = true, in tray: Tray.Kind = .plain) -> Box {
    pill(inner: 16, id: id, label: label, style: style, isRaised: isRaised, in: tray) { $0.icon(symbol) }
  }

  public static func pill(_ text: String, _ measurer: TextMeasuring, id: String? = nil, label: String? = nil,
                          in tray: Tray.Kind = .plain) -> Box {
    pill(inner: tray.width(text, measurer), id: id, label: label, in: tray) { $0.text(text) }
  }

  /// A square, for something small: a caret, a ×. Raised, it's a round pill.
  public static func slot(id: String? = nil, label: String? = nil, style: StateStyle? = nil, isRaised: Bool = false,
                          in tray: Tray.Kind = .plain, _ draw: @escaping @MainActor (Pen) -> Void) -> Box {
    Box(Element(id: id, label: label, style: style, isRaised: isRaised, in: tray, draw: draw),
        size: CGSize(width: tray.pillHeight, height: tray.pillHeight))
  }

  /// A word between pills, like the “to” between two dates.
  public static func word(_ text: String, _ measurer: TextMeasuring, in tray: Tray.Kind = .plain) -> Box {
    Box(Element(in: tray) { $0.text(text, ink: $0.kind.wordInk) }, size: CGSize(width: tray.width(text, measurer), height: 0))
      .padding(x: tray.wordPadding).sized(height: .fixed(tray.pillHeight))
  }

  /// Pills that belong together, a little apart.
  public static func group(_ pills: [Box], in tray: Tray.Kind = .plain) -> Box { Box(.row, gap: tray.gap, pills) }

  /// Room that takes up whatever is left.
  public static var space: Box { Box().sized(width: .fill) }

  /// This element, changed.
  public func with(_ change: (inout Element) -> Void) -> Box {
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
public struct Tray {
  /// An element, and where it ended up.
  public struct Placed {
    public var element: Element
    public var frame: CGRect

    public init(element: Element, frame: CGRect) {
      self.element = element
      self.frame = frame
    }
  }

  public var items: [Box<Element>]
  /// For a tray with one raised pill that slides: which element it's under, between two on its way.
  public var slide: CGFloat?
  public var kind: Kind

  public init(_ items: [Box<Element>], slide: CGFloat? = nil, kind: Kind = .plain) {
    self.items = items
    self.slide = slide
    self.kind = kind
  }

  private var box: Box<Element> {
    Box(.row, items).padding(x: kind.padding).sized(height: .fixed(kind.height))
  }

  public var size: CGSize { box.size }

  /// Where everything goes in a tray at `frame`.
  public func place(in frame: CGRect) -> [Placed] { box.placed(in: frame) }

  /// Draws it and everything in it, with each element that's a button as one.
  @MainActor @discardableResult
  public func draw(_ ctx: RenderContext, in frame: CGRect, _ finish: Finish = .flat, layer: RenderLayer = .baseChrome,
                   controls: (any ElementControls)? = nil) -> [Placed] {
    kind.house(ctx, frame, finish, layer: layer)
    let placed = place(in: frame)
    Self.draw(ctx, placed, slide: slide, kind: kind, finish, layer: layer, controls: controls,
              whole: placed.count == 1 ? frame : nil)
    return placed
  }

  /// Draws elements that are already somewhere: a tray's, or ones on their way. `scale`: how much smaller
  /// or bigger than themselves their frames are, for a tray that comes and goes. `whole`: the tray, when
  /// all of it presses its one button.
  @MainActor
  public static func draw(_ ctx: RenderContext, _ placed: [Placed], slide: CGFloat? = nil, kind: Kind,
                          _ finish: Finish = .flat, opacity: Float = 1, scale: CGFloat = 1, glass: RenderLayer = .glassChrome,
                          layer: RenderLayer = .baseChrome, controls: (any ElementControls)? = nil, whole: CGRect? = nil) {
    // Plain loops, and no `withScale` that does nothing. A closure made on the main actor checks that it's there every time
    // a Swift 5 module calls it, and the standard library's `map` is in one: that was a third of the time spent here.
    var faces: [Pill] = []
    if let slide {
      faces = [Pill(frame: between(placed, slide))]
    } else {
      for item in placed where item.element.isRaised { faces.append(Pill(frame: item.frame, opacity: item.element.opacity)) }
    }
    kind.pills(ctx, faces, finish, opacity: opacity, glass: glass, layer: layer)

    let content = kind.content(finish, layer), ink = kind.ink(ctx), wash = kind.wash(ctx)
    for item in placed {
      let element = item.element, frame = item.frame
      assert(element.kind ?? kind.name == kind.name,
             "“\(element.id ?? "An element")” was measured for a \(element.kind ?? "") tray and lies in a \(kind.name) one: say `in:`")
      var look = StateLook()
      if let style = element.style { look = if let id = element.id { style.look(controls, id) } else { style.look(.rest) } }
      let shown = opacity * element.opacity * element.shown
      if shown > 0.002, frame.width > 0.5 {
        Surface.wash(ctx, frame, radius: frame.height / 2, look, wash, opacity: shown, layer: content)
        if let draw = element.draw {
          let full = scale == 1 ? frame : frame.insetBy(dx: (frame.width - frame.width / scale) / 2, dy: (frame.height - frame.height / scale) / 2)
          let pen = Pen(ctx: ctx, frame: full, look: look, opacity: shown, layer: content, kind: kind, color: ink)
          let size = look.size * Float(scale)
          if size == 1 { draw(pen) } else { ctx.withScale(size, pivotPt: CGPoint(x: frame.midX, y: frame.midY)) { draw(pen) } }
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
  public func placed(in frame: CGRect) -> [Tray.Placed] {
    var placed: [Tray.Placed] = []
    place(in: frame) { placed.append(.init(element: $0, frame: $1)) }
    return placed
  }
}

extension [Tray.Placed] {
  /// Where the element with an id is. Asking for one that isn't there is a mistake.
  public func frame(_ id: String) -> CGRect {
    guard let found = first(where: { $0.element.id == id }) else {
      assertionFailure("No element “\(id)” in this tray")
      return .zero
    }
    return found.frame
  }
}
