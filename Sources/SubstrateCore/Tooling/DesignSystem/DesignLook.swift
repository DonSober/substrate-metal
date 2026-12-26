import CoreGraphics
import ZeroKitCore
import ZeroKitStyle

/// The design system pages' colours, text and styles. They are the design's own, dark in a light app, so none are the app's tokens.
enum DesignLook {
  static let canvas = Paint(0x121213), surface = Paint(0x19191b), raised = Paint(0x202022), lifted = Paint(0x1c1c1e)
  static let ink = Paint(0xededed), muted = Paint(0x8f8f8f), faint = Paint(0xffffff, 0.4), line = Paint(0xffffff, 0.05)
  /// The design's half-point rings, as faint as they look there: a border is a point wide.
  static let edge = Paint(0xffffff, 0.02)
  static let edgeWidth: Float = 1
  static let agent = Paint(0x4d8dff, 0.85), focus = Paint(0x4d8dff, 0.8), brand = Paint(0xf472b6)
  /// How wide the focus ring is.
  static let ringWidth: Float = 2

  static let title = TextStyle(.semibold, 24, tracking: -0.5), subtitle = TextStyle(.regular, 14)
  static let heading = TextStyle(.medium, 13), body = TextStyle(.regular, 13)
  static let name = TextStyle(.medium, 13.5), linkText = TextStyle(.regular, 13.5), note = TextStyle(.regular, 12)

  static let cardShadow = [Surface.Shadow(SIMD4(0, 0, 0, 0.4), y: 1, sigma: 1)]
  static let popoverShadow = [Surface.Shadow(SIMD4(0, 0, 0, 0.6), y: 12, sigma: 12)]

  // MARK: The page

  static let column: CGFloat = 720, margin: CGFloat = 28, top: CGFloat = 80, bottom: CGFloat = 96
  static let sidebar: CGFloat = 208

  static let page = Style("page") { $0.align = .start; $0.fills = true }
  static let heads = Style("heads") { $0.gap = 4; $0.align = .start; $0.bottom = 28 }
  static let sections = Style("sections") { $0.gap = 24; $0.align = .start; $0.fills = true }
  static let section = Style("section") { $0.align = .start; $0.fills = true; $0.gap = 8 }
  static let sectionWithIntro = section.with("sectionWithIntro") { $0.gap = 10 }
  static let sectionHead = Style("sectionHead") { $0.align = .start; $0.gap = 6; $0.leading = 2; $0.maxWidth = 602 }
  static let turns = Style("turns") { $0.top = 40; $0.fills = true }

  static let card = Style("card") {
    $0.padding(3)
    $0.fills = true
    $0.align = .start
    $0.radius = 12
    $0.fill = surface
    $0.border = edge
    $0.shadows = [Surface.Shadow(SIMD4(0, 0, 0, 0.03), y: 1, sigma: 1)]
  }
  static let icons = card.with("icons") { $0.padding(9); $0.gap = 2 }
  static let links = card.with("links") { $0.padding(7) }

  static let row = Style("row") {
    $0.ringIsInside = true
    $0.padding(x: 0, y: 8)
    $0.leading = 9
    $0.trailing = 13
    $0.gap = 14
    $0.minHeight = 56
    $0.radius = 9
    $0.fills = true
  }
  static let stripe = row.with("stripe") { $0.fill = raised }
  static let words = Style("words") { $0.align = .start; $0.fills = true }
  /// What a row opens to, under its words.
  static let opened = Style("opened") { $0.align = .start; $0.fills = true; $0.leading = 63; $0.trailing = 13; $0.bottom = 12 }

  static let turn = Style("turn") {
    $0.padding(x: 10, y: 0)
    $0.gap = 6
    $0.height = 32
    $0.radius = 8
    $0.ink = muted
    $0.text = Lettering(body)
    $0.hover { $0.fill = line; $0.ink = ink }
    $0.pressed { $0.scale = 0.97 }
  }
  static let opener = turn.with("opener") { $0.padding(0); $0.width = 24; $0.height = 24; $0.radius = 6 }
  static let link = Style("link") {
    $0.ringIsInside = true
    $0.padding(x: 12, y: 0)
    $0.height = 36
    $0.radius = 8
    $0.ink = ink
    $0.text = Lettering(linkText)
    $0.hover { $0.fill = line }
  }

  // MARK: The sidebar

