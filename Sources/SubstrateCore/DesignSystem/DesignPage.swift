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

enum DesignPattern { case rise, pop, glide, sheen, twinkle, fade }
enum DesignAgent { case still, working, person }

// MARK: What the pages say

extension DesignPage {
  var sections: [DesignSection] { Self.contents[self] ?? [] }

  private static func color(_ name: String, _ variable: String, _ value: String, _ preview: DesignPreview) -> DesignRow {
    DesignRow(name, "--aui-\(variable)", value, preview)
  }
  private static func palette(_ name: String, _ hex: UInt32, _ isInk: Bool = false) -> DesignRow {
    color(name, name.lowercased(), "#" + String(hex, radix: 16), isInk ? .ink(Paint(hex)) : .swatch(Paint(hex)))
  }

  private static let contents: [DesignPage: [DesignSection]] = [
    .colors: [
      DesignSection("Text", [
        color("Ink", "ink", "rgba(255, 255, 255, 0.9)", .ink(Paint(0xffffff, 0.9))),
        color("Muted", "muted", "rgba(255, 255, 255, 0.46)", .ink(Paint(0xffffff, 0.46))),
        color("Placeholder", "placeholder", "rgba(255, 255, 255, 0.3)", .ink(Paint(0xffffff, 0.3))),
      ]),
      DesignSection("Surfaces", [
        palette("Surface", 0x1c1c1e),
        color("Subtle", "subtle", "rgba(255, 255, 255, 0.04)", .swatch(Paint(0xffffff, 0.04))),
        palette("Overlay", 0x1f1f22),
      ]),
      DesignSection("Borders", isStriped: false, [
        color("Border", "border", "rgba(255, 255, 255, 0.14)", .edge(Paint(0xffffff, 0.14))),
        color("Border strong", "border-strong", "rgba(255, 255, 255, 0.2)", .edge(Paint(0xffffff, 0.2))),
      ]),
      DesignSection("Actions", [
        color("Primary", "primary", "rgba(255, 255, 255, 0.9)", .swatch(Paint(0xffffff, 0.9))),
        color("On primary", "on-primary", "#161618", .ink(Paint(0x161618), on: Paint(0xffffff, 0.9))),
        color("Focus", "focus", "rgba(77, 141, 255, 0.8)", .swatch(Paint(0x4d8dff, 0.8))),
      ]),
      DesignSection("Status", [
        palette("Danger", 0xff8a7a, true),
        color("Danger soft", "danger-soft", "rgba(255, 107, 95, 0.14)", .swatch(Paint(0xff6b5f, 0.14))),
        palette("Warning", 0xffb35c, true),
        color("Warning soft", "warning-soft", "rgba(242, 161, 92, 0.14)", .swatch(Paint(0xf2a15c, 0.14))),
        palette("Success", 0x7dcf9f, true),
        color("Success soft", "success-soft", "rgba(125, 207, 159, 0.14)", .swatch(Paint(0x7dcf9f, 0.14))),
        palette("Info", 0x4fb0fe, true),
        color("Info soft", "info-soft", "rgba(79, 176, 254, 0.14)", .swatch(Paint(0x4fb0fe, 0.14))),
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
        DesignRow("Radius sm", "--aui-radius-sm", "5px", .corner(5)),
        DesignRow("Radius", "--aui-radius", "7px", .corner(7)),
        DesignRow("Radius lg", "--aui-radius-lg", "10px", .corner(10)),
      ]),
    ],
    .shadows: [
      DesignSection(nil, isStriped: false, [
        DesignRow("Shadow card", "--aui-shadow-card", "0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 1px 2px rgba(0, 0, 0, 0.4)", .card(DesignLook.cardShadow)),
        DesignRow("Shadow popover", "--aui-shadow-popover", "0 0 0 0.5px rgba(255, 255, 255, 0.12), 0 12px 24px rgba(0, 0, 0, 0.6)",
                  .card(DesignLook.popoverShadow)),
      ]),
    ],
    .spacing: [
      DesignSection("Steps", "A 2px grid. Most gaps are 4, 6 or 8; padding is 12 or 16. Odd steps (5, 7) only where an edge would look off by a pixel.", [
        DesignRow("2px", "Within a pair – a count next to its icon, a title over its second line", "0.125rem", .gap(3)),
        DesignRow("4px", "Icon to label in chips and badges, between rows in a menu", "0.25rem", .gap(6)),
        DesignRow("6px", "Icon to label in buttons and list rows, between segments", "0.375rem", .gap(9)),
        DesignRow("8px", "The default gap between controls in a row", "0.5rem", .gap(12)),
        DesignRow("12px", "Padding inside rows and fields, between groups in a card", "0.75rem", .gap(18)),
        DesignRow("16px", "Padding of cards and panels", "1rem", .gap(24)),
        DesignRow("24px", "Between sections of a page or a dialog", "1.5rem", .gap(36)),
      ]),
      DesignSection("Control heights", "Buttons, fields, selects and segmented controls share the three heights, so a row of them lines up.", [
        DesignRow("Small", "Toolbars, chips, dense tables", "24px", .height(18)),
        DesignRow("Medium", "The default button and field", "28px", .height(21)),
        DesignRow("Large", "Forms and dialogs", "32px", .height(24)),
      ]),
      DesignSection("Touch", [
        DesignRow("Coarse pointers",
                  "On touch screens every control grows to at least 32–40px and its text to 16px, so a phone doesn't zoom into a field", "pointer: coarse", .touch),
      ]),
    ],
    .motion: [
      DesignSection("Easing", isStriped: false, [
        DesignRow("Ease", "--aui-ease", "cubic-bezier(0.22, 1, 0.36, 1)", .curve(.ease)),
        DesignRow("Spring", "Only for a pop – a small overshoot, never on movement across the screen", "cubic-bezier(0.34, 1.56, 0.64, 1)", .curve(.spring)),
      ]),
      DesignSection("Durations", "Short by default. Anything a person waits for stays under a quarter second; exits run a little faster than entrances.", [
        DesignRow("Instant", "Hover and press colors, a pressed button's dip", "120ms", .duration(0.12)),
        DesignRow("Quick", "Fades, a chevron turning, a tooltip appearing", "160ms", .duration(0.16)),
        DesignRow("Standard", "Menus and popovers opening, a highlight gliding, a branch folding open", "220ms", .duration(0.22)),
        DesignRow("Calm", "Larger morphs – a card moving to its new place, a panel resizing", "320ms", .duration(0.32)),
        DesignRow("Slow", "Entrances of whole lists, staggered 30–60ms per item", "420ms", .duration(0.42)),
      ]),
      DesignSection("Patterns", "Hover a row to play it. Each component uses one eye-catching motion at most.", [
        DesignRow("Rise", "New content fades in from 4px below – messages, rows, cards", "opacity, translateY", .pattern(.rise)),
        DesignRow("Pop", "Something chosen settles with a small overshoot – a picked day, a star", "scale 0.86 → 1", .pattern(.pop)),
        DesignRow("Glide", "One highlight moves to the next item instead of jumping – menus, tabs", "transform", .pattern(.glide)),
        DesignRow("Sheen", "Loading: a soft light sweeps across gray placeholders", "background-position", .pattern(.sheen)),
        DesignRow("Twinkle", "An agent at work: its pixel mark pulses in a diagonal wave", "opacity 1 → 0.2", .pattern(.twinkle)),
      ]),
      DesignSection("Reduced motion", [
        DesignRow("prefers-reduced-motion", "Every component turns its movement off and keeps only the change of state – a fade at most", "reduce", .pattern(.fade)),
      ]),
    ],
    .iconography: [
      DesignSection("Sizes", [
        DesignRow("12px", "Chevrons, carets and icons inside small text", nil, .icon("Folder", 12)),
        DesignRow("14px", "Small buttons, menu rows, chips", nil, .icon("Folder", 14)),
        DesignRow("16px", "The default – buttons, fields, list rows, toolbars", "default", .icon("Folder")),
        DesignRow("20px", "Empty states and the tiles of cards", nil, .icon("Folder", 20)),
      ]),
      DesignSection("Color", "Icons are quiet: the muted text color at rest, the ink color on hover or when on. Color only where it carries a state.", [
        DesignRow("At rest", "Toolbars, rows, field icons", "--aui-muted", .icon("Settings", 16, DesignLook.muted)),
        DesignRow("Hover, pressed, on", "The control is under the pointer or switched on", "--aui-ink", .icon("Settings")),
        DesignRow("State", "Inside a badge or a notice – never on a plain button", "--aui-warning", .icon("Warning", 16, Paint(0xffb35c))),
      ]),
      DesignSection("Agents", "An AI agent or assistant is always its pixel mark – never sparkles, a robot or a magic wand.", [
        DesignRow("Agent", "A 3×3 grid of 3px squares in a 16px box, mirrored, from the agent's id – at least five squares", "the agent's color", .agent(.still)),
        DesignRow("Working", "While the agent writes, the squares twinkle in a diagonal wave", "opacity 1 → 0.2", .agent(.working)),
        DesignRow("Person", "Next to an agent, a person is the full nine squares in the ink color", "--aui-ink", .agent(.person)),
      ]),
    ],
    .focus: [
      DesignSection("The ring", "One ring everywhere, so a keyboard user always finds the same mark. Only for the keyboard – a click never shows it.", [
        DesignRow("Color", "--aui-focus", "rgba(77, 141, 255, 0.8)", .ring()),
        DesignRow("Width", "A solid outline – it follows the control's own corners, so no extra radius is needed", "outline: 2px solid", .ring()),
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
