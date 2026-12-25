import CoreGraphics
import Foundation
import ZeroKitCore

// A port of DialKit's panel and controls (dialkit 3.0.1, MIT, https://github.com/joshpuckett/dialkit),
// drawn with ZeroKit. Values from its `styles.css`, measured against the SolidJS
// playground at 1440 × 900.

/// DialKit's tokens. Points.
enum DialStyle {
  static let panelWidth: CGFloat = 292
  /// `.dialkit-panel-controls`: `padding-inline: 11px`.
  static let insetX: CGFloat = 11
  static let rowHeight: CGFloat = 36
  /// `--dial-row-gap`.
  static let gap: CGFloat = 6
  static let radius: Float = 8
  static let panelRadius: Float = 14
  static let titleHeight: CGFloat = 40
  static let folderHeight: CGFloat = 36

  /// The colours a panel is drawn in now. DialKit has a light set and a dark one.
  @MainActor private(set) static var colors = Colors.light

  /// Draws `body`'s panels in another set.
  @MainActor static func wearing(_ colors: Colors, _ body: () -> Void) {
    let outer = Self.colors
    Self.colors = colors
    defer { Self.colors = outer }
    body()
  }

  struct Colors {
    var glass: SIMD4<Float>, border: SIMD4<Float>, borderHover: SIMD4<Float>
    var surface: SIMD4<Float>, surfaceHover: SIMD4<Float>, surfaceActive: SIMD4<Float>
    var textPrimary: SIMD4<Float>, textLabel: SIMD4<Float>, textSecondary: SIMD4<Float>, textTertiary: SIMD4<Float>, folderTitle: SIMD4<Float>
    /// The focused value and the path ink.
    var focus: SIMD4<Float>
    var shadow: SIMD4<Float>
    /// The pill under a chosen segment.
    var chosen: SIMD4<Float>

    static let light = Colors(
      glass: ink(1, 1), border: ink(0, 0.1), borderHover: ink(0, 0.18), surface: ink(0, 0.075), surfaceHover: ink(0, 0.1), surfaceActive: ink(0, 0.12),
      textPrimary: ink(0, 0.9), textLabel: ink(0, 0.6), textSecondary: ink(0, 0.5), textTertiary: ink(0, 0.32), folderTitle: ink(0, 0.65),
      focus: DisplayColor.srgb(0x26 / 255.0, 0x7a / 255.0, 1), shadow: ink(0, 0.08), chosen: ink(1, 1))
    static let dark = Colors(
      glass: SIMD4(0x20 / 255.0, 0x20 / 255.0, 0x21 / 255.0, 1), border: ink(1, 0.106), borderHover: ink(1, 0.2), surface: ink(1, 0.055),
      surfaceHover: ink(1, 0.1), surfaceActive: ink(1, 0.11), textPrimary: ink(0.97, 1), textLabel: ink(1, 0.7), textSecondary: ink(1, 0.55),
      textTertiary: ink(1, 0.4), folderTitle: ink(1, 0.7), focus: DisplayColor.srgb(0x7a / 255.0, 0xb0 / 255.0, 1), shadow: ink(0, 0.4), chosen: ink(1, 0.14))

    private static func ink(_ level: Float, _ alpha: Float) -> SIMD4<Float> { SIMD4(level, level, level, alpha) }
  }

  @MainActor static var glass: SIMD4<Float> { colors.glass }
  @MainActor static var border: SIMD4<Float> { colors.border }
  @MainActor static var borderHover: SIMD4<Float> { colors.borderHover }
  @MainActor static var surface: SIMD4<Float> { colors.surface }
  @MainActor static var surfaceHover: SIMD4<Float> { colors.surfaceHover }
  @MainActor static var surfaceActive: SIMD4<Float> { colors.surfaceActive }
  @MainActor static var textPrimary: SIMD4<Float> { colors.textPrimary }
  @MainActor static var textLabel: SIMD4<Float> { colors.textLabel }
  @MainActor static var textSecondary: SIMD4<Float> { colors.textSecondary }
  @MainActor static var textTertiary: SIMD4<Float> { colors.textTertiary }
  @MainActor static var folderTitle: SIMD4<Float> { colors.folderTitle }
  @MainActor static var focus: SIMD4<Float> { colors.focus }
  @MainActor static var shadow: SIMD4<Float> { colors.shadow }
  @MainActor static var chosen: SIMD4<Float> { colors.chosen }

  /// The `drawText` top that centres an SF line's capitals on `y` (SF Pro: ascender 0.952 em,
  /// cap height 0.705 em), the baseline on a device pixel.
  static func top(centringCapsOn y: CGFloat, size: CGFloat, scale: CGFloat) -> Float {
    let baseline = ((y + size * 0.705 / 2) * scale).rounded() / scale
    return Float(baseline - size * 0.952)
  }
}

/// Something in a panel the pointer can press, recorded as the panel draws.
struct DialHit {
  enum Kind {
    /// Pressed and dragged along its width; `value` maps the pointer's x into the range.
    case slider(ClosedRange<Double>, step: Double)
    case segment(Int)
    case button
    /// A bezier handle (1 or 2) in an easing curve's box; `unit` is the box's 0…1 square.
    case handle(Int, unit: CGRect)
  }

