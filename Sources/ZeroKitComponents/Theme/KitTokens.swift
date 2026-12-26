import ZeroKitCore
import ZeroKitStyle
import ZeroKitUIAdapter

/// The kit's own values, for an app that tunes and saves them with its own: add `KitTokens.all` to what it saves, or
/// give a `Theme` other ones. One the default look has too falls back to that one (`LookTokens.standard`).
public enum KitTokens {
  private static let look = LookTokens.standard

  public static let checkbox = Token("kit.checkbox.size", "Checkbox", 16, 12...28, help: "A checkbox's side, and a radio button's.")
  public static let checkboxRadius = Token("kit.checkbox.radius", "Checkbox radius", 5, 0...14, step: 0.5, help: "A checkbox's corner radius.")
  public static let labelGap = Token("kit.label.gap", "Label gap", 8, 2...20, help: "Between a control and the words beside it.")
  public static let optionHeight = Token("kit.option.height", "Option height", 24, 18...44, help: "One option of a radio group.")
  public static let switchHeight = Token("kit.switch.height", "Switch height", 20, 14...36, help: "A switch's height. Its pill fits inside.")
  public static let switchWidth = Token("kit.switch.width", "Switch width", 34, 24...64, help: "A switch's width.")
  public static let sliderHandle = Token("kit.slider.handle", "Slider handle", 16, 10...30, help: "A slider's round handle.")
  public static let sliderTrack = Token("kit.slider.track", "Slider track", 4, 2...16, help: "How thick a slider's track is.")
  public static let fieldHeight = Token("kit.field.height", "Field height", Double(look.controlHeight), 24...52, help: "A text field's height, and a select's.")
  public static let fieldPadding = Token("kit.field.padding", "Field padding", 12, 6...24, help: "From a field's edge to its text.")
  public static let fieldRadius = Token("kit.field.radius", "Field radius", 10, 0...26, step: 0.5, help: "A text field's corner radius.")
  public static let panelRadius = Token("kit.panel.radius", "Panel radius", 16, 4...28, step: 0.5, help: "The corners of a menu, a list or a popover.")
  public static let panelRow = Token("kit.panel.row", "Panel row", Double(look.rowHeight), 20...44, help: "A row of a menu or a list, and the pill on it.")
  public static let popoverPadding = Token("kit.popover.padding", "Popover padding", 12, 4...32, help: "The space round a popover's content.")
  public static let popupOffset = Token("kit.popup.offset", "Popup offset", 6, 0...20, help: "How far a popup opens from its button.")
  public static let dialogWidth = Token("kit.dialog.width", "Dialog width", 340, 240...640, help: "A dialog's width.")
  public static let dialogPadding = Token("kit.dialog.padding", "Dialog padding", 20, 8...40, help: "The space round what's in a dialog.")
  public static let dialogRadius = Token("kit.dialog.radius", "Dialog radius", 22, 4...40, step: 0.5, help: "A dialog's corner radius.")
  public static let tooltipWidth = Token("kit.tooltip.width", "Tooltip width", 240, 120...480, help: "The widest a tip gets before its text wraps.")
  public static let sizes = [checkbox, checkboxRadius, labelGap, optionHeight, switchHeight, switchWidth, sliderHandle, sliderTrack,
                             fieldHeight, fieldPadding, fieldRadius, panelRadius, panelRow, popoverPadding, popupOffset, dialogWidth,
                             dialogPadding, dialogRadius, tooltipWidth]

  public static let text = TextToken("kit.text", "Text", TextStyle(.medium, look.textSize), help: "Labels, rows and buttons.")
  public static let small = TextToken("kit.text.small", "Small text", TextStyle(.medium, look.captionSize), help: "A field's name and help, badges and shortcuts.")
  public static let title = TextToken("kit.text.title", "Title", TextStyle(.semibold, 15), help: "A dialog's title.")
  public static let texts = [text, small, title]

  /// How each control looks as it's hovered, pressed and so on.
  public enum States {
    private static let dimmed: [StateProperty: StateValue] = [.opacity: 0.4]
    private static let phases: [PartPhase] = [.hover, .pressed, .focused, .disabled]
    private static let all4: [PartPhase] = [.on, .hover, .pressed, .focused, .disabled]

