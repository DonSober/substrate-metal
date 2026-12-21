import CoreGraphics
import Foundation
import ZeroKitCore

/// One tunable Liquid Glass object in the lab.
struct GlassSpec: Equatable, Sendable {
  var width: CGFloat
  var height: CGFloat
  var radius: CGFloat
  var tint: SIMD4<Float>
  var border: SIMD4<Float>
  var borderWidth: Float
  var strength: Float
  var opacity: Float
  var isNested: Bool

  static let defaults: [GlassSpec] = [
    GlassSpec(width: 240, height: 120, radius: 24, tint: SIMD4(1, 1, 1, 0.10), border: SIMD4(0, 0, 0, 0.16),
              borderWidth: 0.5, strength: 1, opacity: 1, isNested: false),
    GlassSpec(width: 240, height: 48, radius: 24, tint: SIMD4(1, 1, 1, 0.18), border: SIMD4(0, 0, 0, 0.16),
              borderWidth: 0.5, strength: 1, opacity: 1, isNested: false),
    GlassSpec(width: 240, height: 120, radius: 28, tint: SIMD4(1, 1, 1, 0.04), border: SIMD4(0, 0, 0, 0.20),
              borderWidth: 0.75, strength: 1.25, opacity: 1, isNested: true),
    GlassSpec(width: 200, height: 90, radius: 18, tint: SIMD4(1, 1, 1, 0.22), border: SIMD4(0, 0, 0, 0.16),
              borderWidth: 1.0, strength: 0.75, opacity: 0.9, isNested: false),
  ]
}

/// The properties a lab slider can tune.
enum GlassProperty: String, CaseIterable {
  case tint, border, borderWidth, strength, opacity, radius

  var label: String {
    switch self {
    case .tint: return "Tint"
    case .border: return "Border"
    case .borderWidth: return "Border width"
    case .strength: return "Strength"
    case .opacity: return "Opacity"
    case .radius: return "Radius"
    }
  }

  var range: ClosedRange<Float> {
    switch self {
    case .tint, .border, .opacity: return 0...1
    case .borderWidth: return 0...2.5
    case .strength: return 0...1.5
    case .radius: return 0...24
    }
  }

  func value(in spec: GlassSpec) -> Float {
    switch self {
    case .tint: return spec.tint.w
    case .border: return spec.border.w
    case .borderWidth: return spec.borderWidth
    case .strength: return spec.strength
    case .opacity: return spec.opacity
    case .radius: return Float(spec.radius)
    }
  }

  func normalized(in spec: GlassSpec) -> Float {
    let r = range
    let span = r.upperBound - r.lowerBound
    guard span > 0 else { return 0 }
    return max(0, min(1, (value(in: spec) - r.lowerBound) / span))
  }

  func set(normalized t: Float, in spec: inout GlassSpec) {
    let t = max(0, min(1, t))
    let r = range
    let v = r.lowerBound + (r.upperBound - r.lowerBound) * t
    switch self {
    case .tint: spec.tint.w = v
    case .border: spec.border.w = v
    case .borderWidth: spec.borderWidth = v
    case .strength: spec.strength = v
    case .opacity: spec.opacity = v
    case .radius: spec.radius = CGFloat(min(v, Float(min(spec.width, spec.height) / 2)))
    }
  }
}

struct GlassSliderKey: Hashable {
  let card: Int
  let property: GlassProperty
}

struct GlassLabLayout {
  let cells: [CGRect]
  let previews: [CGRect]
  let sliders: [GlassSliderKey: CGRect]
}

/// The Liquid Glass lab: a grid of glass objects over a busy backdrop, each with sliders for its
/// material properties. Opened from the second rail item (`.inbox`).
@MainActor
final class GlassLab {
  private(set) var specs: [GlassSpec] = GlassSpec.defaults
  private(set) var dragging: GlassSliderKey?

