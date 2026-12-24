import CoreGraphics
import ZeroKitCore

/// Draws the selection bar (`selection-bar.tsx`) above everything on the page, scaled from its bottom
/// centre as it comes and goes.
@MainActor
struct SelectionBarScene {
  let layout: SelectionBarLayout
  let opacity: Float
  let offsetY: CGFloat
  let scale: CGFloat
  let appearance: Appearance
  /// Only the buttons and count, on the ⌘ Actions palette's house as it grows out of the bar's. They
  /// take no input there, and what hover they had fades.
  var isOnPalette = false
  var controls: PageControls?

  func draw(in ctx: RenderContext) {
    guard opacity > 0.002 else { return }
    let kind = layout.tray.kind, finish = appearance.buttons.finish, bar = moved(layout.bar)
    if !isOnPalette {
      kind.house(ctx, bar, finish, opacity: opacity, layer: .overlay)
      ctx.registerHit(HitRegion(id: HitID.selectionBar, rectPt: bar, role: .group, label: "Selection"))
    }
    let placed = layout.placed.map { item in
      var item = item
      item.frame = moved(item.frame)
      if isOnPalette { item.element.label = nil }
      return item
    }
    Tray.draw(ctx, placed, kind: kind, finish, opacity: opacity, scale: scale, glass: isOnPalette ? MenuScene.glass : .glassChrome,
              layer: .overlay, controls: controls)
  }

  /// A rest rect moved and scaled about the bar's bottom centre (`transform-origin: 50% 100%`).
  private func moved(_ rect: CGRect) -> CGRect {
    guard scale != 1 || offsetY != 0 else { return rect }
    let ox = layout.bar.midX, oy = layout.bar.maxY
    return CGRect(x: ox + (rect.minX - ox) * scale, y: oy + (rect.minY - oy) * scale + offsetY,
                  width: rect.width * scale, height: rect.height * scale)
  }
}
