import CoreGraphics
import ZeroKitCore

/// The sizes a default look is made of. Colors aren't here: they're the context's `palette`, which
/// follows light, dark and the accessibility settings. Change one on `ui.tokens` and everything drawn
/// with it follows.
///
/// Each size is written here and nowhere else. The plain tray, a panel's style and the kit's tokens
/// start from `standard`, so a size they share can't come apart.
public struct LookTokens: Hashable, Sendable {
  /// The sizes as they start. What has no renderer to ask reads these: a tray's kind, a panel's
  /// style, what a kit token falls back to.
  public static let standard = LookTokens()

  /// A control's height: a field, a select, a tray of pills.
  public var controlHeight: CGFloat = 32
  /// A row of a menu or a list, and a pill in a tray.
  public var rowHeight: CGFloat = 26
  /// The corners of a button, a field or a row.
  public var controlRadius: Float = 6
  /// The corners of what opens over the page.
  public var popupRadius: Float = 10
  public var borderWidth: Float = 1
  public var ringWidth: Float = 2
  /// How far outside a part its focus ring sits.
  public var ringOutset: CGFloat = 3
  /// From a control's edge to its text, and a row's.
  public var padding: CGFloat = 10
  public var textSize: CGFloat = 13
  public var captionSize: CGFloat = 11
  public init() {}
}

/// A plain look to start from, for drawing inside `part`. Nothing uses it unless you call it, and a
/// part can be drawn any other way.
extension ZeroKitRenderer {
  /// A button-like surface, eased through hover and press, with its focus ring.
  /// `isOn` marks one that stays chosen, like a pressed toggle or the current page.
  public func drawControl(_ look: PartVisuals, isOn: Bool = false, layer: RenderLayer = .baseChrome) {
    drawControl(look.frame, hover: look.hover, press: look.press, isOn: isOn, layer: layer)
    drawFocusRing(look.frame, amount: look.focus, layer: layer)
  }

  /// The surface alone, for what isn't a part. `hover` and `press` are 0 to 1.
  public func drawControl(_ frame: CGRect, hover: Float = 0, press: Float = 0, isOn: Bool = false,
                          layer: RenderLayer = .baseChrome) {
    guard let context else { return }
    let colors = context.palette
    let hovered = colors.surface + (colors.border - colors.surface) * hover
    context.addRect(frame, radiusPt: tokens.controlRadius,
                    fill: isOn ? colors.accentSoft : hovered + (colors.borderStrong - hovered) * press,
                    border: isOn ? colors.accent : colors.borderStrong, borderWidthPt: tokens.borderWidth, layer: layer)
  }

  /// A ring around `frame`, faded by `amount`, as `PartVisuals.focus` has it.
  /// - Parameter radius: The ring's own corners; by default those around a control.
  public func drawFocusRing(_ frame: CGRect, amount: Float, radius: Float? = nil, layer: RenderLayer = .baseChrome) {
    guard let context, amount > 0 else { return }
    var color = context.palette.accent
    color.w *= amount
    context.addRect(frame.insetBy(dx: -tokens.ringOutset, dy: -tokens.ringOutset),
                    radiusPt: radius ?? tokens.controlRadius + 2, fill: .zero, border: color,
                    borderWidthPt: tokens.ringWidth, layer: layer)
  }

  /// What a popup, menu or toast is drawn on.
  public func drawPanel(_ frame: CGRect, layer: RenderLayer = .baseChrome) {
    guard let context else { return }
    context.addRect(frame, radiusPt: tokens.popupRadius, fill: context.palette.surfaceElevated,
                    border: context.palette.borderStrong, borderWidthPt: tokens.borderWidth, layer: layer)
  }
}
