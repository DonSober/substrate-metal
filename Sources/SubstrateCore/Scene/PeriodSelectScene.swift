import CoreGraphics
import ZeroKitCore

/// Draws the period select (`playground/glass-select.tsx`) from its motion.
///
/// Two glass surfaces throughout: the shell is a house, the trigger's face and the highlighted row
/// a pill on it (`GlassPreset`), in the same materials closed, moving and open. At rest (closed,
/// nothing moving) it is the period bar's trigger group. Open, or on its way, it floats over the
/// page with a shadow under it, the rows clipped to it and drawn on `.overlay` so the glass doesn't
/// cover them. With web buttons the closed surfaces are the bar's own tray and pill.
@MainActor
struct PeriodSelectScene {
  /// The trigger group at rest: the bar's left end, as wide as the bar's (springing) trigger width.
  let origin: CGRect
  /// The closed pill's width (`PeriodBarWidths.triggerPill`).
  let closedPill: CGFloat
  let motion: PeriodSelectMotion
  let appearance: Appearance
  var controls: PageControls?

  private typealias M = PeriodSelectMetrics
  private typealias B = PeriodBarMetrics

  /// The shell, where it is this frame.
  var shell: CGRect {
    let width = origin.width + (M.openWidth - origin.width) * motion.widen
    return CGRect(x: origin.minX, y: origin.minY + motion.shellOffsetY, width: width, height: motion.shellHeightPt)
  }

  private func row(_ index: Int, in shell: CGRect) -> CGRect {
    CGRect(x: shell.minX + B.inset,
           y: shell.minY + B.inset + motion.stripOffsetY + M.rowStep * CGFloat(index) + motion.drift(index),
           width: shell.width - 2 * B.inset, height: M.rowHeight)
  }

  /// The open list's row under `point`.
  func kind(at point: CGPoint) -> PeriodKind? {
    guard motion.isOpen else { return nil }
    let shell = self.shell
    guard shell.contains(point) else { return nil }
    return PeriodKind.allCases.enumerated().first { index, _ in
      row(index, in: shell).insetBy(dx: 0, dy: -M.rowGap / 2).contains(point)
    }?.element
  }

  private func pill(in shell: CGRect) -> CGRect {
    let open = M.openWidth - 2 * B.inset
    return CGRect(x: shell.minX + B.inset, y: shell.minY + B.inset + motion.pillOffsetY,
                  width: closedPill + (open - closedPill) * motion.widen, height: M.rowHeight)
  }

  /// The caret/check slot: the trigger's trailing 26 pt closed, the selected row's open.
  private func iconSlot(in shell: CGRect) -> CGRect {
    let closedX = origin.width - B.inset - B.chevronWidth
    let openX = M.openWidth - B.inset - M.rowPaddingRight - B.chevronWidth
    return CGRect(x: shell.minX + closedX + (openX - closedX) * motion.widen,
                  y: shell.minY + B.inset + motion.iconOffsetY + (M.rowHeight - B.chevronWidth) / 2, width: B.chevronWidth, height: B.chevronWidth)
  }

  /// The trigger's ink at half opacity over the canvas, made opaque: the stroke's segments
  /// overlap at the join, and a translucent colour would darken there.
  private static var iconInk: SIMD4<Float> { Theme.mix(Theme.canvas, Theme.ink, Theme.labelInk.w * 0.5) }

  private func drawIcon(_ ctx: RenderContext, in slot: CGRect, layer: RenderLayer) {
    let t = motion.iconProgress
    let box = CGPoint(x: slot.midX - M.iconBox.width / 2, y: slot.midY - M.iconBox.height / 2)
    let points = zip(M.caret, M.check).map { caret, check in
      CGPoint(x: box.x + caret.x + (check.x - caret.x) * t, y: box.y + caret.y + (check.y - caret.y) * t)
    }
    ctx.addPolyline(points, widthPt: M.iconStroke, color: Self.iconInk, layer: layer)
  }

  private func drawLabel(_ ctx: RenderContext, _ index: Int, in row: CGRect, layer: RenderLayer) {
    let opacity = motion.opacity(index)
    guard opacity > 0.002 else { return }
    let color = Theme.mix(AppTokens.Inks.periodRow.color, Theme.ink, motion.ink(index))
    Chrome.label(ctx, PeriodKind.allCases[index].title, x: row.minX + B.triggerPillPadding + B.triggerTextPadding,
                 in: row, color: color, opacity: opacity, layer: layer)
  }

  /// Closed and still: the bar's trigger group.
  func drawAtRest(in ctx: RenderContext) {
    let shell = self.shell
    let layer: RenderLayer
    switch appearance.buttons {
    case .glass:
      Chrome.glass(ctx, shell, style: GlassSurface.periodPanel.style)
      layer = Chrome.glassFaces(ctx, [pill(in: shell)], surface: .periodPill, onHouse: true)
    case .web:
      Chrome.tray(ctx, shell)
      layer = Chrome.buttonFace(ctx, pill(in: shell), surface: .web, glass: .periodPill)
    }
    drawLabel(ctx, motion.selected, in: row(motion.selected, in: shell), layer: layer)
    drawIcon(ctx, in: iconSlot(in: shell), layer: layer)
    registerControls(ctx, shell)
  }

  /// Open or moving: over the page, held to `clip`.
  func drawFloating(in ctx: RenderContext, clip: CGRect) {
    let shell = self.shell
    let open = Float(max(0, min(1, motion.widen)))
    ctx.withClip(clip) {
      // A layer above the bar's glass, as menus are: a layer draws its text over all its glass, so
      // the dates under the list would otherwise show through it.
      let glass = MenuScene.glass
      // Opening morphs the closed panel's preset into the open one's, shadows and all.
      switch appearance.buttons {
      case .glass:
        Chrome.glass(ctx, shell, style: .mix(GlassSurface.periodPanel.style, GlassSurface.periodList.style, open),
                     layer: glass)
      case .web:
        Chrome.glass(ctx, shell, style: GlassSurface.periodList.style, opacity: open, layer: glass)
        Chrome.tray(ctx, shell, layer: .overlay)
      }
      ctx.withClip(shell) {
        let pill = pill(in: shell)
        switch appearance.buttons {
        case .glass:
          Chrome.glassFaces(ctx, [pill], surface: .periodPill, onHouse: true, layer: glass)
        case .web:
          Chrome.pill(ctx, pill, layer: .overlay)
        }
        for index in 0..<motion.count {
          drawLabel(ctx, index, in: row(index, in: shell), layer: .overlay)
        }
        drawIcon(ctx, in: iconSlot(in: shell), layer: .overlay)
      }
      registerControls(ctx, shell)
    }
  }

  /// Above the bar, the heat map and the toolbar's regions.
  static let zOrder = 10

  /// The select's trigger and, while it's open, its rows. Without `controls` it's only drawn.
  private func registerControls(_ ctx: RenderContext, _ shell: CGRect) {
    guard let controls else { return }
    let rows = PeriodKind.allCases.enumerated().map { index, kind in
      (kind, row(index, in: shell).insetBy(dx: 0, dy: -M.rowGap / 2))
    }
    controls.periodSelect(ctx, trigger: CGRect(origin: origin.origin, size: CGSize(width: origin.width, height: B.height)),
                          shell: shell, rows: rows, open: motion.isOpen, z: Self.zOrder)
  }
}
