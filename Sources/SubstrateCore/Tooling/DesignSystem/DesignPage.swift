import CoreGraphics
import ZeroKitStyle

/// The design system's pages, in the order its sidebar lists them.
enum DesignPage: String, CaseIterable {
  case overview, colors, typography, radius, shadows, spacing, motion, iconography, focus, layers
  case button, textField, textArea, select, combobox, checkbox, `switch`, segmentedControl, tagInput, otpInput

  static let foundations = Array(allCases.prefix { $0 != .button }), primitives = Array(allCases.drop { $0 != .button })
  var isPrimitive: Bool { Self.primitives.contains(self) }

  var name: String {
    switch self {
    case .textField: "Text Field"
    case .textArea: "Text Area"
    case .segmentedControl: "Segmented Control"
    case .tagInput: "Tag Input"
    case .otpInput: "OTP Input"
    default: rawValue.prefix(1).uppercased() + rawValue.dropFirst()
    }
  }
  var title: String { self == .overview ? "Design System" : name }

  private var group: [DesignPage] { isPrimitive ? Self.primitives : Self.foundations }
  var previous: DesignPage? { neighbour(-1) }
  var next: DesignPage? { neighbour(1) }
  private func neighbour(_ step: Int) -> DesignPage? {
    let group = group, place = group.firstIndex(of: self)! + step
    return group.indices.contains(place) ? group[place] : nil
  }
}

/// A card of rows, maybe under a heading and a line about it.
struct DesignSection: Sendable {
  var title: String?
  var intro: String?
  var isStriped = true
  var rows: [DesignRow]

  init(_ title: String?, isStriped: Bool = true, _ rows: [DesignRow]) { self.init(title, nil, isStriped: isStriped, rows) }

  init(_ title: String?, _ intro: String?, isStriped: Bool = true, _ rows: [DesignRow]) {
    (self.title, self.intro, self.isStriped, self.rows) = (title, intro, isStriped, rows)
  }
}

struct DesignRow: Sendable {
  var title: String
  var detail: String
  var value: String?
  var preview: DesignPreview?

  init(_ title: String, _ detail: String, _ value: String? = nil, _ preview: DesignPreview? = nil) {
    (self.title, self.detail, self.value, self.preview) = (title, detail, value, preview)
  }
}

/// The picture at the start of a row.
enum DesignPreview: Sendable {
  case swatch(Paint), edge(Paint), ink(Paint, on: Paint? = nil)
  case sample(String, isMono: Bool)
  case corner(CGFloat)
  case card([Surface.Shadow])
  /// How wide a gap is.
  case gap(CGFloat)
  case height(CGFloat), touch
  case curve(DesignCurve), duration(Double), pattern(DesignPattern)
  case icon(String, CGFloat = 16, Paint = DesignLook.ink)
  case agent(DesignAgent)
  case ring(isInside: Bool = false), field(Paint)
  /// Which layer from the top is lit.
  case layer(Int)

  /// Whether pointing at its row plays it.
  var plays: Bool {
    switch self {
    case .duration, .pattern: true
    default: false
    }
  }
}

enum DesignPattern {
  case rise, pop, glide, sheen, twinkle, fade

  /// How small a pop starts.
  static let popScale = 0.86
  /// How faint a twinkling dot gets.
  static let twinkleLow = 0.16
}
enum DesignAgent { case still, working, person }

// MARK: What the pages say

extension DesignPage {
  var sections: [DesignSection] { Self.contents[self] ?? [] }

  // A row states its value once: what it says is written from what its picture draws.

