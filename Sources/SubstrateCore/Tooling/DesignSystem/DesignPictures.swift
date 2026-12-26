import CoreGraphics
import Foundation
import ZeroKitComponents
import ZeroKitCore
import ZeroKitMotion
import ZeroKitStyle

/// A CSS timing curve, drawn and moved by.
struct DesignCurve: Sendable {
  var x1, y1, x2, y2: Double

  static let ease = DesignCurve(x1: 0.22, y1: 1, x2: 0.36, y2: 1), spring = DesignCurve(x1: 0.34, y1: 1.56, x2: 0.64, y2: 1)
  static let moves = ease.timing, pops = spring.timing

  /// How far along something that moves by it is.
  var timing: @Sendable (Double) -> Double { motionCubicBezier(x1, y1, x2, y2) }

  /// Along the curve, from 0,0 to 1,1.
  func point(_ t: Double) -> CGPoint {
    let a = 3 * t * (1 - t) * (1 - t), b = 3 * t * t * (1 - t), c = t * t * t
    return CGPoint(x: a * x1 + b * x2 + c, y: a * y1 + b * y2 + c)
  }
}

extension Kit {
  static func hugeicon(_ name: String, _ size: CGFloat) -> Symbol { Symbol(Icon.symbolPrefix + "Huge" + name, size: size) }

  /// The 40 by 40 picture at the start of a row.
  func picture(_ preview: DesignPreview, id: String) -> KitBox {
    stack(DesignLook.picture) {
      switch preview {
      case .swatch(let paint):
        stack(DesignLook.shape(32, 32, 8) { $0.fill = DesignLook.lifted }) { stack(DesignLook.shape(32, 32, 8) { $0.fill = paint; $0.border = DesignLook.edge }) }
      case .edge(let paint): stack(DesignLook.shape(32, 32, 8) { $0.fill = DesignLook.lifted; $0.border = paint.opacity(0.5) })
      case .ink(let paint, let ground):
        stack(DesignLook.shape(32, 32, 8) { $0.fill = ground ?? DesignLook.lifted; $0.border = DesignLook.edge }) {
          label("Aa", TextStyle(.medium, 14), ink: paint)
        }
      case .sample(let words, let isMono): label(words, isMono ? TextStyle(.mono, 17) : TextStyle(.medium, 22), ink: DesignLook.ink, height: 40)
      case .corner(let radius): stack(DesignLook.cornerCut) { stack(DesignLook.corner(radius)).anchored(x: 0, y: 0) }
      case .card(let shadows):
        stack(DesignLook.shape(30, 24, 7) {
          $0.fill = DesignLook.lifted; $0.border = DesignLook.edge; $0.borderWidth = DesignLook.edgeWidth; $0.shadows = shadows
        })
      case .gap(let width): stack(DesignLook.bar.with { $0.width = Size(width); $0.height = 20 })
      case .height(let height):
        stack(DesignLook.shape(30, Size(height), 5) { $0.fill = DesignLook.surface; $0.border = DesignLook.edge; $0.shadows = DesignLook.cardShadow })
      case .touch: stack(DesignLook.shape(26, 26, .round) { $0.fill = Paint(0xededed, 0.08) })
      case .curve(let curve): graph(curve, size: 32, line: 2)
      case .duration(let seconds): runner(id, seconds)
      case .pattern(let pattern): stack(DesignLook.well) { moving(id, pattern) }
      case .icon(let name, let size, let ink): icon(Kit.hugeicon(name, size), ink: ink)
      case .agent(let agent): mark(id, agent)
      case .ring(let isInside): stack(isInside ? DesignLook.ringInside : DesignLook.ring)
      case .field(let edge): stack(DesignLook.shape(34, 22, 6) { $0.fill = DesignLook.surface; $0.border = edge.opacity(0.5) })
      case .layer(let lit): column { for i in 0..<5 { stack(i == lit ? DesignLook.layerLit : DesignLook.layer) } }
      }
    }
  }

  // MARK: What a style can't draw

  /// A timing curve on its two axes.
  func graph(_ curve: DesignCurve, size: CGFloat, line: CGFloat) -> KitBox {
    box(CGSize(width: size, height: size)) { ctx, frame in
      let area = frame.insetBy(dx: size / 16, dy: size / 16), axis = line * 0.75, faint = DesignLook.line.color(ctx)
      ctx.addRect(CGRect(x: area.minX - axis / 2, y: area.minY, width: axis, height: area.height), fill: faint)
      ctx.addRect(CGRect(x: area.minX, y: area.maxY - axis / 2, width: area.width, height: axis), fill: faint)
      let points = (0...32).map { step in
        let at = curve.point(Double(step) / 32)
        return CGPoint(x: area.minX + at.x * area.width, y: area.maxY - at.y * area.height)
      }
      ctx.addPolyline(points, widthPt: Float(line), color: DesignLook.ink.color(ctx))
    }
  }

