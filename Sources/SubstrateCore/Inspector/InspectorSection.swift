/// The parts of the inspector, each an icon on its bar and a panel of its own, so none has a long list.
enum InspectorSection: String, CaseIterable {
  case layout, shape, color, text, states, motion, changes

  var title: String {
    switch self {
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
