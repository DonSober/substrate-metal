import CoreGraphics
import Foundation
import ZeroKitMotion
import ZeroKitCore

/// The picked transition's curve, large. A bezier has two handles to drag.
@MainActor
final class CurvePiece: DrawnPiece {
  let info = StoryInfo(id: "curvePiece", name: "Curve", tier: .system, description: "The curve.")
  var spec = MotionSpec.instant
  /// Off for one that follows a token: there's nothing of its own to drag.
  var hasHandles = true
  var panel: PanelControls?
  var hovered: String?
  var pressed: String?
  /// What the last draw left to take hold of.
  var hits: [DialHit] = []
  let size = CGSize(width: 320, height: 236)

  func draw(_ ctx: RenderContext, in box: CGRect, pointer: CGPoint?) {
    guard let panel else { return }
    ctx.addRect(box, radiusPt: 12, fill: Theme.white, border: DialStyle.border, borderWidthPt: 1)
    let b = DialBuilder(ctx: ctx, x: box.minX + 8, width: box.width - 16, top: box.minY + 8, clip: box, hovered: hovered,
                        panel: panel, pressed: pressed)
    switch spec.kind {
    case .tween(_, let ease):
      let fn = ease.function
      b.easing("cv.motion.curve", ease: { fn($0) }, bezier: hasHandles ? MotionView.bezier(of: ease) : nil, height: box.height - 16)
    case .spring(let p):
      let (samples, durationMs) = MotionView.springCurve(p)
      b.spring("mo.spring", samples: samples, durationMs: durationMs, height: box.height - 40)
      b.note(durationMs.isFinite ? "Settles in \(Int(durationMs)) ms" : "Never settles")
    case .inertia, .instant:
      b.note("No curve to show.")
    }
    hits = b.hits
  }
}

/// Move, scale, fade and colour on plain shapes, all on one transition.
@MainActor
final class LanesPiece: DrawnPiece {
  let info: StoryInfo
  private var label = ""
  private var progress = MotionValue(0)
  let size = CGSize(width: 320, height: 236)

  init(id: String) { info = StoryInfo(id: id, name: "Lanes", tier: .system, description: "Plain shapes.") }

  func play(_ label: String, spec: MotionSpec, forward: Bool) {
    self.label = label
    progress.animate(to: forward ? 1 : 0, spec: spec)
  }

  func advance(dtMs: Double) -> Bool { progress.advance(dtMs: dtMs) }

  func draw(_ ctx: RenderContext, in rect: CGRect, pointer: CGPoint?) {
    let scale = CGFloat(ctx.scale), v = progress.value
    let blue = DialStyle.focus, orange = DisplayColor.oklch(0.72, 0.17, 55)
    ctx.addRect(rect, radiusPt: 12, fill: Theme.white, border: DialStyle.border, borderWidthPt: 1)
    _ = ctx.drawText(label, xPt: Float(rect.minX + 14), yPt: DialStyle.top(centringCapsOn: rect.minY + 18, size: 12, scale: scale),
                     role: .systemMedium, sizePt: 12, color: DialStyle.textSecondary)
    let laneH = (rect.height - 36) / 4
    for (i, name) in ["Move", "Scale", "Fade", "Colour"].enumerated() {
      let lane = CGRect(x: rect.minX + 14, y: rect.minY + 32 + laneH * CGFloat(i), width: rect.width - 28, height: laneH)
      _ = ctx.drawText(name, xPt: Float(lane.minX), yPt: DialStyle.top(centringCapsOn: lane.midY, size: 11, scale: scale),
                       role: .systemMedium, sizePt: 11, color: DialStyle.textTertiary)
      let body = CGRect(x: lane.minX + 56, y: lane.minY + 4, width: lane.width - 56, height: lane.height - 8)
      let side = min(body.height, 32)
      let box = CGRect(x: body.midX - side / 2, y: body.midY - side / 2, width: side, height: side)
      // Overshoot stays inside the card.
      ctx.withClip(rect.insetBy(dx: 1, dy: 1)) {
        switch i {
        case 0:
          ctx.addRect(CGRect(x: body.minX, y: body.midY - 1, width: body.width, height: 2), radiusPt: 1, fill: DialStyle.surface)
          ctx.addDot(CGPoint(x: body.minX + 10 + (body.width - 20) * CGFloat(v), y: body.midY), radiusPt: 10, color: Theme.ink)
        case 1:
          ctx.withScale(Float(max(0, 0.35 + 0.65 * v)), pivotPt: CGPoint(x: box.midX, y: box.midY)) {
            ctx.addRect(box, radiusPt: 8, fill: Theme.ink)
          }
        case 2:
          ctx.addRect(box.offsetBy(dx: 0, dy: CGFloat(1 - v) * 8), radiusPt: 8, fill: Theme.ink, opacity: Float(max(0, min(1, v))))
        default:
          ctx.addRect(box, radiusPt: 8, fill: Theme.mix(blue, orange, Float(max(0, min(1, v)))))
        }
      }
    }
  }
}

/// The same transition across a list, each a little after the one before.
@MainActor
final class StaggerPiece: DrawnPiece {
  static let count = 12
  let info = StoryInfo(id: "staggerPiece", name: "Stagger", tier: .system, description: "A list.")
  private var bars = Array(repeating: MotionValue(0), count: StaggerPiece.count)
  let size = CGSize(width: 320, height: 140)

  func play(_ spec: MotionSpec, forward: Bool, delays: [Double]) {
    for j in bars.indices {
      var s = spec
      s.playback.delayMs += delays[j]
      bars[j].animate(to: forward ? 1 : 0, spec: s)
    }
  }

  func advance(dtMs: Double) -> Bool {
    var moving = false
    for j in bars.indices { moving = bars[j].advance(dtMs: dtMs) || moving }
    return moving
  }

  func draw(_ ctx: RenderContext, in rect: CGRect, pointer: CGPoint?) {
    ctx.addRect(rect, radiusPt: 12, fill: Theme.white, border: DialStyle.border, borderWidthPt: 1)
    let body = rect.insetBy(dx: 16, dy: 16)
    let step = body.width / CGFloat(bars.count), w: CGFloat = 10
    ctx.withClip(rect.insetBy(dx: 1, dy: 1)) {
      for (j, bar) in bars.enumerated() {
        let h = max(4, body.height * CGFloat(0.15 + 0.85 * bar.value))
        ctx.addRect(CGRect(x: body.minX + step * (CGFloat(j) + 0.5) - w / 2, y: body.maxY - h, width: w, height: h),
                    radiusPt: 5, fill: Theme.ink)
      }
    }
  }
}