  static let nav = Style("nav") { $0.padding(12); $0.gap = 2; $0.align = .start; $0.width = Size(sidebar) }
  static let navHeading = Style("navHeading") { $0.padding(x: 10, y: 6); $0.top = 10 }
  static let navItem = Style("navItem") {
    $0.ringIsInside = true
    $0.padding(x: 10, y: 0)
    $0.height = 30
    $0.radius = 8
    $0.fills = true
    $0.ink = muted
    $0.text = Lettering(body)
    $0.hover { $0.fill = line; $0.ink = ink }
    $0.on { $0.fill = raised; $0.ink = ink }
  }

  // MARK: The overview

  static let tiles = Style("tiles") { $0.gap = 10; $0.fills = true; $0.bottom = 8 }
  static let tile = Style("tile") {
    $0.padding(2)
    $0.radius = 12
    $0.fill = raised
    $0.hover { $0.fill = Paint(0x27272a) }
    $0.pressed { $0.scale = 0.98 }
  }
  static let tilePicture = Style("tilePicture") { $0.height = 92; $0.fills = true }
  static let tileFoot = Style("tileFoot") {
    $0.padding(x: 10, y: 0)
    $0.height = 36.6
    $0.fills = true
    $0.radius = 10
    $0.fill = surface
    $0.border = edge
    $0.text = Lettering(heading)
  }
  static func pieces(_ gap: Size) -> Style { Style { $0.gap = gap } }

  static let banner = Style("banner") {
    $0.padding(x: 16, y: 14)
    $0.gap = 14
    $0.fills = true
    $0.radius = 12
    $0.fill = Paint(0xdd0674, 0.14)
    $0.ink = brand
    $0.hover { $0.fill = Paint(0xdd0674, 0.2) }
    $0.pressed { $0.scale = 0.99 }
  }
  static let bannerWords = Style("bannerWords") { $0.gap = 3; $0.align = .start; $0.fills = true }
  static let bannerTitle = Style("bannerTitle") { $0.gap = 6; $0.fills = true }
  static let pill = Style("pill") {
    $0.padding(x: 7, y: 0)
    $0.height = 18
    $0.radius = .round
    $0.fill = brand.opacity(0.1)
    $0.text = Lettering(TextStyle(.medium, 11.5))
  }

  // MARK: Pictures

  static let picture = Style("picture") { $0.width = 40; $0.height = 40 }
  static let iconCell = Style("iconCell") { $0.padding(x: 0, y: 12); $0.bottom = 10; $0.gap = 6; $0.radius = 8 }
  static let demo = Style("demo") { $0.minHeight = 180; $0.fills = true; $0.padding(24) }
  static let demoRow = Style("demoRow") { $0.gap = 8 }

  static func shape(_ width: Size, _ height: Size, _ radius: Size, _ name: String? = nil, line: Int = #line,
                    _ look: @escaping @Sendable (inout Style.Draft) -> Void) -> Style {
    Style(name, line: line) { $0.width = width; $0.height = height; $0.radius = radius; look(&$0) }
  }
  static let bar = Style("bar") { $0.radius = 2; $0.fill = Paint(0xededed, 0.07); $0.border = Paint(0xededed, 0.05) }
  static let well = shape(32, 32, 8, "well") { $0.fill = Paint(0xededed, 0.04) }
  static let ring = shape(34, 24, 8, "ring") { $0.fill = surface; $0.border = focus; $0.borderWidth = ringWidth }
  static let ringInside = shape(38, 28, 9, "ringInside") { $0.fill = surface; $0.border = focus; $0.borderWidth = ringWidth }
  static let layer = shape(24, 6, 2, "layer") { $0.fill = surface; $0.border = edge }
  static let layerLit = layer.with("layerLit") { $0.fill = ink; $0.border = .clear }

  /// One corner of a shape: the rest of it is cut off.
  static let cornerCut = shape(40, 40, 8.9, "cornerCut") { $0.clips = true; $0.fill = Paint(0xffffff, 0.02); $0.leading = 10; $0.top = 10 }
  static let cornerCutSmall = shape(20, 20, 0, "cornerCutSmall") { $0.clips = true }
  static func corner(_ radius: CGFloat) -> Style {
    shape(80, 80, Size(radius)) { $0.border = Paint(0xffffff, 0.26); $0.borderWidth = 2 }
  }
}
