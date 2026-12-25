import CoreGraphics
import ZeroKitCore
import ZeroKitStyle

/// The kit's own styles, which a `Theme` starts with.
extension Style {
  public static let kitChoice = Style("kitChoice") {
    $0.gap = Size(KitTokens.labelGap)
    $0.minHeight = 22
    $0.hasRing = false
    $0.tune(KitTokens.States.box, only: [.opacity])
  }

  public static let kitOption = kitChoice.with("kitOption") { $0.height = Size(KitTokens.optionHeight); $0.fills = true }

  public static let kitCheckbox = Style("kitCheckbox") {
    $0.width = Size(KitTokens.checkbox)
    $0.height = Size(KitTokens.checkbox)
    $0.radius = Size(KitTokens.checkboxRadius)
    $0.fill = .surface
    $0.border = .borderStrong
    $0.on { $0.fill = .accent; $0.border = .clear }
    $0.hasRing = true
    $0.tune(KitTokens.States.box, except: [.opacity])
  }

  public static let kitRadio = kitCheckbox.with("kitRadio") { $0.radius = .round }

  /// What only lays out.
  static let kitOptions = Style("kitOptions") { $0.align = .start; $0.hasRing = false }
  static let kitTabs = Style("kitTabs") { $0.gap = Size(KitTokens.labelGap); $0.align = .start; $0.hasRing = false }
  static let kitWords = Style("kitWords") { $0.gap = 6; $0.align = .start }
  static let kitActions = Style("kitActions") { $0.gap = 8; $0.fills = true }

  /// The mark in either, there once it's on.
  static let kitTick = Style("kitTick") {
    $0.ink = .white
    $0.opacity = 0
    $0.scale = 0.7
    $0.on { $0.opacity = 1; $0.scale = 1 }
  }
  static let kitDot = kitTick.with("kitDot") { $0.fill = .white; $0.radius = .round; $0.width = 6; $0.height = 6 }

  public static let kitSwitch = Style("kitSwitch") {
    $0.width = Size(KitTokens.switchWidth)
    $0.height = Size(KitTokens.switchHeight)
    $0.padding(2)
    $0.radius = .round
    $0.fill = .subtle
    $0.border = .border
    $0.on { $0.fill = .accent; $0.border = .clear }
    $0.tune(KitTokens.States.box, except: [.size])
  }

  static let kitBadges: [BadgeTone: Style] = [
    .neutral: badge("Neutral", .secondary), .accent: badge("Accent", .accent), .success: badge("Success", .good),
    .warning: badge("Warning", .warn), .danger: badge("Danger", .danger),
  ]
  private static func badge(_ tone: String, _ color: Paint) -> Style {
    Style("kitBadge\(tone)") {
      $0.padding(x: 7, y: 0)
      $0.height = 18
      $0.radius = .round
      $0.ink = color
      $0.fill = color.opacity(0.14)
      $0.border = color.opacity(0.3)
      $0.borderWidth = 0.6
      $0.text = Lettering(KitTokens.small)
    }
  }

  public static let kitField = Style("kitField") {
    $0.padding(x: Size(KitTokens.fieldPadding), y: 0)
    $0.gap = 6
    $0.height = Size(KitTokens.fieldHeight)
    $0.radius = Size(KitTokens.fieldRadius)
    $0.fill = .surface
    $0.border = .border
    $0.invalid { $0.border = .danger }
    $0.tune(KitTokens.States.field)
  }

  public static let kitCodeSlot = kitField.with("kitCodeSlot") { $0.padding(0); $0.gap = 8; $0.width = 36; $0.height = 42; $0.text = Lettering(KitTokens.title) }

  public static let kitTag = Style("kitTag") {
    $0.padding(x: 8, y: 0)
    $0.gap = 4
    $0.height = 20
    $0.radius = 6
    $0.fill = .subtle
    $0.border = .border
    $0.text = Lettering(KitTokens.small)
    $0.on { $0.fill = .accent.opacity(0.2); $0.border = .accent }
  }

  public static let kitTooltip = Style("kitTooltip") {
    $0.padding(x: 10, y: 6)
    $0.maxWidth = Size(KitTokens.tooltipWidth)
    $0.radius = 10
    $0.isHouse = true
    $0.text = Lettering(KitTokens.small)
    $0.away { $0.opacity = 0 }
  }

  public static let kitDialog = Style("kitDialog") {
    $0.padding(Size(KitTokens.dialogPadding))
    $0.gap = 20
    $0.align = .start
    $0.width = Size(KitTokens.dialogWidth)
    $0.radius = Size(KitTokens.dialogRadius)
    $0.isHouse = true
    $0.hasRing = false
    $0.away { $0.opacity = 0; $0.scale = 0.96 }
  }

  public static let kitToast = Style("kitToast") {
    $0.padding(x: 16, y: 0)
    $0.gap = 12
    $0.height = 36
    $0.minWidth = 140
    $0.radius = .round
    $0.isHouse = true
    $0.hasRing = false
    $0.away { $0.opacity = 0; $0.scale = 0.92 }
  }
}
