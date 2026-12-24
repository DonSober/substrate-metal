import CoreGraphics
import SubstrateMotion
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUIAdapter

/// A size a style is made of: a number, a `Token`, or anything worked out from some. It's read as it's drawn, so a
/// tuned token shows in the next frame.
public struct Size: Sendable, ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral {
  private enum Source: Sendable {
    case fixed(CGFloat)
    case token(Token)
    case computed(@Sendable () -> CGFloat)
  }
  private let source: Source

  public init(_ points: CGFloat) { source = .fixed(points) }
  public init(_ token: Token) { source = .token(token) }
  public init(_ compute: @escaping @Sendable () -> CGFloat) { source = .computed(compute) }
  public init(floatLiteral value: Double) { source = .fixed(CGFloat(value)) }
  public init(integerLiteral value: Int) { source = .fixed(CGFloat(value)) }

  public var cg: CGFloat {
    switch source {
    case .fixed(let points): points
    case .token(let token): token.cg
    case .computed(let compute): compute()
    }
  }
}

/// A text style a style is made of: a plain one, or a `TextToken` read as it's drawn.
public struct Lettering: Sendable {
  private let plain: TextStyle?
  private let token: TextToken?

  public init(_ style: TextStyle) { (plain, token) = (style, nil) }
  public init(_ token: TextToken) { (plain, self.token) = (nil, token) }

  public var value: TextStyle { plain ?? token!.value }
}

/// A row of a panel: a menu's item, a select's option, a command.
public struct PanelRow: Equatable, Identifiable, Sendable {
  /// Unique in its panel.
  public var id: String
  public var title: String
  /// At its end, quieter: a count or a key.
  public var detail: String?
  /// The heading it sits under. A panel shows one wherever it changes.
  public var section: String?
  public var isEnabled: Bool
  public var isDestructive: Bool
  /// A thin line, and no row at all.
  public var isSeparator: Bool
  /// An icon before its title: that it's ticked, or chosen.
  public var mark: Symbol?
  /// It leaves room for a mark, though it has none now.
  public var canBeMarked: Bool
  /// An icon at its end: that it opens another menu.
  public var end: Symbol?

  public init(_ id: String, _ title: String = "", detail: String? = nil, section: String? = nil, isEnabled: Bool = true,
              isDestructive: Bool = false, isSeparator: Bool = false, mark: Symbol? = nil, canBeMarked: Bool = false, end: Symbol? = nil) {
    self.id = id
    self.title = title
    self.detail = detail
    self.section = section
    self.isEnabled = isEnabled
    self.isDestructive = isDestructive
    self.isSeparator = isSeparator
    self.mark = mark
    self.canBeMarked = canBeMarked
    self.end = end
  }
}

/// A panel's sizes, text and motion. What it's drawn with is its `PanelLook`.
public struct PanelStyle: Sendable {
  /// The space round its rows.
  public var inset: Size = 3
  /// The narrowest it opens. It widens to fit its longest row.
  public var minWidth: Size = 140
  public var radius: Size = 16
  public var rowHeight: Size = 26
  public var rowGap: Size = 2
  /// Between a row's ends and its text.
  public var rowPadding: Size = 10
  /// The least space between a row's title and what's at its end.
  public var detailGap: Size = 16
  /// Room for a mark before the titles, in a panel that has any.
  public var markRoom: Size = 18
  public var separatorHeight: Size = 7
  public var headingHeight: Size = 24
  /// How far rows travel as they fade in and out.
  public var drift: Size = 4
  /// How long after one row the next starts to show, in milliseconds.
  public var stagger: Size = 25

  /// A header that is the button it opened from: its height, where its text starts, and how much lower than the open
  /// panel's inset the button's own pill sits.
  public var triggerHeight: Size = 26
  public var triggerTextX: Size = 36
  public var triggerLead: Size = 0

  /// A header that is a text field, and how wide and long such a panel is.
  public var fieldHeight: Size = 38
  public var fieldWidth: Size = 360
  public var rowsShown: Size = 9

  public var text = Lettering(TextStyle(.medium, 13))
  public var detail = Lettering(TextStyle(.medium, 11))
  public var heading = Lettering(TextStyle(.medium, 11))
  public var motions = PanelMotions()

  public init(_ change: (inout PanelStyle) -> Void = { _ in }) { change(&self) }
}

