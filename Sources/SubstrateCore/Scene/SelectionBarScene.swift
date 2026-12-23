import CoreGraphics
import ZeroKitCore

/// The selection bar (`selection-bar.tsx`). With glass buttons (the default) the bar is a glass
/// house and its buttons are pills on it; with `--buttons web` it is the web's
/// translucent white pill. Either way it draws above everything on the page, scaled from its
/// bottom centre as it comes and goes.
@MainActor
struct SelectionBarScene {
  typealias M = SelectionBarLayout

  let layout: SelectionBarLayout
  let count: Int
  let opacity: Float
  let offsetY: CGFloat
  let scale: CGFloat
  let hover: HoverFades
  let appearance: Appearance
  /// Only the buttons and count, on the ⌘ Actions palette's house as it grows out of the bar's.
  var isOnPalette = false
  var controls: PageControls?

  private static let layer: RenderLayer = .overlay

  /// `--edge-from` (at the bottom) and `--edge-to` (at the top): the bar's and the buttons'
  /// hairline gradients, black and a light grey at 20%.
  private static let edgeBottom = SIMD4<Float>(0, 0, 0, 0.2)
  private static let barEdgeTop = SIMD4<Float>(0.8009, 0.8009, 0.8009, 0.2)
  private static let buttonEdgeTop = SIMD4<Float>(0.7880, 0.7880, 0.7880, 0.2)

  func draw(in ctx: RenderContext) {
    guard opacity > 0.002 else { return }
    let bar = place(layout.bar)
    let radius = Float(bar.height / 2)
    switch appearance.buttons {
    case .glass where isOnPalette:
      Chrome.glassFaces(ctx, [layout.actions, layout.agent, layout.clear].map(place), onHouse: true, opacity: opacity,
                        layer: MenuScene.glass)
    case .web where isOnPalette: break
    case .glass:
      let shadow = Float(AppTokens.SelectionBar.shadow.value)
      if shadow > 0 {
        // The open period select's: outside the bar only, so the glass doesn't show it through.
        ctx.addSoftShadow(bar, radiusPt: radius, sigmaPt: 12, offsetYPt: 8, color: Theme.ink(shadow), opacity: opacity,
                          clipsToShape: true, layer: .cardOverlays)
      }
      Chrome.glassHouse(ctx, bar, radius: bar.height / 2, opacity: opacity)
      Chrome.glassFaces(ctx, [layout.actions, layout.agent, layout.clear].map(place), onHouse: true, opacity: opacity)
    case .web:
      ctx.addSoftShadow(bar, radiusPt: radius, sigmaPt: 2, offsetYPt: 3, color: SIMD4(0, 0, 0, 0.04), opacity: opacity,
                        clipsToShape: true, layer: Self.layer)
      ctx.addSoftShadow(bar, radiusPt: radius, sigmaPt: 0.5, offsetYPt: 1, color: SIMD4(0, 0, 0, 0.04), opacity: opacity,
                        clipsToShape: true, layer: Self.layer)
      // Brightening toward the bottom. (The web also blurs what's behind by 4 px; ZeroKit has no
      // backdrop blur yet.)
      ctx.addRect(bar, radiusPt: radius, fill: SIMD4(1, 1, 1, 0.6), fillBottom: SIMD4(1, 1, 1, 0.8), gradientAxis: 0,
                  opacity: opacity, layer: Self.layer)
      edge(ctx, bar, top: Self.barEdgeTop)
    }
    if !isOnPalette { ctx.registerHit(HitRegion(id: HitID.selectionBar, rectPt: bar, role: .group, label: "Selection")) }

    let text = M.countText(count)
    drawText(ctx, text, M.count, x: layout.countX, color: Theme.secondaryInk)

    button(ctx, layout.actions, id: HitID.selectionActions, label: "Actions")
    let key = "⌘"
    let keyWidth = ctx.atlas.measureWidth(text: key, role: .medium, sizePt: M.keySize * scale, features: .init()) / scale
    let labelWidth = M.label.width("Actions", ctx.atlas)
    var x = layout.actions.midX - (keyWidth + M.keyGap + labelWidth) / 2
    // A 14 pt line box in the system font (ascent 0.952, descent 0.238 em) puts the baseline
    // 5 pt below the button's middle; `drawText` takes the top of a Geist line above it.
    let keyBaseline = place(CGRect(x: x, y: layout.actions.midY + M.keyBaseline, width: 0, height: 0)).origin
    ctx.drawText(key, xPt: Float(keyBaseline.x), yPt: Float(keyBaseline.y - M.keySize * scale * TextStyle.ascent),
                 role: .medium, sizePt: M.keySize * scale, color: Theme.labelInk, opacity: opacity, layer: Self.layer)
    x += keyWidth + M.keyGap
    drawText(ctx, "Actions", M.label, x: x, color: Theme.labelInk)

    button(ctx, layout.agent, id: HitID.selectionAgent, label: "Ask the agent")
    ctx.draw(.agent, center: center(layout.agent), color: Theme.labelInk, opacity: opacity, layer: Self.layer)
    button(ctx, layout.clear, id: HitID.selectionClear, label: "Clear selection")
    ctx.draw(.closeSmall, center: center(layout.clear), color: Theme.labelInk, opacity: opacity, layer: Self.layer)
  }