  /// Whether the row it's in is pointed at, or has the keyboard's focus.
  private var isRowLit: Bool { around.state.hover > 0 || around.state.focus > 0 }

  /// A dot that crosses its track in `seconds`.
  private func runner(_ id: String, _ seconds: Double) -> KitBox {
    box(CGSize(width: 32, height: 4)) { [self] ctx, frame in
      ctx.addRect(frame, radiusPt: 2, fill: DesignLook.line.color(ctx))
      let come = progress(id, plays: isRowLit, over: seconds), x = isRowLit ? DesignCurve.moves(come) * (frame.width - 4) : 0
      ctx.addDot(CGPoint(x: frame.minX + 2 + x, y: frame.midY), radiusPt: 2, color: DesignLook.ink.color(ctx))
    }
  }

  private func moving(_ id: String, _ pattern: DesignPattern) -> KitBox {
    switch pattern {
    case .twinkle: return mark(id, .still, plays: true)
    case .sheen:
      return box(CGSize(width: 24, height: 8)) { [self] ctx, frame in
        let come = progress(id, plays: isRowLit, over: 1.4, repeats: true), ground = DesignLook.line.color(ctx)
        ctx.addRect(frame, radiusPt: 3, fill: ground)
        guard come < 1 else { return }
        let light = SIMD4<Float>(1, 1, 1, 0.22), none = SIMD4<Float>(1, 1, 1, 0), x = frame.minX - 12 + come * (frame.width + 12)
        ctx.withClip(frame) {
          ctx.addRect(CGRect(x: x, y: frame.minY, width: 6, height: frame.height), fill: none, fillBottom: light, gradientAxis: 1)
          ctx.addRect(CGRect(x: x + 6, y: frame.minY, width: 6, height: frame.height), fill: light, fillBottom: none, gradientAxis: 1)
        }
      }
    case .rise, .pop, .glide, .fade:
      return box(CGSize(width: 14, height: 14)) { [self] ctx, frame in
        let come = progress(id, plays: isRowLit, over: pattern == .glide ? 0.64 : pattern == .pop ? 0.32 : 0.22)
        var frame = frame, opacity = 1.0
        switch pattern {
        case .rise:
          opacity = DesignCurve.moves(come)
          frame.origin.y += 4 * (1 - opacity)
        case .pop:
          let from = DesignPattern.popScale, inset = 7 * (1 - (from + (1 - from) * DesignCurve.pops(come)))
          frame = frame.insetBy(dx: inset, dy: inset)
        case .glide:
          // There, and back.
          frame.origin.x += 7 * (come < 0.5 ? DesignCurve.moves(come * 2) : 1 - DesignCurve.moves(come * 2 - 1))
        default: opacity = 0.3 + 0.7 * come
        }
        ctx.addRect(frame, radiusPt: 4, fill: DesignLook.ink.color(ctx), opacity: Float(opacity))
      }
    }
  }

  /// An agent's nine dots. One that's working twinkles for as long as it's on screen.
  func mark(_ id: String, _ agent: DesignAgent, plays: Bool = false) -> KitBox {
    box(CGSize(width: 16, height: 16)) { [self] ctx, frame in
      let isSeen = ctx.scopedClipPt?.intersects(frame) ?? true, twinkles = agent == .working ? isSeen : plays && isRowLit
      let come = progress(id, plays: twinkles, over: 1.2, repeats: true), color = (agent == .person ? DesignLook.ink : DesignLook.agent).color(ctx)
      let still: [Float] = [1, 0, 1, 0, 1, 0, 1, 1, 1]
      for i in 0..<9 {
        let x = i % 3, y = i / 3
        // From 1 down to the faintest and back.
        let low = DesignPattern.twinkleLow, wave = Float((1 + low) / 2 + (1 - low) / 2 * cos(2 * .pi * (come - 0.13 * Double(x + y))))
        let opacity: Float = agent == .person ? 1 : twinkles || agent == .working ? wave : still[i]
        ctx.addDot(CGPoint(x: frame.minX + 3.5 + CGFloat(x) * 4.5, y: frame.minY + 3.5 + CGFloat(y) * 4.5), radiusPt: 1.5, color: color, opacity: opacity)
      }
    }
  }
}