  let id: String
  /// The part of it showing: a row scrolled partly out of its panel can't be pressed out there.
  let rect: CGRect
  let kind: Kind
  /// A slider's value, as shown, and where: a click there types a new one.
  var value = 0.0
  var shown = ""
  var valueRect: CGRect?

  /// The slider's value at `x`, stepped.
  func sliderValue(at x: CGFloat) -> Double? {
    guard case .slider(let range, let step) = kind else { return nil }
    let t = Double(max(0, min(1, (x - rect.minX) / max(1, rect.width))))
    let raw = range.lowerBound + (range.upperBound - range.lowerBound) * t
    let stepped = step > 0 ? (raw / step).rounded() * step : raw
    return min(range.upperBound, max(range.lowerBound, stepped))
  }
}

/// Draws one DialKit panel top to bottom and records what it drew for the pointer. Immediate
/// mode: the scene rebuilds the panel every frame from its state, so drawing and hit testing
/// always agree.
@MainActor
final class DialBuilder {
  let ctx: RenderContext
  /// The column rows fill (the panel's inside).
  private(set) var x: CGFloat
  private(set) var width: CGFloat
  /// The next row's top.
  private(set) var y: CGFloat
  /// The visible part of the panel; rows outside it draw nothing and can't be pressed.
  let clip: CGRect
  let hovered: String?
  private let pressed: String?
  private let panel: PanelControls
  private(set) var hits: [DialHit] = []
  /// Every control drawn that has help.
  private(set) var controls: [DialControl] = []
  /// What a control does, by id.
  private let help: (String) -> String?
  /// The slider being typed into.
  private let entry: DialEntry?
  private let scale: CGFloat
  /// Off where a slider's value can't be typed into, as on such a card.
  var typesValues = true

  init(ctx: RenderContext, x: CGFloat, width: CGFloat, top: CGFloat, clip: CGRect, hovered: String?,
       panel: PanelControls, pressed: String? = nil, entry: DialEntry? = nil, help: @escaping (String) -> String? = { _ in nil }) {
    self.ctx = ctx
    self.x = x
    self.width = width
    y = top
    self.clip = clip
    self.hovered = hovered
    self.panel = panel
    self.pressed = pressed
    self.help = help
    self.entry = entry
    scale = CGFloat(ctx.scale)
  }

  // MARK: Panel

  /// The floating panel's card: white glass, a hairline and DialKit's soft shadow.
  static func card(_ ctx: RenderContext, _ rect: CGRect) {
    ctx.addSoftShadow(rect, radiusPt: DialStyle.panelRadius, sigmaPt: 10, offsetYPt: 4, color: DialStyle.shadow)
    ctx.addRect(rect, radiusPt: DialStyle.panelRadius, fill: DialStyle.glass, border: DialStyle.border,
                borderWidthPt: 1)
  }

  func space(_ h: CGFloat) { y += h }

  /// Two controls side by side, each half as wide.
  func pair(_ first: () -> Void, _ second: () -> Void) {
    let (outerX, outerWidth, top) = (x, width, y)
    width = ((outerWidth - DialStyle.gap) / 2).rounded(.down)
    first()
    let bottom = y
    y = top
    x = outerX + outerWidth - width
    second()
    (x, width, y) = (outerX, outerWidth, max(y, bottom))
  }

  /// What the pointer can find in the panel: for hover, and for what's typed into or dragged raw.
  private func register(_ id: String, _ rect: CGRect, _ kind: DialHit.Kind, shown: String = "",
                        number: (value: Double, rect: CGRect)? = nil) {
    let visible = rect.intersection(clip)
    guard !visible.isNull, visible.height > 1 else { return }
    hits.append(DialHit(id: id, rect: visible, kind: kind, value: number?.value ?? 0, shown: shown,
                        valueRect: number?.rect.intersection(clip)))
  }

  private func isActive(_ id: String) -> Bool { pressed == id || panel.isActive(id) }

  /// The control being looked for, and where its row turned out to be, even scrolled out of view.
  var sought: String?
  private(set) var foundRow: CGRect?

  /// Notes a control for the help mode.
  private func explain(_ id: String?, _ rect: CGRect) {
    if let id, id == sought { foundRow = rect }
    guard let id, isVisible(rect), let text = help(id) else { return }
    controls.append(DialControl(id: id, rect: rect, help: text))
  }

  private func text(_ s: String, x: CGFloat, midY: CGFloat, size: CGFloat = 13, role: FontRole = .systemMedium,
                    color: SIMD4<Float>, maxWidth: CGFloat? = nil) {
    _ = ctx.drawText(s, xPt: Float(x), yPt: DialStyle.top(centringCapsOn: midY, size: size, scale: scale),
                     role: role, sizePt: size, color: color, maxWidthPt: maxWidth, clipPt: clip)
  }

  private func measure(_ s: String, size: CGFloat = 13, role: FontRole = .systemMedium) -> CGFloat {
    ctx.atlas.measureWidth(text: s, role: role, sizePt: size)
  }

  private func isVisible(_ rect: CGRect) -> Bool { rect.intersects(clip) }

  // MARK: Rows

  /// The panel's title row (`.dialkit-folder-title-root`: 15px/600), with an optional note at its right.
  func title(_ s: String, note: String? = nil) {
    let row = CGRect(x: x, y: y, width: width, height: DialStyle.titleHeight)
    if isVisible(row) {
      text(s, x: x + 2, midY: row.midY, size: 15, role: .systemSemibold, color: DialStyle.textPrimary)
      if let note {
        let w = measure(note, size: 12)
        text(note, x: row.maxX - w - 2, midY: row.midY, size: 12, color: DialStyle.textSecondary)
      }
    }
    y = row.maxY
  }

