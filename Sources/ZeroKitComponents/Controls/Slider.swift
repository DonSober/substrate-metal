import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

extension Kit {
  /// A horizontal slider: a thin track with a round handle.
  ///
  /// - Parameter step: What its value goes up by. Nil: a thousandth of the range, which feels smooth.
  public func slider(_ id: String, value: Control<Double>, in range: ClosedRange<Double> = 0...100, step: Double? = nil,
                     label: String? = nil, isDisabled: Bool = false, width: CGFloat = 180, keepsState: Bool = false) -> KitBox {
    let control = keeper.slider(id, value, in: range, step: step, label: label, isDisabled: isDisabled, staysKept: keepsState)
    let side = theme.sliderHandle.cg, thickness = theme.sliderTrack.cg
    return box(CGSize(width: width, height: max(28, side))) { [self] frame, layer in
      guard let ctx = ui.context else { return }
      let rail = CGRect(x: frame.minX + side / 2, y: frame.midY - thickness / 2, width: frame.width - side, height: thickness)
      ui.part(control.part(\.root), frame: frame) { _ in
        ui.part(control.part(\.control), frame: frame) { _ in
          ui.part(control.part(\.track), frame: rail) { _ in
            let colors = ctx.palette, radius = Float(thickness / 2)
            let opacity = theme.box.look(PartState(isDisabled: control.state.isDisabled)).opacity
            // To the frame's ends, so the handle never hangs off it.
            let whole = rail.insetBy(dx: -side / 2, dy: 0), fill = control.api.fill(track: rail)
            ctx.addRect(whole, radiusPt: radius, fill: colors.surfaceSubtle, border: colors.border, borderWidthPt: 1, opacity: opacity, layer: layer)
            ui.part(control.part(\.indicator), frame: fill) { _ in
              ctx.addRect(CGRect(x: whole.minX, y: fill.minY, width: fill.maxX - whole.minX, height: fill.height), radiusPt: radius,
                          fill: colors.accent, opacity: opacity, layer: layer)
            }
            let center = control.api.center(ofThumb: 0, size: CGSize(width: side, height: side), track: rail)
            let handle = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
            ui.part(control.part(\.thumb, ""), frame: handle) { visuals in
              let state = visuals.state, look = theme.box.look(state)
              ctx.withScale(look.size, pivotPt: center) {
                drawHandle(ctx, handle, opacity: opacity, layer: layer)
                Surface.wash(ctx, handle, radius: side / 2, look, theme.segments.wash(ctx), opacity: opacity, layer: layer)
              }
              drawRing(handle, amount: state.focus, radius: side / 2, layer: layer)
            }
          }
        }
      }
    }
  }
}
