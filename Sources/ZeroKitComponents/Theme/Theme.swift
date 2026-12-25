import CoreGraphics
import ZeroKitMotion
import ZeroKitCore
import ZeroKitStyle

/// An open set of button variants: the built-in ones, and any an app adds.
public struct ButtonVariant: Hashable, Sendable {
  public let name: String
  public init(_ name: String) { self.name = name }
  /// A raised pill.
  public static let standard = ButtonVariant("standard")
  /// The one thing a page most wants done.
  public static let primary = ButtonVariant("primary")
  /// A raised pill that says what it does is hard to undo.
  public static let danger = ButtonVariant("danger")
  /// Only its words, until it's pointed at.
  public static let quiet = ButtonVariant("quiet")
  /// Only its icon, with less space beside it.
  public static let icon = ButtonVariant("icon")
}

/// Which palette colour a component draws its text in.
public enum Ink: Sendable {
  case primary, secondary, muted, accent, danger, white
}

/// A button's look. Its shapes, sizes, ink and text are its kind of tray's; a button that has to differ gets a kind
/// of its own, not numbers.
public struct ButtonStyle: Sendable {
  public var kind: Tray.Kind
  /// It lies in a tray of its own.
  public var hasHouse: Bool
  public var isRaised: Bool
  /// How it looks in each state. Nil: as its kind's pills do.
  public var states: StateStyle?
  /// Nil: its kind's ink.
  public var ink: Ink?
  /// The space on each side of what's on it. Nil: its kind's.
  public var padding: Size?

  public init(_ kind: Tray.Kind = .kit, hasHouse: Bool = false, isRaised: Bool = true, states: StateStyle? = nil, ink: Ink? = nil,
              padding: Size? = nil) {
    self.kind = kind
    self.hasHouse = hasHouse
    self.isRaised = isRaised
    self.states = states
    self.ink = ink
    self.padding = padding
  }

  public var height: CGFloat { hasHouse ? kind.height : kind.pillHeight }
}

/// The transitions controls move on. Menus and lists have theirs in `Theme.panel`.
public struct KitMotions: Sendable {
  /// A switch going over, and a box being ticked.
  public var toggle = MotionPreset("kit.toggle", group: "Kit", label: "Switch and tick", .spring(visualDuration: 0.18))
  /// The pill under the chosen segment or tab, going to the next.
  public var slide = MotionPreset("kit.slide", group: "Kit", label: "Segment", .spring(visualDuration: 0.22))

  public init() {}

  public var all: [MotionPreset] { [toggle, slide] }
}

/// An app's component looks. Change a value here and everything drawn after follows. Its sizes and text are read as
/// they're drawn, so one that's a `Token` can be tuned live.
public struct Theme: Sendable {
  public var buttons: [ButtonVariant: ButtonStyle] = [
    .standard: ButtonStyle(),
    .primary: ButtonStyle(.kitPrimary, hasHouse: true),
    .danger: ButtonStyle(ink: .danger),
    .quiet: ButtonStyle(isRaised: false, states: KitTokens.States.quiet),
    .icon: ButtonStyle(isRaised: false, states: KitTokens.States.quiet, padding: 5),
  ]
  /// Whether trays, pills and what floats are flat or glass.
  public var finish: Finish = .flat
  /// The dialog's button that does what can't be undone.
  public var confirmDanger = ButtonStyle(.kitDanger, hasHouse: true)
  /// Segments and tabs lie in one of these.
  public var segments = Tray.Kind.kit
  public var segment = KitTokens.States.segment
  public var box = KitTokens.States.box
  public var fieldStates = KitTokens.States.field