  private static func swatch(_ name: String, _ variable: String, _ paint: Paint) -> DesignRow {
    DesignRow(name, "--aui-\(variable)", paint.css, .swatch(paint))
  }
  private static func edge(_ name: String, _ variable: String, _ paint: Paint) -> DesignRow {
    DesignRow(name, "--aui-\(variable)", paint.css, .edge(paint))
  }
  private static func ink(_ name: String, _ variable: String, _ paint: Paint, on ground: Paint? = nil) -> DesignRow {
    DesignRow(name, "--aui-\(variable)", paint.css, .ink(paint, on: ground))
  }
  private static func palette(_ name: String, _ hex: UInt32, _ isInk: Bool = false) -> DesignRow {
    isInk ? ink(name, name.lowercased(), Paint(hex)) : swatch(name, name.lowercased(), Paint(hex))
  }
  private static func radius(_ name: String, _ variable: String, _ points: CGFloat) -> DesignRow {
    DesignRow(name, "--aui-\(variable)", CSS.px(points), .corner(points))
  }
  /// The ring is the edge its picture draws, written before its shadows.
  private static func shadow(_ name: String, _ shadows: [Surface.Shadow]) -> DesignRow {
    let ring = DesignLook.edge.css.map { "0 0 0 \(CSS.px(DesignLook.edgeWidth)) \($0)" }
    return DesignRow("Shadow \(name)", "--aui-shadow-\(name)", ([ring].compactMap { $0 } + shadows.map(\.css)).joined(separator: ", "), .card(shadows))
  }
  /// A step of the grid. Its bar is one and a half times as wide.
  private static func step(_ points: CGFloat, _ use: String) -> DesignRow {
    DesignRow(CSS.px(points), use, CSS.number(points / 16) + "rem", .gap(points * 1.5))
  }
  /// A control's height. Its picture is three quarters as tall.
  private static func height(_ name: String, _ use: String, _ points: CGFloat) -> DesignRow {
    DesignRow(name, use, CSS.px(points), .height(points * 0.75))
  }
  private static func curve(_ name: String, _ use: String, _ curve: DesignCurve) -> DesignRow {
    DesignRow(name, use, curve.css, .curve(curve))
  }
  private static func duration(_ name: String, _ use: String, ms: Int) -> DesignRow {
    DesignRow(name, use, "\(ms)ms", .duration(Double(ms) / 1000))
  }
  private static func icon(_ points: CGFloat, _ use: String, _ note: String? = nil) -> DesignRow {
    DesignRow(CSS.px(points), use, note, .icon("Folder", points))
  }

  /// What a twinkling mark's rows say.
  private static let twinkle = "opacity 1 → \(CSS.number(DesignPattern.twinkleLow))"
  /// Colours that more than one row draws.
  private static let primary = Paint(0xffffff, 0.9), warning: UInt32 = 0xffb35c

