import CoreGraphics
import ZeroKitComponents
import ZeroKitCore
import ZeroKitStyle

/// The playground's own looks. They aren't in its list of what to tune.
enum PlaygroundLook {
  static let ink = Paint { _ in Theme.black }, quiet = ink.opacity(0.6), faint = ink.opacity(0.42), line = ink.opacity(0.08), wash = ink.opacity(0.04)
  static let edge = ink.opacity(0.2), card = Paint(0xffffff, 0.7)
  static let changed = Paint(0x267aff)

  static let title = TextStyle(.semibold, 20, tracking: -0.2), name = TextStyle(.medium, 13), note = TextStyle(.regular, 12), small = TextStyle(.regular, 11)

  static let sidebar: CGFloat = 200, margin: CGFloat = 24, gap: CGFloat = 10

  static let nav = Style("nav") { $0.padding(12); $0.gap = 2; $0.align = .start; $0.width = Size(sidebar) }
  static let navHeading = Style("navHeading") { $0.padding(x: 10, y: 4); $0.top = 14 }
  static let navItem = Style("navItem") {
    $0.ringIsInside = true
    $0.padding(x: 10, y: 0)
    $0.gap = 6
    $0.height = 30
    $0.radius = 8
    $0.fills = true
    $0.ink = quiet
    $0.text = Lettering(name)
    $0.hover { $0.fill = wash; $0.ink = ink }
    $0.on { $0.fill = line; $0.ink = ink }
  }

  static let page = Style("page") { $0.gap = 24; $0.align = .start; $0.fills = true }
  static let words = Style("words") { $0.gap = 4; $0.align = .start; $0.fills = true }
  static let section = Style("section") { $0.gap = 10; $0.align = .start; $0.fills = true }
  static let tiles = Style("tiles") { $0.gap = Size(gap); $0.fills = true }
  static let tile = Style("tile") {
    $0.padding(4)
    $0.radius = 12
    $0.align = .start
    $0.fill = card
    $0.border = line
    $0.hover { $0.border = edge }
    $0.pressed { $0.scale = 0.98 }
  }
  static func picture(_ height: CGFloat) -> Style {
    Style { $0.height = Size(height); $0.fills = true; $0.radius = 9; $0.fill = wash }
  }
  static let foot = Style("foot") { $0.padding(x: 8, y: 7); $0.gap = 1; $0.align = .start; $0.fills = true }
  static let line1 = Style("line1") { $0.gap = 6; $0.fills = true }
  static let dot = Style("dot") { $0.width = 6; $0.height = 6; $0.radius = .round; $0.fill = changed }

  static let head = Style("head") { $0.gap = 12; $0.fills = true }
  static let turn = Style("turn") {
    $0.padding(x: 10, y: 0)
    $0.gap = 6
    $0.height = 30
    $0.radius = 8
    $0.ink = quiet
    $0.text = Lettering(name)
    $0.hover { $0.fill = wash; $0.ink = ink }
    $0.pressed { $0.scale = 0.96 }
  }
  static let strip = Style("strip") { $0.gap = 6 }
  static let chip = Style("chip") {
    $0.width = Size(chipSize)
    $0.height = Size(chipSize)
    $0.radius = 10
    $0.border = line
    $0.fill = card
    $0.padding(4)
    $0.ringIsInside = true
    $0.hover { $0.border = edge }
    $0.on { $0.border = ink; $0.borderWidth = 1.5 }
  }
  static let tip = Style("tip") {
    $0.padding(x: 9, y: 0)
    $0.height = 26
    $0.radius = 8
    $0.fill = ink
    $0.ink = .white
    $0.text = Lettering(TextStyle(.medium, 12))
  }
  static let chipSize: CGFloat = 48
  static let inUse = Style("inUse") { $0.gap = 8 }
}