  /// A folder's header (`.dialkit-folder-title`: 13px/550 at 65%), with its chevron. Returns
  /// whether it's open, so the caller draws its rows.
  @discardableResult
  func folder(_ id: String, _ title: String, open: Bool) -> Bool {
    let row = CGRect(x: x, y: y, width: width, height: DialStyle.folderHeight)
    if isVisible(row) {
      if hovered == id {
        ctx.addRect(row.insetBy(dx: -4, dy: 2), radiusPt: 5, fill: DialStyle.surface, opacity: 0.6, clipPt: clip)
      }
      text(title, x: x + 2, midY: row.midY, role: .systemSemibold, color: DialStyle.folderTitle)
      _ = ctx.drawSymbol(open ? "chevron.down" : "chevron.right", centerXPt: Float(row.maxX - 8),
                         centerYPt: Float(row.midY), pointSize: 10, role: .semibold, color: DialStyle.textTertiary,
                         clipPt: clip)
    }
    explain(id, row)
    register(id, row, .button)
    if isVisible(row) { panel.folder(ctx, id, open: open, frame: row, clip: clip) }
    y = row.maxY
    return open
  }

  /// `.dialkit-slider`: a fill bar behind the label, the value at its right. Pressing anywhere
  /// on it sets the value at the pointer; clicking the value types one.
  ///
  /// `source`: where the value comes from while it isn't set here, which dims it. `reset`: a button
  /// that stops setting it, and what VoiceOver calls that.
  func slider(_ id: String, _ label: String, value: Double, range: ClosedRange<Double>, step: Double,
              source: String? = nil, reset: (id: String, label: String)? = nil, format: (Double) -> String) {
    let row = CGRect(x: x, y: y, width: width, height: DialStyle.rowHeight)
    let isActive = isActive(id)
    let isHover = hovered == id
    let shown = DialEntry.exact(format(value), value)
    let vw = measure(shown)
    let number = CGRect(x: row.maxX - 18 - max(20, vw), y: row.minY, width: 18 + max(20, vw), height: row.height)
    if isVisible(row) {
      let isTyping = entry?.id == id
      let t = (value - range.lowerBound) / max(1e-9, range.upperBound - range.lowerBound)
      let fillW = (row.width * CGFloat(max(0, min(1, t)))).rounded()
      ctx.addRect(row, radiusPt: DialStyle.radius, fill: isHover && !isActive ? DialStyle.surfaceHover : DialStyle.surface,
                  clipPt: clip)
      if fillW > 0.5 {
        // `.dialkit-slider-fill` sits inside the rounded track (`overflow: hidden`).
        ctx.addRect(row, radiusPt: DialStyle.radius, fill: isActive ? DialStyle.borderHover : DialStyle.surfaceActive,
                    opacity: source == nil ? 1 : 0.4, clipPt: CGRect(x: row.minX, y: row.minY, width: fillW, height: row.height).intersection(clip))
      }
      if (isActive || isHover) && !isTyping {
        // `.dialkit-slider-handle`: 3 × 20, just inside the fill's edge.
        let hx = min(row.maxX - 8, max(row.minX + 5, row.minX + fillW - 6))
        ctx.addRect(CGRect(x: hx, y: row.midY - 10, width: 3, height: 20), radiusPt: 1.5,
                    fill: DialStyle.textPrimary, opacity: isActive ? 0.9 : 0.5, clipPt: clip)
      }
      text(label, x: row.minX + 10, midY: row.midY - 0.5, color: source == nil ? DialStyle.textLabel : DialStyle.textTertiary,
           maxWidth: row.width - vw - 40)
      if let source, !isTyping {
        text(source, x: row.maxX - 22 - vw - measure(source, size: 11), midY: row.midY, size: 11, color: DialStyle.textTertiary)
      }
      if isTyping {
        entry?.draw(ctx, in: row, clip: clip)
      } else {
        text(shown, x: row.maxX - 12 - vw, midY: row.midY,
             color: isActive ? DialStyle.focus : source == nil ? DialStyle.textLabel : DialStyle.textTertiary)
        if entry != nil, isHover, !isActive, DialEntry.isValue(shown), entry?.pointer.map(number.contains) == true {
          // As DialKit marks a value that can be typed: underlined.
          ctx.addRect(CGRect(x: row.maxX - 12 - vw, y: row.midY + 8, width: vw, height: 1), fill: DialStyle.textSecondary,
                      clipPt: clip)
        }
      }
    }
    explain(id, row)
    register(id, row, .slider(range, step: step), shown: shown, number: typesValues && DialEntry.isValue(shown) ? (value, number) : nil)
    if isVisible(row) {
      let fill = (row.width * CGFloat(max(0, min(1, (value - range.lowerBound) / max(1e-9, range.upperBound - range.lowerBound))))).rounded()
      let handle = CGRect(x: min(row.maxX - 8, max(row.minX + 5, row.minX + fill - 6)), y: row.midY - 10, width: 3, height: 20)
      panel.slider(ctx, id, label: source.map { "\(label), \($0)" } ?? label, value: value, range: range, step: step, row: row, handle: handle,
                   number: typesValues && entry?.id != id && entry != nil && DialEntry.isValue(shown) ? number : nil, clip: clip)
    }
    if let reset, entry?.id != id {
      let button = CGRect(x: row.maxX - 18 - vw - 24, y: row.midY - 11, width: 22, height: 22)
      explain(reset.id, button)
      register(reset.id, button, .button)
      if isVisible(button) {
        let isHover = hovered == reset.id
        if isHover { ctx.addRect(button, radiusPt: 6, fill: DialStyle.surfaceHover, clipPt: clip) }
        _ = ctx.drawSymbol("arrow.uturn.backward", centerXPt: Float(button.midX), centerYPt: Float(button.midY), pointSize: 10,
                           role: .semibold, color: isHover ? DialStyle.textPrimary : DialStyle.textSecondary, clipPt: clip)
        panel.button(ctx, reset.id, label: reset.label, frame: button, clip: clip, z: 14, radius: 6)
      }
    }
    y = row.maxY + DialStyle.gap
  }

