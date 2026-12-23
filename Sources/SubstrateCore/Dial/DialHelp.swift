import CoreGraphics
import Foundation
import SubstrateMotion
import ZeroKitCore

/// One control a panel drew: the whole row (a segmented control is one, not its segments), with
/// what it does.
struct DialControl {
  let id: String
  let rect: CGRect
  let help: String
  /// The card it's a row of, which its help stands beside.
  var card: CGRect? = nil
}

/// A panel's help mode, after DialKit's: while H is held, the control under the pointer explains
/// itself in a box above it and the rest of the panel dims. A footer line points to H until its
/// first press. One is shared by every story's panel.
@MainActor
final class DialHelp {
  private static let footerFull: CGFloat = 40
  private static let fadeSpec = MotionSpec.tween(120, .easeOut)
  private static let footerSpec = MotionSpec.tween(200, .cubicBezier(0.2, 0, 0, 1))
  /// How far the rest of the panel fades into its own white.
  private static let dim: Float = 0.72

  /// Called at the first press ever, so the footer can stay away on later launches.
  var onFirstUse: (() -> Void)?
  var reduceMotion = false

  private(set) var isHeld = false
  private var showsHint = true
  private var footer = MotionValue(1)
  private var fade = MotionValue(0)
  /// The control being explained; kept while it fades out.
  private var shown: String?
  /// Whether `shown` is under the pointer now.
  private var hasTarget = false

  func hideHint() {
    showsHint = false
    footer.snap(to: 0)
  }

  func setHeld(_ held: Bool) {
    guard held != isHeld else { return }
    isHeld = held
    guard held, showsHint else { return }
    showsHint = false
    if reduceMotion { footer.snap(to: 0) } else { footer.animate(to: 0, spec: Self.footerSpec) }
    onFirstUse?()
  }

  /// Steps the fades. Frames keep coming while H is held, as the control under the pointer is only
  /// known once the panel has drawn.
  func advance(dtMs: Double) -> Bool {
    let target: Double = isHeld && hasTarget ? 1 : 0
    if fade.target != target { fade.animate(to: target, spec: Self.fadeSpec, holdsFirstFrame: false) }
    let fading = fade.advance(dtMs: dtMs)
    let folding = footer.advance(dtMs: dtMs)
    return fading || folding || isHeld
  }

  // MARK: Layout

  /// The footer's height, pinned to the panel's bottom.
  var footerHeight: CGFloat { (Self.footerFull * CGFloat(max(0, min(1, footer.value)))).rounded() }

  /// Where a panel's rows show: inside its border, above the footer.
  func content(of panel: CGRect) -> CGRect {
    var r = panel.insetBy(dx: 1, dy: 1)
    r.size.height = max(0, r.height - footerHeight)
    return r
  }

  // MARK: Drawing

  /// Draws the footer, then the help over the panel. Call once its rows are drawn, outside their
  /// clip. `pressed`: something is being dragged, so the control explained stays put.
  /// `outside`: controls beside the panel, which explain themselves without dimming it.
  func draw(_ ctx: RenderContext, panel: CGRect, controls: [DialControl], outside: [DialControl] = [], pointer: CGPoint?,
            pressed: Bool) {
    let content = content(of: panel)
    drawFooter(ctx, panel)
    if isHeld, !pressed || shown == nil {
      // Rows are 6 pt apart: reaching 3 pt out leaves no gap to flicker in.
      let hit = pointer.flatMap { p in
        content.contains(p) ? controls.last { $0.rect.insetBy(dx: -3, dy: -3).contains(p) }
          : outside.last { $0.rect.contains(p) }
      }
      hasTarget = hit != nil
      if let hit { shown = hit.id }
    }
    let amount = Float(max(0, min(1, fade.value)))
    guard amount > 0.002, let control = (controls + outside).first(where: { $0.id == shown }) else {
      if !isHeld { shown = nil; hasTarget = false }
      return
    }
    if outside.contains(where: { $0.id == control.id }) {
      // Under a chip, or beside a card's row: over the card, its text would show through.
      let gap: CGFloat = 6
      let at = control.card.map { CGRect(x: $0.maxX + 8, y: control.rect.minY - gap, width: 0, height: 0) }
        ?? CGRect(x: control.rect.minX, y: control.rect.minY, width: 0, height: control.rect.height)
      let space = CGRect(x: at.minX - DialStyle.insetX, y: at.minY, width: DialStyle.panelWidth,
                         height: panel.maxY - at.minY)
      return drawBox(ctx, control.help, by: at, panel: space, opacity: amount, layer: .popover)
    }
    let scale = CGFloat(ctx.scale)
    func snap(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }
    let r = control.rect.intersection(content)
    guard !r.isNull else { return }
    let hole = CGRect(x: snap(r.minX), y: snap(r.minY), width: snap(r.maxX) - snap(r.minX),
                      height: snap(r.maxY) - snap(r.minY))
    drawScrim(ctx, panel.insetBy(dx: 1, dy: 1), around: hole, opacity: amount * Self.dim)
    drawBox(ctx, control.help, by: hole, panel: panel, opacity: amount)
  }