  public var checkboxSize = Size(KitTokens.checkbox)
  public var checkboxRadius = Size(KitTokens.checkboxRadius)
  public var labelGap = Size(KitTokens.labelGap)
  public var optionHeight = Size(KitTokens.optionHeight)
  public var switchHeight = Size(KitTokens.switchHeight)
  public var switchWidth = Size(KitTokens.switchWidth)
  public var sliderHandle = Size(KitTokens.sliderHandle)
  public var sliderTrack = Size(KitTokens.sliderTrack)
  public var fieldHeight = Size(KitTokens.fieldHeight)
  public var fieldPadding = Size(KitTokens.fieldPadding)
  public var fieldRadius = Size(KitTokens.fieldRadius)
  public var popoverPadding = Size(KitTokens.popoverPadding)
  public var popupOffset = Size(KitTokens.popupOffset)
  public var dialogWidth = Size(KitTokens.dialogWidth)
  public var dialogPadding = Size(KitTokens.dialogPadding)
  public var dialogRadius = Size(KitTokens.dialogRadius)
  public var tooltipWidth = Size(KitTokens.tooltipWidth)

  public var textLettering = Lettering(KitTokens.text)
  public var smallLettering = Lettering(KitTokens.small)
  public var titleLettering = Lettering(KitTokens.title)
  public var text: TextStyle { textLettering.value }
  public var smallText: TextStyle { smallLettering.value }
  public var titleText: TextStyle { titleLettering.value }

  /// Menus and lists: their sizes and how they move. A popover grows and shrinks on its `motions.morph` too.
  public var panel = PanelStyle {
    $0.radius = Size(KitTokens.panelRadius)
    $0.rowHeight = Size(KitTokens.panelRow)
    $0.text = Lettering(KitTokens.text)
    $0.detail = Lettering(KitTokens.small)
    $0.heading = Lettering(KitTokens.small)
  }
  public var row = KitTokens.States.row
  public var motions = KitMotions()
  /// What everything that floats over the page is drawn on, in either finish. Its rows' pills are the `segments` kind's.
  public var house: @MainActor @Sendable (PanelLook.Shape, Finish) -> Void = { Theme.plainHouse($0, $1) }

  public var icons = Icons()

  public struct Icons: Sendable {
    public var check = Symbol("checkmark", size: 9)
    public var mixed = Symbol("minus", size: 9)
    public var chosen = Symbol("checkmark", size: 10)
    public var opens = Symbol("chevron.down", size: 9)
    public var submenu = Symbol("chevron.right", size: 8)
    public var clear = Symbol("xmark", size: 8)
    public var search = Symbol("magnifyingglass", size: 12)
  }

  public init() {}

  public subscript(button variant: ButtonVariant) -> ButtonStyle {
    get { buttons[variant] ?? ButtonStyle() }
    set { buttons[variant] = newValue }
  }

  /// A control's ink in the palette.
  public func color(_ ink: Ink, _ palette: ZeroKitPalette) -> SIMD4<Float> {
    switch ink {
    case .primary: palette.textPrimary
    case .secondary: palette.textSecondary
    case .muted: palette.textMuted
    case .accent: palette.accent
    case .danger: palette.danger
    case .white: SIMD4(1, 1, 1, 1)
    }
  }

  @MainActor private static func plainHouse(_ shape: PanelLook.Shape, _ finish: Finish) {
    let ctx = shape.ctx, colors = ctx.palette, radius = Float(shape.radius)
    let shadow = shape.opacity * (0.4 + 0.6 * shape.open)
    switch finish {
    case .flat:
      ctx.addSoftShadow(shape.frame, radiusPt: radius, sigmaPt: 12, offsetYPt: 8, color: SIMD4(0, 0, 0, 0.14), opacity: shadow, layer: shape.glass)
      ctx.addSoftShadow(shape.frame, radiusPt: radius, sigmaPt: 1.5, offsetYPt: 1, color: SIMD4(0, 0, 0, 0.08), opacity: shadow, layer: shape.glass)
      ctx.addRect(shape.frame, radiusPt: radius, fill: colors.canvasBg, border: colors.border, borderWidthPt: 1, opacity: shape.opacity,
                  layer: shape.glass)
    case .glass:
      Surface.glass(ctx, shape.frame, radius: shape.radius, style: GlassStyle(material: .liquidField(frost: 1, tint: colors.glassTint)),
                    opacity: shape.opacity, layer: shape.glass)
      // So that what's behind doesn't get in the way of the words.
      var veil = colors.canvasBg
      veil.w = 0.6 * shape.open
      ctx.addRect(shape.frame, radiusPt: radius, fill: veil, opacity: shape.opacity, layer: shape.glass)
    }
  }
}