  /// `.dialkit-segmented` in a labelled row (label left, buttons right), or across the whole row
  /// with no label. Segment `i` registers as `"\(id).\(i)"`.
  func segmented(_ id: String, _ label: String?, options: [String], selected: Int,
                 cornerRadii: SIMD4<Float>? = nil, joinsBelow: Bool = false) {
    let row = CGRect(x: x, y: y, width: width, height: DialStyle.rowHeight)
    if isVisible(row) {
      ctx.addRect(row, radiusPt: DialStyle.radius, fill: DialStyle.surface, clipPt: clip, cornerRadiiPt: cornerRadii)
    }
    explain(id, row)
    var segments: [CGRect] = []
    if let label {
      if isVisible(row) { text(label, x: row.minX + 10, midY: row.midY, color: DialStyle.textLabel) }
      // `.dialkit-segmented-button`: 6 × 8 padding round 13px text, from the right.
      var right = row.maxX - 5
      for option in options.reversed() {
        let w = measure(option) + 16
        segments.insert(CGRect(x: right - w, y: row.midY - 13, width: w, height: 26), at: 0)
        right -= w
      }
    } else {
      let inner = row.insetBy(dx: 5, dy: 5)
      let w = inner.width / CGFloat(max(1, options.count))
      for i in options.indices {
        segments.append(CGRect(x: inner.minX + CGFloat(i) * w, y: row.midY - 13, width: w, height: 26))
      }
    }
    for (i, option) in options.enumerated() {
      let rect = segments[i]
      let sid = "\(id).\(i)"
      if isVisible(row) {
        if i == selected {
          ctx.addRect(rect, radiusPt: 6, fill: DialStyle.chosen, border: DialStyle.border,
                      borderWidthPt: 0.5, clipPt: clip)
        } else if hovered == sid {
          ctx.addRect(rect, radiusPt: 6, fill: DialStyle.surface, clipPt: clip)
        }
        let w = measure(option)
        text(option, x: (rect.midX - w / 2).rounded(), midY: rect.midY,
             color: i == selected ? DialStyle.textPrimary : DialStyle.textLabel)
      }
      register(sid, rect, .segment(i))
    }
    if isVisible(row) {
      panel.segments(ctx, id, label: label ?? help(id) ?? id, options: options, selected: selected, frames: segments, clip: clip)
    }
    y = row.maxY + (joinsBelow ? 0 : DialStyle.gap)
  }

  /// A row showing a value that isn't dragged (`.dialkit-labeled-control` with text).
  func readout(_ id: String, _ label: String, _ value: String, mono: Bool = false) {
    let row = CGRect(x: x, y: y, width: width, height: DialStyle.rowHeight)
    explain(id, row)
    if isVisible(row) {
      ctx.addRect(row, radiusPt: DialStyle.radius, fill: DialStyle.surface, clipPt: clip)
      text(label, x: row.minX + 10, midY: row.midY, color: DialStyle.textLabel)
      let role: FontRole = mono ? .mono : .systemMedium
      let size: CGFloat = mono ? 12 : 13
      let w = measure(value, size: size, role: role)
      text(value, x: row.maxX - 12 - w, midY: row.midY, size: size, role: role, color: DialStyle.textPrimary)
    }
    y = row.maxY + DialStyle.gap
  }

  /// `disabled`: dim, and can't be pressed.
  enum ButtonStyle { case plain, primary, disabled }

  /// `.dialkit-button`s side by side, sharing the row. `about`: what they act on, added to their
  /// names where the same labels repeat down a list.
  func buttons(_ items: [(id: String, label: String, style: ButtonStyle)], about: String? = nil) {
    let h: CGFloat = 34
    let row = CGRect(x: x, y: y, width: width, height: h)
    let gap: CGFloat = 6
    let w = (row.width - gap * CGFloat(items.count - 1)) / CGFloat(max(1, items.count))
    for (i, item) in items.enumerated() {
      let rect = CGRect(x: (row.minX + CGFloat(i) * (w + gap)).rounded(), y: row.minY, width: w.rounded(), height: h)
      if isVisible(rect) {
        let hover = hovered == item.id
        let press = isActive(item.id)
        switch item.style {
        case .plain:
          ctx.addRect(rect, radiusPt: DialStyle.radius,
                      fill: press ? DialStyle.surfaceActive : hover ? DialStyle.surfaceHover : DialStyle.surface,
                      clipPt: clip)
        case .primary:
          ctx.addRect(rect, radiusPt: DialStyle.radius, fill: DialStyle.textPrimary, opacity: press ? 0.83 : hover ? 0.91 : 1,
                      clipPt: clip)
        case .disabled:
          ctx.addRect(rect, radiusPt: DialStyle.radius, fill: DialStyle.surface, opacity: 0.5, clipPt: clip)
        }
        let tw = measure(item.label)
        text(item.label, x: (rect.midX - tw / 2).rounded(), midY: rect.midY,
             color: item.style == .primary ? DialStyle.glass : item.style == .disabled ? DialStyle.textTertiary
               : hover ? DialStyle.textPrimary : DialStyle.textLabel)
      }
      explain(item.id, rect)
      if item.style != .disabled {
        register(item.id, rect, .button)
        if isVisible(rect) {
          panel.button(ctx, item.id, label: about.map { "\(item.label): \($0)" } ?? item.label, frame: rect, clip: clip)
        }
      }
    }
    y = row.maxY + DialStyle.gap
  }