  private static let contents: [DesignPage: [DesignSection]] = [
    .colors: [
      DesignSection("Text", [
        ink("Ink", "ink", Paint(0xffffff, 0.9)),
        ink("Muted", "muted", Paint(0xffffff, 0.46)),
        ink("Placeholder", "placeholder", Paint(0xffffff, 0.3)),
      ]),
      DesignSection("Surfaces", [
        palette("Surface", 0x1c1c1e),
        swatch("Subtle", "subtle", Paint(0xffffff, 0.04)),
        palette("Overlay", 0x1f1f22),
      ]),
      DesignSection("Borders", isStriped: false, [
        edge("Border", "border", Paint(0xffffff, 0.14)),
        edge("Border strong", "border-strong", Paint(0xffffff, 0.2)),
      ]),
      DesignSection("Actions", [
        swatch("Primary", "primary", primary),
        ink("On primary", "on-primary", Paint(0x161618), on: primary),
        swatch("Focus", "focus", DesignLook.focus),
      ]),
      DesignSection("Status", [
        palette("Danger", 0xff8a7a, true),
        swatch("Danger soft", "danger-soft", Paint(0xff6b5f, 0.14)),
        palette("Warning", warning, true),
        swatch("Warning soft", "warning-soft", Paint(0xf2a15c, 0.14)),
        palette("Success", 0x7dcf9f, true),
        swatch("Success soft", "success-soft", Paint(0x7dcf9f, 0.14)),
        palette("Info", 0x4fb0fe, true),
        swatch("Info soft", "info-soft", Paint(0x4fb0fe, 0.14)),
      ]),
      DesignSection("Palette", [
        palette("Blue", 0x4fb0fe), palette("Green", 0x7dcf9f), palette("Amber", 0xe6c24d), palette("Orange", 0xf2a15c), palette("Red", 0xff6b5f),
        palette("Pink", 0xf06db5), palette("Purple", 0xb98af0), palette("Teal", 0x4fc3b4), palette("Cyan", 0x5cc6ee),
      ]),
    ],
    .typography: [
      DesignSection(nil, isStriped: false, [
        DesignRow("Font", "--aui-font", nil, .sample("Ag", isMono: false)),
        DesignRow("Font mono", "--aui-font-mono", nil, .sample("0x", isMono: true)),
      ]),
    ],
    .radius: [
      DesignSection(nil, [
        radius("Radius sm", "radius-sm", 5),
        radius("Radius", "radius", 7),
        radius("Radius lg", "radius-lg", 10),
      ]),
    ],
    .shadows: [
      DesignSection(nil, isStriped: false, [
        shadow("card", DesignLook.cardShadow),
        shadow("popover", DesignLook.popoverShadow),
      ]),
    ],
    .spacing: [
      DesignSection("Steps", "A 2px grid. Most gaps are 4, 6 or 8; padding is 12 or 16. Odd steps (5, 7) only where an edge would look off by a pixel.", [
        step(2, "Within a pair – a count next to its icon, a title over its second line"),
        step(4, "Icon to label in chips and badges, between rows in a menu"),
        step(6, "Icon to label in buttons and list rows, between segments"),
        step(8, "The default gap between controls in a row"),
        step(12, "Padding inside rows and fields, between groups in a card"),
        step(16, "Padding of cards and panels"),
        step(24, "Between sections of a page or a dialog"),
      ]),
      DesignSection("Control heights", "Buttons, fields, selects and segmented controls share the three heights, so a row of them lines up.", [
        height("Small", "Toolbars, chips, dense tables", 24),
        height("Medium", "The default button and field", 28),
        height("Large", "Forms and dialogs", 32),
      ]),
      DesignSection("Touch", [
        DesignRow("Coarse pointers",
                  "On touch screens every control grows to at least 32–40px and its text to 16px, so a phone doesn't zoom into a field", "pointer: coarse", .touch),
      ]),
    ],
    .motion: [
      DesignSection("Easing", isStriped: false, [
        curve("Ease", "--aui-ease", .ease),
        curve("Spring", "Only for a pop – a small overshoot, never on movement across the screen", .spring),
      ]),
      DesignSection("Durations", "Short by default. Anything a person waits for stays under a quarter second; exits run a little faster than entrances.", [
        duration("Instant", "Hover and press colors, a pressed button's dip", ms: 120),
        duration("Quick", "Fades, a chevron turning, a tooltip appearing", ms: 160),
        duration("Standard", "Menus and popovers opening, a highlight gliding, a branch folding open", ms: 220),
        duration("Calm", "Larger morphs – a card moving to its new place, a panel resizing", ms: 320),
        duration("Slow", "Entrances of whole lists, staggered 30–60ms per item", ms: 420),
      ]),
      DesignSection("Patterns", "Hover a row to play it. Each component uses one eye-catching motion at most.", [
        DesignRow("Rise", "New content fades in from 4px below – messages, rows, cards", "opacity, translateY", .pattern(.rise)),
        DesignRow("Pop", "Something chosen settles with a small overshoot – a picked day, a star", "scale \(CSS.number(DesignPattern.popScale)) → 1",
                  .pattern(.pop)),
        DesignRow("Glide", "One highlight moves to the next item instead of jumping – menus, tabs", "transform", .pattern(.glide)),
        DesignRow("Sheen", "Loading: a soft light sweeps across gray placeholders", "background-position", .pattern(.sheen)),
        DesignRow("Twinkle", "An agent at work: its pixel mark pulses in a diagonal wave", twinkle, .pattern(.twinkle)),
      ]),
      DesignSection("Reduced motion", [
        DesignRow("prefers-reduced-motion", "Every component turns its movement off and keeps only the change of state – a fade at most", "reduce", .pattern(.fade)),
      ]),
    ],
    .iconography: [
      DesignSection("Sizes", [
        icon(12, "Chevrons, carets and icons inside small text"),
        icon(14, "Small buttons, menu rows, chips"),
        icon(16, "The default – buttons, fields, list rows, toolbars", "default"),
        icon(20, "Empty states and the tiles of cards"),
      ]),
      DesignSection("Color", "Icons are quiet: the muted text color at rest, the ink color on hover or when on. Color only where it carries a state.", [
        DesignRow("At rest", "Toolbars, rows, field icons", "--aui-muted", .icon("Settings", 16, DesignLook.muted)),
        DesignRow("Hover, pressed, on", "The control is under the pointer or switched on", "--aui-ink", .icon("Settings")),
        DesignRow("State", "Inside a badge or a notice – never on a plain button", "--aui-warning", .icon("Warning", 16, Paint(warning))),
      ]),
      DesignSection("Agents", "An AI agent or assistant is always its pixel mark – never sparkles, a robot or a magic wand.", [
        DesignRow("Agent", "A 3×3 grid of 3px squares in a 16px box, mirrored, from the agent's id – at least five squares", "the agent's color", .agent(.still)),
        DesignRow("Working", "While the agent writes, the squares twinkle in a diagonal wave", twinkle, .agent(.working)),
        DesignRow("Person", "Next to an agent, a person is the full nine squares in the ink color", "--aui-ink", .agent(.person)),
      ]),
    ],
    .focus: [
      DesignSection("The ring", "One ring everywhere, so a keyboard user always finds the same mark. Only for the keyboard – a click never shows it.", [
        DesignRow("Color", "--aui-focus", DesignLook.focus.css, .ring()),
        DesignRow("Width", "A solid outline – it follows the control's own corners, so no extra radius is needed",
                  "outline: \(CSS.px(DesignLook.ringWidth)) solid", .ring()),
        DesignRow("When", "Keyboard focus only, never on a mouse click or a tap", ":focus-visible", .ring()),
      ]),
      DesignSection("Gap", isStriped: false, [
        DesignRow("Outside", "The default – buttons, links, switches, cards", "outline-offset: 2px", .ring()),
        DesignRow("Inside", "Where an outside ring would be cut or collide: rows and options in a scroller, segments flush in a track, cells",
                  "outline-offset: -2px", .ring(isInside: true)),
      ]),
      DesignSection("Text fields", "Inputs, text areas, composers and search fields get no ring – typing already shows where you are.", isStriped: false, [
        DesignRow("At rest", "A hairline edge", "--aui-border", .field(DesignLook.line)),
        DesignRow("Focused", "Only the edge firms up; buttons inside the field (clear, show, copy) still get the ring", "--aui-border-strong",
                  .field(Paint(0xededed, 0.28))),
      ]),
    ],
    .layers: [
      DesignSection("From top to bottom",
                    "Overlays don't compete with a z-index: the browser's top layer puts them above everything, inside any scroll area or card.", [
        DesignRow("Modal", "Dialogs and alert dialogs – native <dialog> with showModal(); the page behind is locked and inert", "top layer + ::backdrop", .layer(0)),
        DesignRow("Overlays", "Menus, popovers, tooltips, hover cards, pickers – the popover attribute; nothing on the page can cut them off", "top layer", .layer(1)),
        DesignRow("Toasts", "Fixed to a corner of the window, above the page and below an open dialog", "position: fixed", .layer(2)),
        DesignRow("Inside a component", "Sticky heads, line numbers, a dragged thumb – small steps that never leave the item", "z-index: 1–6", .layer(3)),
        DesignRow("Page", "Everything else – no z-index at all", "auto", .layer(4)),
      ]),
    ],
  ]
}

