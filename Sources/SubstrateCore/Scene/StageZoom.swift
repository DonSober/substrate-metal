import CoreGraphics
import Foundation
import ZeroKitCore

/// The component browser's canvas zoom: scales everything on a story's stage, up to 8x, to inspect
/// it closely. The stage is redrawn at the larger scale (`RenderContext.withZoom`), not magnified,
/// so edges, type and glass gain detail and glass keeps its optics.
///
/// Stories lay out and hit-test in content points, the stage as it is at 100%; `content(_:)` takes
/// a pointer there. Pinch or ⌘-scroll zooms about the pointer, scrolling pans, ⌘+ ⌘− ⌘0 and the
/// control in the stage's corner step it.
@MainActor
final class StageZoom {
  static let range: ClosedRange<CGFloat> = 1...8
  static let steps: [CGFloat] = [1, 1.5, 2, 3, 4, 6, 8]
  /// The canvas's scroll zone for sideways panning, registered while zoomed.
  nonisolated static let zoneID = "stage.zoom"

  private(set) var factor: CGFloat = 1
  /// How far the zoomed content is moved left and up from the stage's top-left (pt).
  private var pan = CGPoint.zero
  /// Where the stage was last drawn.
  private(set) var stage: CGRect = .zero
  private var buttons: [(id: String, rect: CGRect)] = []

  var isZoomed: Bool { factor > 1 }

  // MARK: Mapping

  /// Canvas = content * factor + offset.
  private var offset: CGPoint {
    CGPoint(x: stage.minX * (1 - factor) - pan.x, y: stage.minY * (1 - factor) - pan.y)
  }

  /// The content point under a canvas point.
  func content(_ p: CGPoint) -> CGPoint {
    guard isZoomed else { return p }
    return CGPoint(x: (p.x - offset.x) / factor, y: (p.y - offset.y) / factor)
  }

  /// A canvas point in the stage's own space, if it's on the stage.
  func stagePoint(_ point: CGPoint?) -> CGPoint? {
    point.flatMap { isOnStage($0) ? content($0) : nil }
  }

  // MARK: Changes. Each returns whether anything moved.

  /// Zooms to `target` keeping what's under `anchor` in place.
  @discardableResult
  func zoom(to target: CGFloat, at anchor: CGPoint? = nil) -> Bool {
    var next = min(max(target, Self.range.lowerBound), Self.range.upperBound)
    if next < 1.01 { next = 1 }
    guard next != factor else { return false }
    let a = anchor.flatMap { stage.contains($0) ? $0 : nil } ?? CGPoint(x: stage.midX, y: stage.midY)
    let c = content(a)
    factor = next
    pan = CGPoint(x: (c.x - stage.minX) * next - (a.x - stage.minX), y: (c.y - stage.minY) * next - (a.y - stage.minY))
    clampPan()
    return true
  }

  @discardableResult
  func step(_ direction: Int, at anchor: CGPoint? = nil) -> Bool {
    let next = direction > 0 ? Self.steps.first { $0 > factor + 0.01 } : Self.steps.last { $0 < factor - 0.01 }
    return next.map { zoom(to: $0, at: anchor) } ?? false
  }

  /// Moves the view over the content (positive: further right and down).
  @discardableResult
  func pan(dx: CGFloat, dy: CGFloat) -> Bool {
    guard isZoomed else { return false }
    let before = pan
    pan.x += dx
    pan.y += dy
    clampPan()
    return pan != before
  }

  func reset() {
    factor = 1
    pan = .zero
  }

  /// The content always covers the stage.
  private func clampPan() {
    pan.x = min(max(0, pan.x), stage.width * (factor - 1))
    pan.y = min(max(0, pan.y), stage.height * (factor - 1))
  }

  // MARK: Drawing

  /// Draws a story's stage at the current zoom, held to `rect`.
  func draw(_ ctx: RenderContext, in rect: CGRect, _ body: () -> Void) {
    if stage != rect {
      stage = rect
      clampPan()
    }
    guard isZoomed else {
      body()
      return
    }
    ctx.withClip(rect) {
      ctx.withZoom(Float(factor), offsetPt: offset, body)
    }
    ctx.registerScrollZone(id: Self.zoneID, rectPt: rect, isHorizontal: true)
  }

  /// − 100% + in the stage's bottom-left corner, over whatever the stage shows. The percentage
  /// returns to 100%.
  func drawControl(_ ctx: RenderContext, hovered: CGPoint?, panel: PanelControls) {
    let bar = CGRect(x: stage.minX + 12, y: stage.maxY - 12 - 28, width: 112, height: 28)
    let layer = RenderLayer.overlay
    ctx.addRect(bar, radiusPt: 8, fill: Theme.white, border: DialStyle.border, borderWidthPt: 1, layer: layer)
    let parts: [(id: String, label: String, name: String, x: CGFloat, w: CGFloat, enabled: Bool)] = [
      ("zoom.out", "−", "Zoom out", 0, 30, factor > Self.range.lowerBound),
      ("zoom.reset", "\(Int((factor * 100).rounded()))%", "Reset zoom", 30, 52, isZoomed),
      ("zoom.in", "+", "Zoom in", 82, 30, factor < Self.range.upperBound),
    ]
    buttons = []
    for part in parts {
      let r = CGRect(x: bar.minX + part.x, y: bar.minY, width: part.w, height: bar.height)
      if part.enabled, let hovered, r.contains(hovered) {
        ctx.addRect(r.insetBy(dx: 2, dy: 2), radiusPt: 6, fill: DialStyle.surface, layer: layer)
      }
      let size: CGFloat = part.id == "zoom.reset" ? 12 : 15
      let width = ctx.atlas.measureWidth(text: part.label, role: .systemMedium, sizePt: size)
      _ = ctx.drawText(part.label, xPt: Float(r.midX - width / 2),
                       yPt: DialStyle.top(centringCapsOn: r.midY, size: size, scale: CGFloat(ctx.scale)),
                       role: .systemMedium, sizePt: size,
                       color: part.enabled ? DialStyle.textPrimary : DialStyle.textTertiary, layer: layer)
      // A button that can't go further still covers the stage under it.
      panel.button(ctx, part.id, label: part.name, disabled: !part.enabled, frame: r, z: 20, radius: 6)
      buttons.append((part.id, r))
    }
  }

  // MARK: Input

  /// A button of the control was pressed.
  func press(_ id: String) {
    switch id {
    case "zoom.out": step(-1)
    case "zoom.in": step(1)
    default: reset()
    }
  }

  /// Whether a canvas point is on the stage and not on the control.
  func isOnStage(_ p: CGPoint) -> Bool {
    stage.contains(p) && !buttons.contains { $0.rect.contains(p) }
  }
}