/// The transitions a panel moves on.
public struct PanelMotions: Sendable {
  /// Growing out of what opened it, and changing height.
  public var morph = MotionPreset("panel.morph", group: "Panels", label: "Morph", .spring(visualDuration: 0.32))
  /// The pill going from row to row.
  public var follow = MotionPreset("panel.follow", group: "Panels", label: "Follow", .spring(visualDuration: 0.2))
  public var pillFade = MotionPreset("panel.pillFade", group: "Panels", label: "Pill fade", .tween(150, .easeOut))
  public var rowIn = MotionPreset("panel.rowIn", group: "Panels", label: "Rows in", .tween(200, .easeOut))
  /// Rows going, and the whole panel under reduced motion.
  public var fade = MotionPreset("panel.fade", group: "Panels", label: "Fade", .tween(120, .easeOut))
  /// A row's ink as the pill reaches it.
  public var ink = MotionPreset("panel.ink", group: "Panels", label: "Ink", .tween(150, .easeOut))

  public init() {}

  public var all: [MotionPreset] { [morph, follow, pillFade, rowIn, fade, ink] }
}

/// What a panel is drawn with, in an app's own shapes and colours.
@MainActor public struct PanelLook {
  /// A shape to draw. Glass goes on `glass` and what lies on it on `content`; they may be the same layer.
  public struct Shape {
    public let ctx: RenderContext
    public let frame: CGRect
    public let radius: CGFloat
    /// 0 to 1 as the panel opens.
    public let open: Float
    public let opacity: Float
    public let glass: RenderLayer
    public let content: RenderLayer

    public init(ctx: RenderContext, frame: CGRect, radius: CGFloat, open: Float = 1, opacity: Float = 1, glass: RenderLayer,
                content: RenderLayer) {
      self.ctx = ctx
      self.frame = frame
      self.radius = radius
      self.open = open
      self.opacity = opacity
      self.glass = glass
      self.content = content
    }
  }

  public struct Inks {
    /// At full strength: each row's look says how strongly it shows.
    public var row: SIMD4<Float>
    public var destructive: SIMD4<Float>
    public var detail: SIMD4<Float>
    public var heading: SIMD4<Float>
    /// The line that says there's nothing to list.
    public var empty: SIMD4<Float>
    public var line: SIMD4<Float>

    public init(row: SIMD4<Float>, destructive: SIMD4<Float>, detail: SIMD4<Float>, heading: SIMD4<Float>, empty: SIMD4<Float>,
                line: SIMD4<Float>) {
      self.row = row
      self.destructive = destructive
      self.detail = detail
      self.heading = heading
      self.empty = empty
      self.line = line
    }
  }

  public var house: (Shape) -> Void
  /// The pill on the highlighted row.
  public var pill: (Shape) -> Void
  /// How a row looks in each state. Its hover is the highlight, however that got there.
  public var row: StateStyle
  public var wash: (RenderContext) -> Surface.WashColors
  public var inks: (RenderContext) -> Inks
  public var lineWidth: CGFloat
  /// What it says with nothing to list.
  public var empty: String
  public var glass: RenderLayer
  public var content: RenderLayer

  public init(row: StateStyle, glass: RenderLayer, content: RenderLayer, empty: String = "No results", lineWidth: CGFloat = 1,
              wash: @escaping (RenderContext) -> Surface.WashColors, inks: @escaping (RenderContext) -> Inks,
              house: @escaping (Shape) -> Void, pill: @escaping (Shape) -> Void) {
    self.row = row
    self.glass = glass
    self.content = content
    self.empty = empty
    self.lineWidth = lineWidth
    self.wash = wash
    self.inks = inks
    self.house = house
    self.pill = pill
  }
}

/// The parts of whatever a panel shows, and what they're doing. A panel drawn without them is only a picture.
@MainActor public protocol PanelParts {
  /// Rows scrolled out of sight have their parts too, for a list whose own scrolling brings them back.
  var includesHidden: Bool { get }
  /// The button a panel opened from, now its first row.
  func trigger(frame: CGRect, label: String, z: Int)
  /// Runs `draw` inside the list's own part, if it has one.
  func list(frame: CGRect, _ draw: () -> Void)
  func row(_ row: PanelRow, frame: CGRect, clip: CGRect, z: Int)
  /// `hover` is how far the highlight has come to the row.
  func state(_ row: PanelRow, hover: Float) -> PartState
}

extension PanelParts {
  public var includesHidden: Bool { false }
  public func trigger(frame: CGRect, label: String, z: Int) {}
  public func list(frame: CGRect, _ draw: () -> Void) { draw() }
}