    public static let button = StateStyle(
      "kit.button", "Button", ink: .value(0.85), [.white, .shade, .edge, .ink, .size, .opacity], on: "Pressed in", phases: all4,
      [.on: [.shade: 0.1, .ink: 1], .hover: [.shade: 0.04, .ink: 1], .pressed: [.shade: 0.1, .size: 0.96], .disabled: dimmed])
    /// White on ink.
    public static let primary = StateStyle(
      "kit.primary", "Main button", ink: .value(1), [.white, .shade, .ink, .size, .opacity], phases: phases,
      [.hover: [.white: 0.1], .pressed: [.white: 0.04, .size: 0.96], .disabled: dimmed])
    /// With no pill of its own until it's pointed at.
    public static let quiet = StateStyle(
      "kit.quiet", "Quiet button", ink: .value(0.6), [.shade, .edge, .ink, .size, .opacity], phases: phases,
      [.hover: [.shade: 0.05, .ink: 1], .pressed: [.shade: 0.1, .size: 0.96], .disabled: dimmed])
    /// One of a row of which one is chosen.
    public static let segment = StateStyle(
      "kit.segment", "Segment", ink: .value(0.6), [.shade, .ink, .size, .opacity], on: "Chosen", phases: all4,
      [.on: [.ink: 1], .hover: [.ink: 1], .pressed: [.size: 0.96], .disabled: dimmed])
    /// A checkbox, a radio button, a switch and a slider's handle.
    public static let box = StateStyle(
      "kit.box", "Boxes", [.shade, .size, .opacity], phases: phases,
      [.hover: [.shade: 0.06], .pressed: [.shade: 0.12, .size: 0.94], .disabled: dimmed])
    public static let row = StateStyle(
      "kit.row", "Rows", ink: .value(0.8), [.shade, .ink, .opacity], phases: [.hover, .pressed, .disabled],
      [.hover: [.ink: 1], .pressed: [.shade: 0.06], .disabled: dimmed])
    /// Typing in it is its focus, however it got there.
    public static let field = StateStyle(
      "kit.field", "Field", [.white, .shade, .edge, .opacity], phases: phases,
      [.hover: [.edge: 0.08], .focused: [.edge: 0.3], .disabled: dimmed])

    public static let all = [button, primary, quiet, segment, box, row, field]
  }

  /// Every value, to save.
  public static let all: [Token] = sizes + texts.flatMap(\.parts) + States.all.flatMap(\.tokens)
}

extension Tray.Kind {
  /// The kit's trays: `plain`'s shapes, with the kit's look for each state.
  public static let kit = Tray.Kind(
    "kit", height: Tray.Kind.plain.height, padding: Tray.Kind.plain.padding, pillHeight: Tray.Kind.plain.pillHeight,
    pillPadding: 12, gap: Tray.Kind.plain.gap, text: KitTokens.text.value, style: KitTokens.States.button,
    ink: Tray.Kind.plain.ink, wash: Tray.Kind.plain.wash,
    tray: { Tray.Kind.plain.house($0.ctx, $1, $0.finish, opacity: $0.opacity, glass: $0.glass, layer: $0.layer) },
    pills: { Tray.Kind.plain.pills($0.ctx, $1, $0.finish, opacity: $0.opacity, glass: $0.glass, layer: $0.layer) })

  /// Ink, with the page's colour on it: the one thing a page most wants done.
  public static let kitPrimary = solid("kit.primary") { blend($0.palette.canvasBg, $0.palette.textPrimary, 0.88) }
  /// What can't be undone, once it's being asked about.
  public static let kitDanger = solid("kit.danger") { $0.palette.danger }

  /// A pill in a tray of one colour, both of them always flat.
  private static func solid(_ name: String, _ color: @escaping @Sendable (RenderContext) -> SIMD4<Float>) -> Tray.Kind {
    let onIt: @Sendable (RenderContext) -> SIMD4<Float> = { name == "kit.danger" ? SIMD4(1, 1, 1, 1) : solidInk($0) }
    return Tray.Kind(
      name, height: Tray.Kind.kit.pillHeight + 4, padding: 2, pillHeight: Tray.Kind.kit.pillHeight, pillPadding: Tray.Kind.kit.pillPadding,
      gap: Tray.Kind.kit.gap, text: KitTokens.text.value, style: KitTokens.States.primary, isAlwaysFlat: true, ink: onIt,
      wash: { .init(light: onIt($0), dark: SIMD4(0, 0, 0, 1)) },
      tray: { drawing, frame in
        drawing.ctx.addRect(frame, radiusPt: Float(frame.height / 2), fill: color(drawing.ctx), opacity: drawing.opacity, layer: drawing.layer)
      },
      pills: { drawing, pills in
        var fill = onIt(drawing.ctx)
        fill.w = 0.16
        for pill in pills {
          drawing.ctx.addRect(pill.frame, radiusPt: Float(pill.frame.height / 2), fill: fill, opacity: drawing.opacity * pill.opacity,
                              layer: drawing.layer)
        }
      })
  }

  private static func solidInk(_ ctx: RenderContext) -> SIMD4<Float> {
    let color = ctx.palette.canvasBg
    return SIMD4(color.x, color.y, color.z, 1)
  }

  /// `over` laid on `under` at a strength, as one solid colour.
  static func blend(_ under: SIMD4<Float>, _ over: SIMD4<Float>, _ strength: Float) -> SIMD4<Float> {
    var color = under + (over - under) * strength
    color.w = 1
    return color
  }
}