  /// Room for a control the panel doesn't draw itself (a text field): returns the row and moves
  /// past it. The caller draws in the row and handles its presses.
  func reserve(_ id: String, height: CGFloat) -> CGRect {
    let row = CGRect(x: x, y: y, width: width, height: height)
    explain(id, row)
    y = row.maxY + DialStyle.gap
    return row
  }

  /// A line of quiet text (a status, a hint).
  func note(_ s: String, color: SIMD4<Float> = DialStyle.textSecondary) {
    let row = CGRect(x: x, y: y, width: width, height: 22)
    if isVisible(row) {
      text(s, x: x + 2, midY: row.midY, size: 12, color: color, maxWidth: width - 4)
    }
    y = row.maxY + 2
  }

  /// A label for something that isn't there to press.
  func dimmedRow(_ s: String) {
    let row = CGRect(x: x, y: y, width: width, height: 26)
    if isVisible(row) { text(s, x: row.minX + 8, midY: row.midY, color: DialStyle.textTertiary, maxWidth: row.width - 16) }
    y = row.maxY
  }

  /// A selectable list row (the App motion list): label, a quiet detail at the right.
  static let listStep: CGFloat = 32
  func listRow(_ id: String, _ label: String, detail: String, selected: Bool, modified: Bool,
               swatch: SIMD4<Float>? = nil) {
    let row = CGRect(x: x, y: y, width: width, height: 30)
    if isVisible(row) {
      if selected {
        ctx.addRect(row, radiusPt: 6, fill: DialStyle.surfaceActive, clipPt: clip)
      } else if hovered == id {
        ctx.addRect(row, radiusPt: 6, fill: DialStyle.surface, clipPt: clip)
      }
      let dw = measure(detail, size: 11, role: .mono)
      _ = ctx.drawText(detail, xPt: Float(row.maxX - 8 - dw), yPt: DialStyle.top(centringCapsOn: row.midY, size: 11, scale: scale),
                       role: .mono, sizePt: 11, color: DialStyle.textSecondary, clipPt: clip)
      var tx = row.minX + 8
      if let swatch {
        let chip = CGRect(x: tx, y: row.midY - 8, width: 16, height: 16)
        ctx.addRect(chip, radiusPt: 5, fill: DialStyle.glass, clipPt: clip)
        ctx.addRect(chip, radiusPt: 5, fill: swatch, border: DialStyle.borderHover, borderWidthPt: 0.5, clipPt: clip)
        tx = chip.maxX + 8
      }
      text(label, x: tx, midY: row.midY, color: selected ? DialStyle.textPrimary : DialStyle.textLabel,
           maxWidth: row.maxX - dw - 22 - tx)
      if modified {
        ctx.addDot(CGPoint(x: row.maxX - 12 - dw - 4, y: row.midY), radiusPt: 2.5, color: DialStyle.focus)
      }
    }
    explain(id, row)
    register(id, row, .button)
    if isVisible(row) { panel.button(ctx, id, label: label, selected: selected, frame: row, clip: clip, radius: 6) }
    y = row.maxY + 2
  }

  /// A value made of several (a colour, a text style) in one row: a swatch, its label, a summary
  /// and a chevron. Returns whether it's open, so the caller draws its parts.
  @discardableResult
  func disclosure(_ id: String, _ label: String, detail: String, swatch: SIMD4<Float>? = nil, open: Bool) -> Bool {
    let row = CGRect(x: x, y: y, width: width, height: DialStyle.rowHeight)
    if isVisible(row) {
      ctx.addRect(row, radiusPt: DialStyle.radius, fill: hovered == id ? DialStyle.surfaceHover : DialStyle.surface, clipPt: clip)
      var tx = row.minX + 10
      if let swatch {
        let chip = CGRect(x: tx, y: row.midY - 8, width: 16, height: 16)
        ctx.addRect(chip, radiusPt: 5, fill: DialStyle.glass, clipPt: clip)
        ctx.addRect(chip, radiusPt: 5, fill: swatch, border: DialStyle.borderHover, borderWidthPt: 0.5, clipPt: clip)
        tx = chip.maxX + 8
      }
      let dw = measure(detail, size: 12)
      text(label, x: tx, midY: row.midY - 0.5, color: DialStyle.textLabel, maxWidth: row.maxX - 36 - dw - tx)
      text(detail, x: row.maxX - 28 - dw, midY: row.midY, size: 12, color: DialStyle.textSecondary)
      _ = ctx.drawSymbol(open ? "chevron.down" : "chevron.right", centerXPt: Float(row.maxX - 15),
                         centerYPt: Float(row.midY), pointSize: 9, role: .semibold, color: DialStyle.textTertiary, clipPt: clip)
    }
    explain(id, row)
    register(id, row, .button)
    if isVisible(row) { panel.folder(ctx, id, open: open, frame: row, clip: clip) }
    y = row.maxY + DialStyle.gap
    return open
  }

