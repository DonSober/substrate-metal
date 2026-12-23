import CoreGraphics
import Foundation

extension RenderContext {
  /// A stroked open path through `points`, `widthPt` wide, with round caps and joins: each segment
  /// is a capsule turned onto its direction (`withRigidBody`), so neighbours overlap in a round
  /// join. Use an opaque colour: a translucent one darkens where segments overlap.
  ///
  /// A turned rect can't carry a clip rect (the shader clips in screen space before the turn), so
  /// the line is clipped as geometry instead: each segment is cut to `clipPt` (or the scoped clip
  /// from `withClip`), inset by half the width so its round cap stays inside.
  public func addPolyline(
    _ points: [CGPoint], widthPt: Float, color: SIMD4<Float>, opacity: Float = 1, clipPt: CGRect? = nil,
    layer: RenderLayer = .baseChrome
  ) {
    guard points.count > 1, opacity > 0.002 else { return }
    let w = CGFloat(widthPt)
    let clip: CGRect? = switch (clipPt, scopedClipPt) {
    case let (a?, b?): a.intersection(b).insetBy(dx: w / 2, dy: w / 2)
    case let (a?, nil), let (nil, a?): a.insetBy(dx: w / 2, dy: w / 2)
    case (nil, nil): nil
    }
    if let clip, clip.isNull || clip.width <= 0 || clip.height <= 0 { return }
    for i in 1..<points.count {
      var a = points[i - 1], b = points[i]
      if let clip {
        guard let cut = Self.clipSegment(a, b, to: clip) else { continue }
        (a, b) = cut
      }
      let dx = b.x - a.x, dy = b.y - a.y
      let length = hypot(dx, dy)
      guard length > 0.01 else { continue }
      let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
      let capsule = CGRect(x: mid.x - (length + w) / 2, y: mid.y - w / 2, width: length + w, height: w)
      withRigidBody(offsetPt: .zero, pivotPt: mid, angleRad: Float(atan2(dy, dx))) {
        addRect(capsule, radiusPt: widthPt / 2, fill: color, opacity: opacity, layer: layer)
      }
    }
  }

  /// Liang–Barsky: the part of segment `a`–`b` inside `rect`, or nil.
  static func clipSegment(_ a: CGPoint, _ b: CGPoint, to rect: CGRect) -> (CGPoint, CGPoint)? {
    let dx = b.x - a.x, dy = b.y - a.y
    var t0: CGFloat = 0, t1: CGFloat = 1
    for (p, q) in [(-dx, a.x - rect.minX), (dx, rect.maxX - a.x), (-dy, a.y - rect.minY), (dy, rect.maxY - a.y)] {
      if p == 0 {
        if q < 0 { return nil }
      } else {
        let r = q / p
        if p < 0 { if r > t1 { return nil }; t0 = max(t0, r) } else { if r < t0 { return nil }; t1 = min(t1, r) }
      }
    }
    return (CGPoint(x: a.x + dx * t0, y: a.y + dy * t0), CGPoint(x: a.x + dx * t1, y: a.y + dy * t1))
  }

  /// A filled circle.
  public func addDot(_ center: CGPoint, radiusPt: CGFloat, color: SIMD4<Float>, border: SIMD4<Float> = .zero,
                     borderWidthPt: Float = 0, opacity: Float = 1, layer: RenderLayer = .baseChrome) {
    addRect(CGRect(x: center.x - radiusPt, y: center.y - radiusPt, width: radiusPt * 2, height: radiusPt * 2),
            radiusPt: Float(radiusPt), fill: color, border: border, borderWidthPt: borderWidthPt, opacity: opacity, layer: layer)
  }
}