  // MARK: Parts

  /// `.selection-bar-button`: brightening toward the bottom inside its own edge, with a faint
  /// shadow, and a white wash fading in on hover (`::before`, 120 ms).
  private func button(_ ctx: RenderContext, _ rest: CGRect, id: String, label: String) {
    let rect = place(rest)
    let radius = Float(rect.height / 2)
    if appearance.buttons == .web {
      ctx.addSoftShadow(rect, radiusPt: radius, sigmaPt: 0.5, offsetYPt: 1, color: SIMD4(0, 0, 0, 0.02),
                        opacity: opacity, clipsToShape: true, layer: Self.layer)
      ctx.addSoftShadow(rect, radiusPt: radius, sigmaPt: 2, offsetYPt: 3, offsetXPt: 1, color: Theme.ink(0.02),
                        opacity: opacity, clipsToShape: true, layer: Self.layer)
      ctx.addRect(rect, radiusPt: radius, fill: SIMD4(1, 1, 1, 0.4), fillBottom: SIMD4(1, 1, 1, 0.6), gradientAxis: 0,
                  opacity: opacity, layer: Self.layer)
      edge(ctx, rect, top: Self.buttonEdgeTop)
    }
    let wash = hover.progress(id)
    if wash > 0 {
      ctx.addRect(rect, radiusPt: radius, fill: SIMD4(1, 1, 1, 0.4), opacity: opacity * wash, layer: Self.layer)
      let ink = Float(AppTokens.SelectionBar.hoverInk.value)
      if ink > 0 {
        ctx.addRect(rect, radiusPt: radius, fill: Theme.ink(ink), opacity: opacity * wash, layer: Self.layer)
      }
    }
    if !isOnPalette { Chrome.button(ctx, controls, id: id, rect: rect, label: label) }
  }

  /// A one-device-pixel hairline running from `--edge-to` at the top to `--edge-from` at the
  /// bottom. ZeroKit's borders take one colour, so the ring is drawn in horizontal bands.
  private func edge(_ ctx: RenderContext, _ rect: CGRect, top: SIMD4<Float>) {
    let bands = 8
    let band = rect.height / CGFloat(bands)
    for i in 0..<bands {
      let t = (Float(i) + 0.5) / Float(bands)
      let color = top + (Self.edgeBottom - top) * t
      let clip = CGRect(x: rect.minX - 1, y: rect.minY + CGFloat(i) * band, width: rect.width + 2, height: band)
      ctx.addRect(rect, radiusPt: Float(rect.height / 2), fill: .zero, border: color, borderWidthPt: Theme.hairlineWidth,
                  opacity: opacity, clipPt: clip, layer: Self.layer)
    }
  }

  /// Text whose capitals sit on the bar's middle, as its cap-trimmed line boxes put them.
  private func drawText(_ ctx: RenderContext, _ string: String, _ style: TextStyle, x: CGFloat, color: SIMD4<Float>) {
    let origin = place(CGRect(x: x, y: layout.bar.midY, width: 0, height: 0)).origin
    let size = style.size * scale
    let scaled = TextStyle(style.role, size, tracking: style.features.trackingPt * scale,
                           tabular: style.features.tabularFigures)
    ctx.drawText(string, xPt: Float(origin.x), yPt: Float(scaled.top(centringCapsOn: origin.y, scale: CGFloat(ctx.scale))),
                 role: style.role, sizePt: size, color: color, opacity: opacity, layer: Self.layer,
                 features: scaled.features)
  }

  private func center(_ rest: CGRect) -> CGPoint {
    let rect = place(rest)
    return CGPoint(x: rect.midX, y: rect.midY)
  }

  /// A rest rect moved and scaled about the bar's bottom centre (`transform-origin: 50% 100%`).
  private func place(_ rect: CGRect) -> CGRect {
    guard scale != 1 || offsetY != 0 else { return rect }
    let ox = layout.bar.midX
    let oy = layout.bar.maxY
    return CGRect(x: ox + (rect.minX - ox) * scale, y: oy + (rect.minY - oy) * scale + offsetY,
                  width: rect.width * scale, height: rect.height * scale)
  }
}