  /// White over everything but `hole`. The panel is white itself, so the control's rounded corners
  /// need no cutting out.
  private func drawScrim(_ ctx: RenderContext, _ area: CGRect, around hole: CGRect, opacity: Float) {
    let radius = DialStyle.panelRadius - 1
    let white = DialStyle.glass
    let parts: [(CGRect, SIMD4<Float>)] = [
      (CGRect(x: area.minX, y: area.minY, width: area.width, height: hole.minY - area.minY), SIMD4(radius, radius, 0, 0)),
      (CGRect(x: area.minX, y: hole.maxY, width: area.width, height: area.maxY - hole.maxY), SIMD4(0, 0, radius, radius)),
      (CGRect(x: area.minX, y: hole.minY, width: hole.minX - area.minX, height: hole.height), .zero),
      (CGRect(x: hole.maxX, y: hole.minY, width: area.maxX - hole.maxX, height: hole.height), .zero),
    ]
    for (rect, radii) in parts where rect.width > 0 && rect.height > 0 {
      ctx.addRect(rect, fill: white, opacity: opacity, layer: .overlay, cornerRadiiPt: radii == .zero ? nil : radii)
    }
  }

  private func drawBox(_ ctx: RenderContext, _ help: String, by control: CGRect, panel: CGRect, opacity: Float,
                       layer: RenderLayer = .overlay) {
    let size: CGFloat = 13, lineHeight: CGFloat = 17, padX: CGFloat = 9, padY: CGFloat = 7, gap: CGFloat = 6
    let width = panel.width - DialStyle.insetX * 2
    let lines = Self.wrap(help, width: width - padX * 2) {
      ctx.atlas.measureWidth(text: $0, role: .systemMedium, sizePt: size)
    }
    let height = CGFloat(lines.count) * lineHeight + padY * 2
    // Above the control, or below it where there's no room.
    var y = control.minY - gap - height
    if y < panel.minY + 4 { y = control.maxY + gap }
    let box = CGRect(x: panel.minX + DialStyle.insetX, y: y, width: width, height: height)
    ctx.addSoftShadow(box, radiusPt: DialStyle.radius, sigmaPt: 7, offsetYPt: 4, color: SIMD4(0, 0, 0, 0.16),
                      opacity: opacity, layer: layer)
    ctx.addRect(box, radiusPt: DialStyle.radius, fill: DialStyle.glass, border: DialStyle.border, borderWidthPt: 1,
                opacity: opacity, layer: layer)
    for (i, line) in lines.enumerated() {
      let mid = box.minY + padY + lineHeight * (CGFloat(i) + 0.5)
      _ = ctx.drawText(line, xPt: Float(box.minX + padX),
                       yPt: DialStyle.top(centringCapsOn: mid, size: size, scale: CGFloat(ctx.scale)),
                       role: .systemMedium, sizePt: size, color: DialStyle.textPrimary, opacity: opacity, layer: layer)
    }
  }

  private func drawFooter(_ ctx: RenderContext, _ panel: CGRect) {
    let height = footerHeight
    guard height > 0 else { return }
    let opacity = Float(max(0, min(1, footer.value)))
    let x = panel.minX + DialStyle.insetX
    let area = CGRect(x: x, y: panel.maxY - 1 - height, width: panel.width - DialStyle.insetX * 2, height: height)
    ctx.withClip(area.insetBy(dx: -DialStyle.insetX + 1, dy: 0)) {
      ctx.addRect(CGRect(x: area.minX, y: area.minY, width: area.width, height: 1), fill: DialStyle.border, opacity: opacity)
      DialBuilder.keyHint(ctx, x: area.minX + 2, midY: area.minY + Self.footerFull / 2, before: "Hold", key: "H",
                          after: "over a control to see what it does.", opacity: opacity)
    }
  }

  /// `text` broken at spaces to fit `width`; its own line breaks are kept.
  private static func wrap(_ text: String, width: CGFloat, measure: (String) -> CGFloat) -> [String] {
    text.components(separatedBy: "\n").flatMap { paragraph -> [String] in
      var lines: [String] = []
      var line = ""
      for word in paragraph.split(separator: " ") {
        let next = line.isEmpty ? String(word) : "\(line) \(word)"
        if !line.isEmpty, measure(next) > width {
          lines.append(line)
          line = String(word)
        } else {
          line = next
        }
      }
      return lines + [line]
    }
  }
}
