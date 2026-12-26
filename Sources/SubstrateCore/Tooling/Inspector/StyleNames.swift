import CoreGraphics
import Foundation
import simd
import ZeroKitCore

// What a panel and the list of changes call a style's properties, states and values.

extension StyleProperty {
  var label: String {
    switch self {
    case .fill: "Fill"
    case .border: "Border"
    case .borderWidth: "Border width"
    case .radius: "Corners"
    case .ink: "Text and icons"
    case .opacity: "Opacity"
    case .scale: "Size"
    case .gap: "Gap"
    case .align: "Align"
    case .leading: "Left"
    case .trailing: "Right"
    case .top: "Top"
    case .bottom: "Bottom"
    case .width: "Width"
    case .height: "Height"
    case .minWidth: "Least width"
    case .maxWidth: "Most width"
    case .minHeight: "Least height"
    case .maxHeight: "Most height"
    case .fills: "Fill the space"
    case .text: "Text"
    case .shadows: "Shadows"
    case .clips: "Cut off at the edges"
    case .hasRing: "Focus ring"
    case .ringIsInside: "Focus ring inside"
    case .isHouse: "Floating panel"
    }
  }

  var help: String {
    switch self {
    case .fill: "What it's filled with."
    case .border: "The line round its edge."
    case .borderWidth: "How thick the line round it is. It's drawn inside the edge, so the element keeps its size."
    case .radius: "How round its corners are. All the way right is as round as they go."
    case .ink: "The colour of the text and icons in it. What has a colour of its own keeps that."
    case .opacity: "How solid it is, with everything in it."
    case .scale: "How big it's drawn, about its middle. Its place in the layout stays the same."
    case .gap: "The space between the things in it."
    case .align: "Where things sit across its direction: up and down in a row, left and right in a column."
    case .leading: "The space inside its left edge."
    case .trailing: "The space inside its right edge."
    case .top: "The space inside its top edge."
    case .bottom: "The space inside its bottom edge."
    case .width: "Hug is as wide as what's in it. Fixed is a width you set. Fill takes the room that's left."
    case .height: "Hug is as tall as what's in it. Fixed is a height you set."
    case .minWidth: "It's never narrower than this."
    case .maxWidth: "It's never wider than this."
    case .minHeight: "It's never shorter than this."
    case .maxHeight: "It's never taller than this."
    case .fills: "Takes the room that's left in its row, or its column's whole width."
    case .text: "The text in it, unless something inside says otherwise."
    case .shadows: "Shadows under it, drawn in order."
    case .clips: "What's in it stops at its edges."
    case .hasRing: "Whether it shows the keyboard's focus ring."
    case .ringIsInside: "Draws the focus ring inside its edge."
    case .isHouse: "Drawn on the panel the app floats things on."
    }
  }
}

extension Style.States {
  /// "Hover", or "On and hover".
  var title: String {
    let words = Self.named.filter { contains($0.state) }.map { $0.name == "away" ? "coming and going" : $0.name }.joined(separator: " and ")
    return words.prefix(1).uppercased() + words.dropFirst()
  }
}

extension StyleValue {
  /// As the list of changes writes it: "12 pt", "#19191B 40%".
  var summary: String {
    func number(_ v: Float) -> String { String(format: "%g", (Double(v) * 1000).rounded() / 1000) }
    switch self {
    case .unset: return "None"
    case .number(let v): return number(v)
    case .flag(let flag): return flag ? "On" : "Off"
    case .align(let align): return "\(align)".capitalized
    case .size(let size):
      if case .token(let token) = size.source { return token.label }
      return size.cg == .infinity ? "Round" : "\(number(Float(size.cg))) pt"
    case .paint(let paint): return paint.summary
    case .text(let text):
      if let token = text.token { return token.label }
      return text.value.summary
    case .shadows(let shadows):
      return shadows.isEmpty ? "None" : shadows.map { "\(number($0.y)) / \(number($0.sigma)) at \(Int(($0.color.w * 100).rounded()))%" }.joined(separator: ", ")
    }
  }
}

extension TextStyle {
  /// "500  13 pt".
  var summary: String { String(format: "%.0f  %g pt", weightNumber, Double(size)) }

  /// As CSS counts weights.
  var weightNumber: Double { TextToken.weights.first { $0.role == role }?.number ?? 500 }
}

extension Paint {
  /// The palette's or the token's name, or its hex. How strong it is comes after, unless that's all of it.
  var summary: String {
    var name: String, solid = strength
    switch source {
    case .palette(let palette): name = palette.label
    case .token(let token): name = token.label
    case .computed: name = "Worked out in code"
    case .fixed(let color):
      if color.w == 0 { return "Clear" }
      let bytes = (0..<3).map { Int((max(0, min(1, color[$0])) * 255).rounded()) }
      name = String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2])
      solid *= color.w
    }
    if solid < 0.995 { name += " \(Int((solid * 100).rounded()))%" }
    return name
  }
}

extension Paint.Name {
  /// "Border strong".
  var label: String {
    let words = rawValue.reduce(into: "") { $0 += $1.isUppercase ? " \($1.lowercased())" : String($1) }
    return words.prefix(1).uppercased() + words.dropFirst()
  }
}
