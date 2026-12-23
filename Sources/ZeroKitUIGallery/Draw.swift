import CoreGraphics
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// A few plain shapes, and one frame's context to draw them in.
@MainActor struct Draw {
  let ctx: RenderContext
  let ui: ZeroKitRenderer
  let area: Area
  var layer = RenderLayer.baseChrome
  var colors: ZeroKitPalette { ctx.palette }

  func fill(_ frame: CGRect, _ color: SIMD4<Float>, radius: Float = 0) {
    ctx.addRect(frame, radiusPt: radius, fill: color, layer: layer)
  }
  func well(_ frame: CGRect) {
    ctx.addRect(frame, radiusPt: 6, fill: colors.surfaceSubtle, border: colors.border, borderWidthPt: 1, layer: layer)
  }
  func ring(_ frame: CGRect, _ isShown: Bool, radius: Float = 8) { ring(frame, amount: isShown ? 1 : 0, radius: radius) }
  /// A ring part of the way there, as `PartVisuals.focus` has it.
  func ring(_ frame: CGRect, amount: Float, radius: Float = 8) {
    guard amount > 0 else { return }
    var color = colors.accent
    color.w *= amount
    ctx.addRect(frame.insetBy(dx: -3, dy: -3), radiusPt: radius, fill: .zero, border: color, borderWidthPt: 2, layer: layer)
  }
  /// Centered on `y`. `isTrailing` ends it at `x`.
  func string(_ string: String, x: CGFloat, y: CGFloat, muted: Bool = false, size: CGFloat = 13, width: CGFloat? = nil,
              color: SIMD4<Float>? = nil, font: FontRole = .regular, isTrailing: Bool = false) {
    let x = isTrailing ? x - self.width(string, font: font, size: size) : x
    ctx.drawText(string, xPt: Float(x), yPt: Float(y - size * 0.62), role: font, sizePt: size,
                 color: color ?? (muted ? colors.textMuted : colors.textPrimary), maxWidthPt: width, layer: layer)
  }
  func width(_ string: String, font: FontRole = .regular, size: CGFloat = 13) -> CGFloat {
    ctx.atlas.measureWidth(text: string, role: font, sizePt: size)
  }
  /// Text that VoiceOver reads, by a key of its own.
  func text(_ string: String, _ key: String, at point: CGPoint, width: CGFloat = 200, muted: Bool = false, size: CGFloat = 13) {
    ui.part(area.part(\.text, key, string), frame: CGRect(x: point.x, y: point.y - 9, width: width, height: 18)) { _ in
      self.string(string, x: point.x, y: point.y, muted: muted, size: size, width: width)
    }
  }
  /// A part of a primitive's own that shows text, which is what it's named by.
  func text(_ part: AnyPart, _ string: String, at point: CGPoint, width: CGFloat = 200, muted: Bool = false, size: CGFloat = 13) {
    ui.part(part, frame: CGRect(x: point.x, y: point.y - 9, width: width, height: 18)) { look in
      text(string, look.ref.description, at: point, width: width, muted: muted, size: size)
    }
  }
  /// A button's box. `on` fills it.
  func box(_ look: PartVisuals, _ title: String, on: Bool = false, inset: CGFloat = 10) {
    box(look.frame, title, hover: look.hover, press: look.press, on: on, muted: look.isDisabled, ring: look.focus, inset: inset)
  }
  func box(_ frame: CGRect, _ title: String, hover: Float, press: Float = 0, on: Bool = false, muted: Bool = false,
           ring: Float, inset: CGFloat = 10) {
    let hovered = colors.surface + (colors.border - colors.surface) * hover
    ctx.addRect(frame, radiusPt: 6, fill: on ? colors.accentSoft : hovered + (colors.borderStrong - hovered) * press,
                border: on ? colors.accent : colors.borderStrong, borderWidthPt: 1, layer: layer)
    string(title, x: frame.minX + inset, y: frame.midY, muted: muted, width: frame.width - inset)
    self.ring(frame, amount: ring)
  }
  /// A box named by its text.
  func button(_ look: PartVisuals, _ title: String) {
    box(look, "")
    text(title, look.ref.description, at: CGPoint(x: look.frame.minX + 10, y: look.frame.midY), width: look.frame.width - 14, muted: look.isDisabled)
  }
  /// What a popup is drawn on.
  func panel(_ frame: CGRect) {
    ctx.addRect(frame, radiusPt: 10, fill: colors.surfaceElevated, border: colors.borderStrong, borderWidthPt: 1, layer: layer)
  }
  /// A dialog in the middle of the page, over its backdrop.
  func dialog(_ instance: PrimitiveInstance<DialogOptions, DialogState, DialogApi, DialogSlots>, _ size: CGSize,
              title: String, description: String, content: (CGRect) -> Void) {
    ui.part(instance.part(\.backdrop), frame: CGRect(origin: .zero, size: size), z: 100) { fill($0.frame, SIMD4(0, 0, 0, 0.3)) }
    ui.part(instance.part(\.content), frame: CGRect((size.width - 300) / 2, 140, 300, 190), z: 101) { look in
      panel(look.frame)
      text(instance.part(\.title), title, at: CGPoint(x: look.frame.minX + 20, y: look.frame.minY + 28), width: 260)
      text(instance.part(\.description), description, at: CGPoint(x: look.frame.minX + 20, y: look.frame.minY + 50), width: 260, muted: true)
      content(look.frame)
    }
  }
  /// A checkbox's or a radio's box and mark.
  func mark(_ frame: CGRect, _ checked: CheckedState, round: Bool = false, muted: Bool = false) {
    let radius = round ? Float(frame.width / 2) : 4
    let isOn = checked != .off
    ctx.addRect(frame, radiusPt: radius, fill: isOn && !muted ? colors.accent : isOn ? colors.borderStrong : colors.surface,
                border: colors.borderStrong, borderWidthPt: isOn ? 0 : 1, layer: layer)
    switch checked {
    case .off: break
    case .mixed: fill(CGRect(x: frame.minX + 4, y: frame.midY - 1, width: frame.width - 8, height: 2), SIMD4(1, 1, 1, 1))
    case .on: fill(frame.insetBy(dx: 5, dy: 5), SIMD4(1, 1, 1, 1), radius: round ? 3 : 1)
    }
  }
}

extension CGRect {
  init(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) { self.init(x: x, y: y, width: width, height: height) }
}
