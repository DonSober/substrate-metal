/// The parts of the inspector, each an icon on its bar and a panel of its own, so none has a long list. The bar has those there
/// is something in.
enum InspectorSection: String, CaseIterable {
  case content, layout, shape, color, text, states, motion, changes
  /// A glass preset's, beside its color.
  case lens, frost, edge, shadow, behind, used

  var title: String {
    switch self {
    case .content: "Content"
    case .lens: "Lens"
    case .frost: "Frost"
    case .edge: "Edge"
    case .shadow: "Shadow"
    case .behind: "Behind"
    case .used: "Used on"
    case .layout: "Layout"
    case .shape: "Shape"
    case .color: "Color"
    case .text: "Text"
    case .states: "States"
    case .motion: "Motion"
    case .changes: "Changes"
    }
  }

  var symbol: String {
    switch self {
    case .content: "switch.2"
    case .lens: "magnifyingglass"
    case .frost: "snowflake"
    case .edge: "circle.circle"
    case .shadow: "shadow"
    case .behind: "photo"
    case .used: "square.grid.2x2"
    case .layout: "rectangle.split.3x1"
    case .shape: "square.on.circle"
    case .color: "paintpalette"
    case .text: "textformat"
    case .states: "square.stack.3d.up"
    case .motion: "point.topleft.down.to.point.bottomright.curvepath"
    case .changes: "clock.arrow.circlepath"
    }
  }

  var help: String {
    switch self {
    case .content: "What's shown here, and in what state. None of it is saved."
    case .lens: "How the glass bends and enlarges what's behind it."
    case .frost: "How blurred things look through the glass."
    case .edge: "The light, the lines and the bleed along its edge."
    case .shadow: "The shadows it casts, and how near pieces run together."
    case .behind: "What lies behind the glass here. None of it is saved."
    case .used: "What's drawn in this glass, and the preset's name."
    case .layout: "How big it is, the space inside it and between what it holds."
    case .shape: "Its corners, border, shadows and how solid it is."
    case .color: "Its fill, its border and its ink."
    case .text: "The weight, size and spacing of its letters."
    case .states: "How it looks hovered, pressed, focused and so on."
    case .motion: "The transitions it plays, and the eight all others follow."
    case .changes: "Everything you've changed, to save, copy or put back."
    }
  }
}