  /// "Hold H over a control…": quiet text round a key cap.
  static func keyHint(_ ctx: RenderContext, x: CGFloat, midY: CGFloat, before: String, key: String, after: String,
                      opacity: Float = 1) {
    let size: CGFloat = 12
    let top = DialStyle.top(centringCapsOn: midY, size: size, scale: CGFloat(ctx.scale))
    func put(_ s: String, _ x: CGFloat) -> CGFloat {
      _ = ctx.drawText(s, xPt: Float(x), yPt: top, role: .systemMedium, sizePt: size, color: DialStyle.textSecondary,
                       opacity: opacity)
      return x + ctx.atlas.measureWidth(text: s, role: .systemMedium, sizePt: size)
    }
    let edge = put(before, x) + 5
    let cap = CGRect(x: edge.rounded(), y: (midY - 9).rounded(), width: 18, height: 18)
    ctx.addRect(cap, radiusPt: 5, fill: DialStyle.glass, border: DialStyle.borderHover, borderWidthPt: 1, opacity: opacity)
    _ = put(key, cap.midX - ctx.atlas.measureWidth(text: key, role: .systemMedium, sizePt: size) / 2)
    _ = put(after, cap.maxX + 5)
  }

  /// A group's caption in a list.
  static let captionStep: CGFloat = 30
  func caption(_ s: String) {
    let row = CGRect(x: x, y: y + 6, width: width, height: 22)
    if isVisible(row) {
      text(s, x: x + 8, midY: row.midY, size: 12, role: .systemSemibold, color: DialStyle.textTertiary)
    }
    y = row.maxY + 2
  }

  // MARK: Colours

  /// Little squares to pick a colour from, in rows. One with no colour is None.
  func swatches(_ id: String, _ items: [(id: String, label: String, color: SIMD4<Float>?)], selected: String?) {
    let size: CGFloat = 22, columns = 10, step = (width - size) / CGFloat(columns - 1), top = y
    for (i, item) in items.enumerated() {
      let chip = CGRect(x: (x + CGFloat(i % columns) * step).rounded(), y: top + CGFloat(i / columns) * (size + 6), width: size, height: size)
      let itemID = "\(id).\(item.id)", isPicked = item.id == selected
      if isVisible(chip) {
        ctx.addRect(chip, radiusPt: 6, fill: DialStyle.glass, clipPt: clip)
        ctx.addRect(chip, radiusPt: 6, fill: item.color ?? DialStyle.surface, border: DialStyle.borderHover, borderWidthPt: 0.5, clipPt: clip)
        if item.color == nil {
          _ = ctx.drawSymbol("nosign", centerXPt: Float(chip.midX), centerYPt: Float(chip.midY), pointSize: 11, role: .medium, color: DialStyle.textSecondary, clipPt: clip)
        }
        if isPicked || hovered == itemID {
          ctx.addRect(chip.insetBy(dx: -2, dy: -2), radiusPt: 8, fill: .zero, border: isPicked ? DialStyle.focus : DialStyle.borderHover, borderWidthPt: 1.5, clipPt: clip)
        }
      }
      explain(itemID, chip)
      register(itemID, chip, .button)
      if isVisible(chip) { panel.button(ctx, itemID, label: item.label, selected: isPicked, frame: chip, clip: clip, radius: 6) }
      y = chip.maxY + DialStyle.gap + 2
    }
  }

  /// A field of one hue: more vivid to the right, lighter to the top. Its handle is dragged both ways, as a bezier's is.
  func colorField(_ id: String, _ label: String, l: Double, c: Double, h: Double, chroma: Double, height: CGFloat = 120) {
    let box = CGRect(x: x, y: y, width: width, height: height)
    explain(id, box)
    if isVisible(box) {
      let columns = 24, rows = 8
      let colors = Self.field(hue: h, chroma: chroma, columns: columns, rows: rows), radius = DialStyle.radius
      func edge(_ i: Int, _ n: Int, _ from: CGFloat, _ length: CGFloat) -> CGFloat { ((from + length * CGFloat(i) / CGFloat(n)) * scale).rounded() / scale }
      for column in 0..<columns {
        for row in 0..<rows {
          let left = edge(column, columns, box.minX, box.width), top = edge(row, rows, box.minY, box.height)
          let cell = CGRect(x: left, y: top, width: edge(column + 1, columns, box.minX, box.width) - left, height: edge(row + 1, rows, box.minY, box.height) - top)
          let corners = SIMD4<Float>(column == 0 && row == 0 ? radius : 0, column == columns - 1 && row == 0 ? radius : 0,
                                     column == columns - 1 && row == rows - 1 ? radius : 0, column == 0 && row == rows - 1 ? radius : 0)
          ctx.addRect(cell, fill: colors[column * (rows + 1) + row], fillBottom: colors[column * (rows + 1) + row + 1], clipPt: clip,
                      cornerRadiiPt: corners == .zero ? nil : corners)
        }
      }
      ctx.addRect(box, radiusPt: radius, fill: .zero, border: DialStyle.border, borderWidthPt: 1, clipPt: clip)
      let at = CGPoint(x: box.minX + box.width * CGFloat(min(1, c / chroma)), y: box.minY + box.height * CGFloat(1 - max(0, min(1, l))))
      ctx.withClip(clip) {
        ctx.addDot(at, radiusPt: 7, color: DisplayColor.oklch(l, c, h), border: SIMD4(1, 1, 1, 1), borderWidthPt: 2)
        ctx.addDot(at, radiusPt: 8, color: .zero, border: SIMD4(0, 0, 0, 0.35), borderWidthPt: 1)
      }
    }
    register(id, box, .handle(1, unit: box))
    if isVisible(box) {
      ctx.registerHit(HitRegion(id: id, rectPt: box, clipRectPt: clip, zOrder: 10, role: .slider, label: label,
                                value: String(format: "Lightness %.2f, chroma %.3f", l, c), help: help(id)))
    }
    y = box.maxY + DialStyle.gap
  }

