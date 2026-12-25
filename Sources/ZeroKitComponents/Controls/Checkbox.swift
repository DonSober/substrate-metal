import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

extension Kit {
  /// A checkbox with a title.
  public func checkbox(_ id: String, _ title: String, checked: Control<CheckedState>, isDisabled: Bool = false,
                       keepsState: Bool = false) -> KitBox {
    let control = keeper.checkbox(id, checked, label: title, isDisabled: isDisabled, staysKept: keepsState)
    let side = theme.checkboxSize.cg, gap = theme.labelGap.cg
    return box(CGSize(width: side + gap + labelWidth(title), height: max(side, 22))) { [self] ctx, frame in
      ui.part(control.part(\.root), frame: frame) { look in
        let box = CGRect(x: frame.minX, y: frame.midY - side / 2, width: side, height: side)
        let checked = control.state.checked
        drawMark(ctx, box, radius: theme.checkboxRadius.cg, look.state, on: on(id, checked != .off), title: title) { opacity in
          ctx.draw(checked == .mixed ? theme.icons.mixed : theme.icons.check, center: CGPoint(x: box.midX, y: box.midY),
                   color: SIMD4(1, 1, 1, 1), opacity: opacity)
        }
      }
    }
  }

  /// A checkbox whose value is a `Bool`.
  public func checkbox(_ id: String, _ title: String, isOn: Control<Bool>, isDisabled: Bool = false,
                       keepsState: Bool = false) -> KitBox {
    checkbox(id, title, checked: isOn.checked, isDisabled: isDisabled, keepsState: keepsState)
  }

  /// A box or a circle, the mark in it once it's on, and its title beside it.
  func drawMark(_ ctx: RenderContext, _ box: CGRect, radius: CGFloat, _ state: PartState, on: Float, title: String,
                _ mark: (Float) -> Void) {
    let colors = ctx.palette, look = theme.box.look(state)
    drawWell(ctx, box, radius: radius, look: look, border: colors.borderStrong)
    if on > 0.002 {
      ctx.addRect(box, radiusPt: Float(radius), fill: colors.accent, opacity: on * look.opacity)
      Surface.wash(ctx, box, radius: radius, look, theme.segments.wash(ctx), opacity: on * look.opacity)
      ctx.withScale((0.7 + 0.3 * on) * look.size, pivotPt: CGPoint(x: box.midX, y: box.midY)) { mark(on * look.opacity) }
    }
    drawRing(box, amount: state.focus, radius: radius)
    write(ctx, title, theme.text, x: box.maxX + theme.labelGap.cg, midY: box.midY, colors.textPrimary, opacity: look.opacity)
  }

  /// A switch: a white pill in a tray that takes the accent colour as it goes on.
  public func switchControl(_ id: String, isOn: Control<Bool>, label: String? = nil, isDisabled: Bool = false,
                            keepsState: Bool = false) -> KitBox {
    let control = keeper.switchControl(id, isOn, label: label, isDisabled: isDisabled, staysKept: keepsState)
    return box(CGSize(width: theme.switchWidth.cg, height: theme.switchHeight.cg)) { [self] ctx, frame in
      ui.part(control.part(\.root), frame: frame) { visuals in
        let colors = ctx.palette, state = visuals.state, look = theme.box.look(state), on = on(id, control.state.isOn)
        let radius = frame.height / 2, side = frame.height - 4
        ctx.addRect(frame, radiusPt: Float(radius), fill: colors.surfaceSubtle, border: colors.border, borderWidthPt: 1,
                    opacity: look.opacity)
        if on > 0.002 { ctx.addRect(frame, radiusPt: Float(radius), fill: colors.accent, opacity: on * look.opacity) }
        Surface.wash(ctx, frame, radius: radius, look, theme.segments.wash(ctx), opacity: look.opacity)
        // Pressed, it stretches toward where it's going.
        let stretch = side * 0.18 * CGFloat(state.press)
        let x = frame.minX + 2 + (frame.width - 4 - side - stretch) * CGFloat(on)
        drawHandle(ctx, CGRect(x: x, y: frame.minY + 2, width: side + stretch, height: side), opacity: look.opacity)
        drawRing(frame, amount: state.focus, radius: radius)
      }
    }
  }

  /// What's taken hold of: a switch's pill and a slider's.
  func drawHandle(_ ctx: RenderContext, _ frame: CGRect, opacity: Float) {
    Surface.pill(ctx, frame, fill: SIMD4(1, 1, 1, 1), hairline: .init(SIMD4(0, 0, 0, 0.1), width: 0.5),
                 shadows: [.init(SIMD4(0, 0, 0, 0.16), y: 1, sigma: 1.5)], opacity: opacity)
  }
}