  func draw(in ctx: RenderContext, panel: CGRect) {
    let layout = place(in: panel)
    drawBackdrop(ctx, in: panel)
    let scale = CGFloat(ctx.scale)
    let titleStyle = TextStyle(.semibold, 13)
    let labelStyle = TextStyle(.medium, 11)
    let valueStyle = TextStyle(.mono, 11)

    for (i, spec) in specs.enumerated() {
      let cell = layout.cells[i]
      let previewArea = layout.previews[i]
      let fit = min(1, previewArea.width / spec.width, previewArea.height / spec.height)
      let w = spec.width * fit
      let h = spec.height * fit
      let rect = CGRect(x: (previewArea.midX - w / 2).rounded(), y: (previewArea.midY - h / 2).rounded(),
                        width: w, height: h)
      ctx.drawText("Glass \(i + 1)", xPt: Float(cell.minX),
                   yPt: Float(titleStyle.top(centringCapsOn: cell.minY + 8, scale: scale)),
                   role: .semibold, sizePt: 13, color: Theme.ink(0.8), layer: .baseChrome)
      // Cues inside the preview area only, so sliders below stay on the plain checker.
      ctx.addRect(CGRect(x: previewArea.minX + previewArea.width * 0.18, y: previewArea.minY + previewArea.height * 0.15,
                         width: previewArea.width * 0.30, height: previewArea.height * 0.70),
                  radiusPt: 12, fill: Theme.ink(0.82), layer: .baseChrome)
      ctx.addRect(CGRect(x: previewArea.minX + previewArea.width * 0.58, y: previewArea.minY + previewArea.height * 0.35,
                         width: previewArea.width * 0.26, height: previewArea.height * 0.50),
                  radiusPt: 12, fill: Theme.white, layer: .baseChrome)
      ctx.addLiquidGlass(rect, radiusPt: Float(spec.radius * fit), tint: spec.tint, border: spec.border,
                         borderWidthPt: spec.borderWidth, strength: spec.strength, opacity: spec.opacity,
                         isNested: spec.isNested, layer: .glassChrome)

      for property in GlassProperty.allCases {
        let key = GlassSliderKey(card: i, property: property)
        guard let slider = layout.sliders[key] else { continue }
        let midY = slider.midY
        ctx.drawText(property.label, xPt: Float(cell.minX),
                     yPt: Float(labelStyle.top(centringCapsOn: midY, scale: scale)),
                     role: .medium, sizePt: 11, color: Theme.ink(0.8), layer: .baseChrome)
        let valueText = String(format: "%.2f", property.value(in: spec))
        let valueWidth = ctx.atlas.measureWidth(text: valueText, role: .mono, sizePt: 11)
        ctx.drawText(valueText, xPt: Float(cell.maxX - valueWidth),
                     yPt: Float(valueStyle.top(centringCapsOn: midY, scale: scale)),
                     role: .mono, sizePt: 11, color: Theme.ink(0.6), layer: .baseChrome)
        ctx.macSlider(id: "lab.\(i).\(property.rawValue)", rect: slider,
                      value: property.normalized(in: spec), label: "\(property.label) glass \(i + 1)",
                      isDragging: dragging == key, layer: .baseChrome)
      }
    }
  }

  private func drawBackdrop(_ ctx: RenderContext, in panel: CGRect) {
    let cell: CGFloat = 26
    let cols = Int(ceil(panel.width / cell))
    let rows = Int(ceil(panel.height / cell))
    ctx.withClip(panel) {
      for r in 0..<rows {
        for c in 0..<cols {
          let t = Double((c * 7 + r * 13) % 11) / 10
          let rect = CGRect(x: panel.minX + CGFloat(c) * cell, y: panel.minY + CGFloat(r) * cell,
                            width: cell, height: cell)
          ctx.addRect(rect, fill: HeatColors.fill(t), layer: .baseChrome)
        }
      }
    }
  }

  @discardableResult
  func place(in panel: CGRect) -> GlassLabLayout {
    Self.makeLayout(in: panel, count: specs.count)
  }

  private static func makeLayout(in panel: CGRect, count: Int) -> GlassLabLayout {
    let pad: CGFloat = 32
    let gap: CGFloat = 20
    let content = panel.insetBy(dx: pad, dy: pad)
    let cols = 2
    let rows = 2
    let cellW = max(160, (content.width - gap) / CGFloat(cols))
    let cellH = max(140, (content.height - gap) / CGFloat(rows))
    let sliderLabelW: CGFloat = 132
    let valueW: CGFloat = 44
    let rowH: CGFloat = 26
    let titleH: CGFloat = 20
    var cells: [CGRect] = []
    var previews: [CGRect] = []
    var sliders: [GlassSliderKey: CGRect] = [:]
    for i in 0..<count {
      let col = i % cols
      let row = i / cols
      let cell = CGRect(x: content.minX + CGFloat(col) * (cellW + gap),
                        y: content.minY + CGFloat(row) * (cellH + gap), width: cellW, height: cellH)
      cells.append(cell)
      let sliderAreaH = rowH * CGFloat(GlassProperty.allCases.count)
      let previewH = max(60, cell.height - titleH - sliderAreaH - 12)
      let preview = CGRect(x: cell.minX, y: cell.minY + titleH, width: cell.width, height: previewH)
      previews.append(preview)
      var y = preview.maxY + 6
      for property in GlassProperty.allCases {
        let sliderRect = CGRect(x: cell.minX + sliderLabelW, y: y,
                                width: max(40, cell.width - sliderLabelW - valueW - 8), height: 16)
        sliders[GlassSliderKey(card: i, property: property)] = sliderRect
        y += rowH
      }
    }
    return GlassLabLayout(cells: cells, previews: previews, sliders: sliders)
  }

  @discardableResult
  func pointerDown(at point: CGPoint, in panel: CGRect) -> Bool {
    let layout = place(in: panel)
    for (key, rect) in layout.sliders where rect.insetBy(dx: -6, dy: -8).contains(point) {
      dragging = key
      update(point, layout: layout)
      return true
    }
    return false
  }

  func pointerDragged(to point: CGPoint, in panel: CGRect) {
    guard dragging != nil else { return }
    update(point, layout: place(in: panel))
  }

  func pointerUp() {
    dragging = nil
  }

  private func update(_ point: CGPoint, layout: GlassLabLayout) {
    guard let key = dragging, let rect = layout.sliders[key] else { return }
    let travel = max(1, rect.width - 20)
    let t = Float(max(0, min(1, (point.x - rect.minX - 10) / travel)))
    key.property.set(normalized: t, in: &specs[key.card])
  }
}
