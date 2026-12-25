import CoreGraphics
import ZeroKitCore
import ZeroKitUIAdapter

/// Draws the period select (`playground/glass-select.tsx`) from its motion.
///
/// Two glass surfaces throughout: the shell is a house, the trigger's face and the highlighted row
/// a pill on it (`GlassPreset`), in the same materials closed, moving and open. At rest (closed,
/// nothing moving) it is one of the period bar's trays. Open, or on its way, it floats over the
/// page with a shadow under it, the rows clipped to it and drawn on `.overlay` so the glass doesn't
/// cover them. With web buttons the closed surfaces are the bar's own tray and pill.
@MainActor
struct PeriodSelectScene {
  let motion: PeriodSelectMotion
  let appearance: Appearance
  var controls: PageControls?
  /// Closed: where its tray is, and the pill and the caret in it. The list opens out of these.
  private let origin: CGRect
  private let closedPill: CGRect
  private let closedCaret: CGRect

  private typealias M = PeriodSelectMetrics
  private typealias B = PeriodBarMetrics

  /// `width`: the unit's pill's, which the bar springs.
  init(at point: CGPoint, width: CGFloat, motion: PeriodSelectMotion, appearance: Appearance, controls: PageControls? = nil) {
    self.motion = motion
    self.appearance = appearance
    self.controls = controls
    let tray = Self.trigger(width: width)
    origin = CGRect(origin: point, size: tray.size)
    let placed = tray.place(in: origin)
    closedPill = placed.frame(HitID.periodTrigger)
    closedCaret = placed.last?.frame ?? .zero
  }

  /// Closed: the unit on a pill, and a caret. The whole tray is the button.
  static func trigger(width: CGFloat, unit: @escaping @MainActor (Pen) -> Void = { _ in },
                      caret: @escaping @MainActor (Pen) -> Void = { _ in }) -> Tray {
    Tray([Box.pill(inner: 0, id: HitID.periodTrigger, unit).sized(width: .fixed(width)), .slot(caret)])
  }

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
                  width: closedPill.width + (open - closedPill.width) * motion.widen, height: M.rowHeight)
  }

  /// The caret/check slot: at the tray's end closed, the selected row's open.
  private func iconSlot(in shell: CGRect) -> CGRect {
    let closedX = closedCaret.minX - origin.minX, openX = M.openWidth - B.inset - M.rowPaddingRight - closedCaret.width
    return CGRect(x: shell.minX + closedX + (openX - closedX) * motion.widen, y: shell.minY + B.inset + motion.iconOffsetY,
                  width: closedCaret.width, height: closedCaret.height)
  }

  /// The icon's colour laid over the canvas, made opaque: the stroke's segments
  /// overlap at the join, and a translucent colour would darken there.
  private static var iconInk: SIMD4<Float> { Theme.mix(Theme.canvas, Theme.black, ColorRole.action.icon.secondary.alpha) }

  private func drawIcon(_ ctx: RenderContext, in slot: CGRect, layer: RenderLayer) {
    let t = motion.iconProgress
    let box = CGPoint(x: slot.midX - M.iconBox.width / 2, y: slot.midY - M.iconBox.height / 2)
    let points = zip(M.caret, M.check).map { caret, check in
      CGPoint(x: box.x + caret.x + (check.x - caret.x) * t, y: box.y + caret.y + (check.y - caret.y) * t)
    }
    ctx.addPolyline(points, widthPt: M.iconStroke, color: Self.iconInk, layer: layer)
  }

  /// `trigger`: how the closed pill looks now, `closed` how much of it is left.
  private func drawLabel(_ ctx: RenderContext, _ index: Int, in row: CGRect, trigger: StateLook, closed: Float, layer: RenderLayer) {
    let opacity = motion.opacity(index)
    guard opacity > 0.002 else { return }
    let kind = PeriodKind.allCases[index], hover = motion.ink(index)
    let look = AppTokens.States.periodRow.look(controls?.periodRow(kind, hover: hover) ?? PartState(hover: hover))
    if motion.isOpen { Chrome.wash(ctx, row, radius: row.height / 2, look, opacity: opacity, layer: layer) }
    var ink = look.ink, size: Float = 1
    if index == motion.selected {
      // The closed pill's look, for as much of it as is left: its label is this one. One darkens as the
      // other lets go, so they add up.
      ink = min(1, ink + (trigger.ink - ColorRole.action.text.primary.alpha) * closed)
      size += (trigger.size - 1) * closed
    }
    ctx.withScale(size, pivotPt: CGPoint(x: row.minX + closedPill.width / 2, y: row.midY)) {
      Chrome.label(ctx, kind.title, x: row.minX + AppTokens.Pill.padding.cg, in: row, color: Theme.black(ink), opacity: opacity, layer: layer)
    }
  }

  /// Closed and still: a tray in the bar.
  func drawAtRest(in ctx: RenderContext) {
    let unit = PeriodKind.allCases[motion.selected].title, shown = motion.opacity(motion.selected)
    Self.trigger(width: closedPill.width) { $0.text(unit, leads: true, opacity: shown) } caret: { drawIcon($0.ctx, in: $0.frame, layer: $0.layer) }
      .draw(ctx, in: origin, appearance.buttons.finish, controls: controls)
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
        Chrome.glass(ctx, shell, style: .mix(GlassSurface.tray.style, GlassSurface.periodList.style, open),
                     layer: glass)
      case .web:
        Chrome.glass(ctx, shell, style: GlassSurface.periodList.style, opacity: open, layer: glass)
        Chrome.tray(ctx, shell, layer: .overlay)
      }
      ctx.withClip(shell) {
        let pill = pill(in: shell)
        switch appearance.buttons {
        case .glass:
          Chrome.glassFaces(ctx, [pill], surface: .pill, onHouse: true, layer: glass)
        case .web:
          Chrome.pill(ctx, pill, layer: .overlay)
        }
        let trigger = AppTokens.States.pill.look(controls, HitID.periodTrigger)
        Chrome.wash(ctx, pill, radius: pill.height / 2, trigger, opacity: 1 - open, layer: .overlay)
        for index in 0..<motion.count {
          drawLabel(ctx, index, in: row(index, in: shell), trigger: trigger, closed: 1 - open, layer: .overlay)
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
