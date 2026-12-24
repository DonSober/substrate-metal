import CoreGraphics
import ZeroKitCore
import ZeroKitStyle

/// An open set of button variants: the built-in ones, and any an app adds.
public struct ButtonVariant: Hashable, Sendable {
  public let name: String
  public init(_ name: String) { self.name = name }
  public static let standard = ButtonVariant("standard")
  public static let primary = ButtonVariant("primary")
  public static let danger = ButtonVariant("danger")
  public static let quiet = ButtonVariant("quiet")
  public static let icon = ButtonVariant("icon")
}

/// Which palette colour a component draws its text in.
public enum Ink: Sendable {
  case primary, secondary, muted, accent, danger, white
}

/// How a control's face is drawn.
public enum Face: Sendable {
  /// A raised pill with a hairline.
  case raised
  /// A solid fill in the control's ink colour.
  case solid
  /// No face; only its contents.
  case none
}

/// A button's look: sizes, face and ink, and how much hover and press move it.
public struct ButtonStyle: Equatable, Sendable {
  public var height: CGFloat = 26
  public var padding: CGFloat = 12
  public var radius: CGFloat? = nil
  public var face: Face = .raised
  public var ink: Ink = .primary
  public var hoverWash: Float = 0.06
  public var pressWash: Float = 0.12
  public var pressScale: Float = 0.97

  public init(height: CGFloat = 26, padding: CGFloat = 12, radius: CGFloat? = nil, face: Face = .raised,
              ink: Ink = .primary, hoverWash: Float = 0.06, pressWash: Float = 0.12, pressScale: Float = 0.97) {
    self.height = height
    self.padding = padding
    self.radius = radius
    self.face = face
    self.ink = ink
    self.hoverWash = hoverWash
    self.pressWash = pressWash
    self.pressScale = pressScale
  }
}

/// A field's look.
public struct FieldStyle: Sendable {
  public var height: CGFloat = 32
  public var padding: CGFloat = 10
  public var radius: CGFloat = 10
  public var isCapsule = false
  public var fontSize: CGFloat = 13

  public init(height: CGFloat = 32, padding: CGFloat = 10, radius: CGFloat = 10, isCapsule: Bool = false,
              fontSize: CGFloat = 13) {
    self.height = height
    self.padding = padding
    self.radius = radius
    self.isCapsule = isCapsule
    self.fontSize = fontSize
  }
}

/// A panel's look: menus, popovers, dialogs and toasts.
public struct PanelStyle: Sendable {
  public var radius: CGFloat = 16
  public var padding: CGFloat = 6
  public var rowHeight: CGFloat = 28
  public var minWidth: CGFloat = 140

  public init(radius: CGFloat = 16, padding: CGFloat = 6, rowHeight: CGFloat = 28, minWidth: CGFloat = 140) {
    self.radius = radius
    self.padding = padding
    self.rowHeight = rowHeight
    self.minWidth = minWidth
  }
}

/// A row's look in a menu, select or popover.
public struct RowStyle: Sendable {
  public var height: CGFloat = 28
  public var radius: CGFloat = 6
  public var padding: CGFloat = 8

  public init(height: CGFloat = 28, radius: CGFloat = 6, padding: CGFloat = 8) {
    self.height = height
    self.radius = radius
    self.padding = padding
  }
}

/// An app's component looks. Change a value here, or a variant, and everything drawn after follows.
public struct Theme: Sendable {
  public var buttons: [ButtonVariant: ButtonStyle] = [
    .standard: ButtonStyle(),
    .primary: ButtonStyle(height: 26, padding: 12, face: .solid, ink: .white, hoverWash: 0.08, pressWash: 0.14, pressScale: 0.94),
    .danger: ButtonStyle(ink: .danger),
    .quiet: ButtonStyle(face: .none, ink: .primary, hoverWash: 0, pressWash: 0, pressScale: 0.94),
    .icon: ButtonStyle(height: 26, padding: 6, face: .none, ink: .primary, hoverWash: 0.06, pressWash: 0, pressScale: 0.94),
  ]
  public var field = FieldStyle()
  public var panel = PanelStyle()
  public var row = RowStyle()
  public var checkboxSize: CGFloat = 16
  public var checkboxRadius: CGFloat = 5
  public var switchSize = CGSize(width: 36, height: 20)
  public var sliderThumb = CGSize(width: 16, height: 16)
  public var text = TextStyle(.medium, 13)
  public var smallText = TextStyle(.medium, 11)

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
}