  /// The last field's colours, a column at a time. Finding the nearest one a display can show takes a while.
  private static var field: (hue: Double, colors: [SIMD4<Float>])?
  private static func field(hue: Double, chroma: Double, columns: Int, rows: Int) -> [SIMD4<Float>] {
    if let field, field.hue == hue { return field.colors }
    let colors = (0..<columns).flatMap { column in
      (0...rows).map { row in
        DisplayColor.oklch(1 - Double(row) / Double(rows), chroma * (Double(column) + 0.5) / Double(columns), hue)
      }
    }
    field = (hue, colors)
    return colors
  }

  /// A thin strip of colours along the foot of the slider just drawn: what each end of it means.
  func strip(_ colors: [SIMD4<Float>]) {
    let row = CGRect(x: x + 10, y: y - DialStyle.gap - 5, width: width - 20, height: 2)
    guard isVisible(row), colors.count > 1 else { return }
    let step = row.width / CGFloat(colors.count - 1)
    for i in 0..<(colors.count - 1) {
      ctx.addRect(CGRect(x: row.minX + CGFloat(i) * step, y: row.minY, width: step + 0.5, height: row.height), fill: colors[i], fillBottom: colors[i + 1],
                  gradientAxis: 1, clipPt: clip)
    }
  }

  /// One change: what it's of, its value before and after, and a button that puts it back.
  func change(_ id: String, _ title: String, _ from: String, _ to: String) {
    let row = CGRect(x: x, y: y, width: width, height: 46)
    let button = CGRect(x: row.maxX - 32, y: row.midY - 13, width: 26, height: 26), isHover = hovered == id
    if isVisible(row) {
      ctx.addRect(row, radiusPt: DialStyle.radius, fill: DialStyle.surface, clipPt: clip)
      text(title, x: row.minX + 10, midY: row.minY + 15, size: 12, color: DialStyle.textPrimary, maxWidth: row.width - 50)
      text("\(from) → \(to)", x: row.minX + 10, midY: row.minY + 31, size: 12, color: DialStyle.textSecondary, maxWidth: row.width - 50)
      if isHover { ctx.addRect(button, radiusPt: 6, fill: DialStyle.surfaceHover, clipPt: clip) }
      _ = ctx.drawSymbol("arrow.uturn.backward", centerXPt: Float(button.midX), centerYPt: Float(button.midY), pointSize: 10, role: .semibold,
                         color: isHover ? DialStyle.textPrimary : DialStyle.textSecondary, clipPt: clip)
    }
    explain(id, button)
    register(id, button, .button)
    if isVisible(button) { panel.button(ctx, id, label: "Put back \(title)", frame: button, clip: clip, radius: 6) }
    y = row.maxY + DialStyle.gap
  }

  // MARK: Curves