// MARK: As CSS writes them

private enum CSS {
  /// A whole number has no ".0".
  static func number<Value: BinaryFloatingPoint & CustomStringConvertible>(_ value: Value) -> String {
    value == value.rounded() ? String(Int(value)) : value.description
  }
  /// Nothing has no unit.
  static func px<Value: BinaryFloatingPoint & CustomStringConvertible>(_ value: Value) -> String { value == 0 ? "0" : number(value) + "px" }

  /// A hex when it's solid, and rgba when it isn't.
  static func color(_ color: SIMD4<Float>) -> String {
    let parts = [color.x, color.y, color.z].map { Int(($0 * 255).rounded()) }
    guard color.w < 1 else {
      let hex = String(parts[0] << 16 | parts[1] << 8 | parts[2], radix: 16)
      return "#" + String(repeating: "0", count: 6 - hex.count) + hex
    }
    return "rgba(\(parts[0]), \(parts[1]), \(parts[2]), \(number(color.w)))"
  }
}

private extension Paint {
  /// Nil unless it's a colour of its own: the palette's and a token's change with the theme.
  var css: String? {
    guard case .fixed(var color) = source else { return nil }
    color.w *= strength
    return CSS.color(color)
  }
}

private extension Surface.Shadow {
  /// One layer of a box-shadow. Its blur is twice `sigma`.
  var css: String { "\(CSS.px(x)) \(CSS.px(y)) \(CSS.px(sigma * 2)) \(CSS.color(color))" }
}

private extension DesignCurve {
  var css: String { "cubic-bezier(" + [x1, y1, x2, y2].map { CSS.number($0) }.joined(separator: ", ") + ")" }
}
