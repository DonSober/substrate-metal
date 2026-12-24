import CoreGraphics

/// Measures text the way the scene draws it. `GlyphAtlas` is the real one; tests supply their own.
public protocol TextMeasuring: AnyObject {
  func width(of text: String, role: FontRole, sizePt: CGFloat, features: TextFeatures) -> CGFloat
}

extension GlyphAtlas: TextMeasuring {
  public func width(of text: String, role: FontRole, sizePt: CGFloat, features: TextFeatures) -> CGFloat {
    measureWidth(text: text, role: role, sizePt: sizePt, features: features)
  }
}

/// A run of text as the web sets it: weight, size and letter spacing.
public struct TextStyle: Sendable {
  public let role: FontRole
  public let size: CGFloat
  public let features: TextFeatures

  public init(_ role: FontRole = .medium, _ size: CGFloat, tracking: CGFloat = 0, tabular: Bool = false) {
    self.role = role
    self.size = size
    features = TextFeatures(trackingPt: tracking, tabularFigures: tabular)
  }

  public func width(_ text: String, _ measurer: TextMeasuring) -> CGFloat {
    measurer.width(of: text, role: role, sizePt: size, features: features)
  }

  /// Geist's ascent and cap height, in ems.
  public static let ascent: CGFloat = 1.005
  public static let capHeight: CGFloat = 0.71
  public static let descent: CGFloat = 0.295

  /// The `drawText` top for text in a line box `lineHeight` tall starting at `lineTop`, with no
  /// cap trim (`--cap-trim: normal`): Chrome rounds the font's ascent and descent to whole CSS
  /// pixels, splits the leading evenly, and puts the baseline on the nearest device pixel.
  public func top(lineTop: CGFloat, lineHeight: CGFloat, scale: CGFloat) -> CGFloat {
    let ascent = (size * Self.ascent).rounded(), descent = (size * Self.descent).rounded()
    let baseline = lineTop + (lineHeight - ascent - descent) / 2 + ascent
    return (baseline * scale).rounded() / scale - size * Self.ascent
  }

  /// The `drawText` top that centres the capitals on `y`, as the web's `text-box: trim-both cap
  /// alphabetic` does inside a line box. The browser puts the baseline on the device pixel at or
  /// below its exact place (measured against the reference: 13, 12 and 11 pt lines all agree),
  /// where `drawText` rounds to the nearest, so the top is chosen to land there exactly.
  public func top(centringCapsOn y: CGFloat, scale: CGFloat) -> CGFloat {
    let baseline = y + size * Self.capHeight / 2
    let snapped = (baseline * scale - 0.001).rounded(.up) / scale
    return snapped - size * Self.ascent
  }

  /// `top(centringCapsOn:scale:)` for whichever face this style is really drawn in: Geist once it's
  /// registered, else the system's, whose letters stand a little higher in their line.
  public func drawnTop(centringCapsOn y: CGFloat, scale: CGFloat) -> CGFloat {
    if GeistFonts.isRegistered, !role.isSystemFace { return top(centringCapsOn: y, scale: scale) }
    // SF Pro: cap height 0.705 em, ascender 0.952 em.
    return ((y + size * 0.705 / 2) * scale).rounded() / scale - size * 0.952
  }
}