  /// `.dialkit-easing-viz`: 148 tall, a 5% × 10% dot grid, the curve, and for a bezier its two
  /// draggable handles on their tangents. `ease` draws any easing; `bezier`, when given, adds
  /// the handles (registered as `"\(id).1"` and `"\(id).2"`).
  func easing(_ id: String, ease: (Double) -> Double, bezier: (Double, Double, Double, Double)?,
              cornerRadii: SIMD4<Float>? = nil, height: CGFloat = 148) {
    let box = CGRect(x: x, y: y, width: width, height: height)
    explain(id, box)
    // The unit square: x across the middle 80%; y fitted so 0…1 and both handles show, with
    // room for a handle's halo (overshooting curves such as a back ease shrink to fit).
    var lo = 0.0, hi = 1.0
    if let (_, y1, _, y2) = bezier {
      lo = min(lo, y1, y2)
      hi = max(hi, y1, y2)
    }
    for i in 0...48 {
      let v = ease(Double(i) / 48)
      if v.isFinite { lo = min(lo, v); hi = max(hi, v) }
    }
    let span = CGFloat(hi - lo)
    let usable = box.height - 28
    let unitH = min(box.height * 0.56, usable / span)
    let base = box.midY + unitH * CGFloat(hi + lo) / 2
    let unit = CGRect(x: box.minX + box.width * 0.1, y: base - unitH, width: box.width * 0.8, height: unitH)
    func point(_ px: Double, _ py: Double) -> CGPoint {
      CGPoint(x: unit.minX + unit.width * CGFloat(px), y: unit.maxY - unit.height * CGFloat(py))
    }
    if isVisible(box) {
      ctx.addRect(box, radiusPt: DialStyle.radius, fill: DialStyle.surface, clipPt: clip, cornerRadiiPt: cornerRadii)
      let inner = box.intersection(clip)
      // `radial-gradient(circle, border-hover .75px, transparent 1px)` at `5% 10%`: one dot per tile's centre.
      for row in 0..<10 {
        for col in 0..<20 {
          let c = CGPoint(x: box.minX + box.width * (CGFloat(col) + 0.5) / 20,
                          y: box.minY + box.height * (CGFloat(row) + 0.5) / 10)
          if inner.contains(c) { ctx.addDot(c, radiusPt: 0.75, color: DialStyle.borderHover) }
        }
      }
      ctx.withClip(box.intersection(clip)) {
        var points: [CGPoint] = []
        let n = 96
        for i in 0...n {
          let t = Double(i) / Double(n)
          points.append(point(t, ease(t)))
        }
        if let (x1, y1, x2, y2) = bezier {
          ctx.addPolyline([point(0, 0), point(x1, y1)], widthPt: 1.5, color: DialStyle.textSecondary)
          ctx.addPolyline([point(1, 1), point(x2, y2)], widthPt: 1.5, color: DialStyle.textSecondary)
        }
        ctx.addPolyline(points, widthPt: 2, color: DialStyle.textPrimary)
        ctx.addDot(point(0, 0), radiusPt: 3, color: DialStyle.textPrimary)
        ctx.addDot(point(1, 1), radiusPt: 3, color: DialStyle.textPrimary)
        if let (x1, y1, x2, y2) = bezier {
          for (i, p) in [(x1, y1), (x2, y2)].enumerated() {
            let c = point(p.0, p.1)
            let hid = "\(id).\(i + 1)"
            if hovered == hid || pressed == hid {
              ctx.addDot(c, radiusPt: 9.5, color: DialStyle.textPrimary, opacity: 0.2)
            }
            ctx.addDot(c, radiusPt: 4.5, color: DialStyle.textPrimary)
          }
        }
      }
    }
    if let (x1, y1, x2, y2) = bezier {
      for (i, p) in [(x1, y1), (x2, y2)].enumerated() {
        let c = point(p.0, p.1)
        // A point dragged in two directions: no primitive does that, so it has a region of its own.
        let hid = "\(id).\(i + 1)", target = CGRect(x: c.x - 12, y: c.y - 12, width: 24, height: 24)
        register(hid, target, .handle(i + 1, unit: unit))
        if target.intersects(clip) {
          ctx.registerHit(HitRegion(id: hid, rectPt: target, clipRectPt: clip, zOrder: 10, role: .slider,
                                    label: "Handle \(i + 1)", value: String(format: "%.2f, %.2f", p.0, p.1), help: help(id)))
        }
      }
    }
    y = box.maxY + (cornerRadii == nil ? DialStyle.gap : 0)
  }

  /// `.dialkit-spring-viz`: 72 tall, the spring's step response from 0 to 1 with a dashed guide at
  /// the target and a tick every 100 ms along the foot.
  func spring(_ id: String, samples: [Double], durationMs: Double, cornerRadii: SIMD4<Float>? = nil, height: CGFloat = 72) {
    let box = CGRect(x: x, y: y, width: width, height: height)
    explain(id, box)
    if isVisible(box) {
      ctx.addRect(box, radiusPt: DialStyle.radius, fill: DialStyle.surface, clipPt: clip, cornerRadiiPt: cornerRadii)
      let plot = CGRect(x: box.minX + 10, y: box.minY + 18, width: box.width - 20, height: box.height - 30)
      func py(_ v: Double) -> CGFloat { plot.maxY - plot.height * CGFloat(v) }
      ctx.withClip(box.intersection(clip)) {
        // `.dialkit-spring-guide`: dashed 3 on, 4 off.
        var gx = plot.minX
        while gx < plot.maxX {
          ctx.addRect(CGRect(x: gx, y: py(1) - 0.5, width: min(3, plot.maxX - gx), height: 1), fill: DialStyle.border)
          gx += 7
        }
        if durationMs.isFinite, durationMs > 0 {
          var t = 0.0
          while t <= durationMs + 0.5 {
            let tx = plot.minX + plot.width * CGFloat(t / durationMs)
            ctx.addRect(CGRect(x: tx - 0.5, y: box.maxY - 8, width: 1, height: 4), fill: DialStyle.textSecondary,
                        opacity: 0.6)
            t += 100
          }
        }
        let n = max(1, samples.count - 1)
        let points = samples.enumerated().map { i, v in
          CGPoint(x: plot.minX + plot.width * CGFloat(i) / CGFloat(n), y: py(v))
        }
        ctx.addPolyline(points, widthPt: 1.6, color: DialStyle.textPrimary)
      }
    }
    y = box.maxY + (cornerRadii == nil ? DialStyle.gap : 0)
  }
}

extension DialStyle {
  /// Top corners rounded, bottom square: a curve box joined to the row under it.
  static let topRadii = SIMD4<Float>(radius, radius, 0, 0)
  /// Bottom corners rounded: the row under a curve box.
  static let bottomRadii = SIMD4<Float>(0, 0, radius, radius)
}
