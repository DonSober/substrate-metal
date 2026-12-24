import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

struct SliderShape: Equatable {
  var label: String?
  var isDisabled: Bool
  var min: Double
  var max: Double
}

@MainActor final class SliderSlot {
  typealias Instance = PrimitiveInstance<SliderOptions, SliderState, SliderApi, SliderSlots>
  let instance: Instance
  var shape: SliderShape

  init(_ instance: Instance, shape: SliderShape) {
    self.instance = instance
    self.shape = shape
  }
}

extension Kit {
  /// A horizontal slider: a thin track with a pill handle.
  public func slider(_ id: String, value: Control<Double>, in range: ClosedRange<Double> = 0...100,
                     label: String? = nil, isDisabled: Bool = false, keepsState: Bool = false) -> KitBox {
    let shape = SliderShape(label: label, isDisabled: isDisabled, min: range.lowerBound, max: range.upperBound)
    let numberRange = NumberRange(min: range.lowerBound, max: range.upperBound, step: 1)
    let slot = touch(&sliders, id, keep: keepsState) {
      let options = SliderOptions(value, in: numberRange) { $0.label = label; $0.isDisabled = isDisabled }
      let instance = ZeroKitUI.slider.make(id: id, host: ui.runtime, options: options)
      return SlotBox(SliderSlot(instance, shape: shape)) { $0.instance.destroy() }
    }
    if slot.value.shape != shape {
      slot.value.shape = shape
      slot.value.instance.setOptions(SliderOptions(value, in: numberRange) { $0.label = label; $0.isDisabled = isDisabled })
    }
    let height: CGFloat = 28
    return box(CGSize(width: 180, height: height)) { [weak self] frame, layer in
      guard let self, let ctx = self.ui.context else { return }
      let instance = slot.value.instance
      let thumbSize = self.theme.sliderThumb
      let rail = CGRect(x: frame.minX + thumbSize.width / 2, y: frame.midY - 2,
                        width: frame.width - thumbSize.width, height: 4)
      self.ui.part(instance.part(\.root), frame: frame) { _ in
        self.ui.part(instance.part(\.control), frame: frame) { _ in
          self.ui.part(instance.part(\.track), frame: rail) { _ in
            let colors = ctx.palette
            let opacity: Float = instance.state.isDisabled ? 0.4 : 1
            ctx.addRect(rail, radiusPt: 2, fill: colors.surfaceSubtle, border: colors.border, borderWidthPt: 1, opacity: opacity,
                        layer: layer)
            let fill = instance.api.fill(track: rail)
            self.ui.part(instance.part(\.indicator), frame: fill) { _ in
              ctx.addRect(fill, radiusPt: 2, fill: colors.accent, opacity: opacity, layer: layer)
            }
            let values = instance.state.values
            for index in values.indices {
              let center = instance.api.center(ofThumb: index, size: thumbSize, track: rail)
              let thumb = CGRect(x: center.x - thumbSize.width / 2, y: center.y - thumbSize.height / 2,
                                 width: thumbSize.width, height: thumbSize.height)
              let key = values.count > 1 ? "\(index)" : ""
              self.ui.part(instance.part(\.thumb, key), frame: thumb) { look in
                let state = look.state
                Surface.pill(ctx, thumb, fill: colors.surfaceElevated, hairline: .init(colors.borderStrong, width: 0.5),
                             shadows: [.init(SIMD4(0, 0, 0, 0.18), y: 1, sigma: 2)], opacity: opacity, layer: layer)
                if state.hover > 0 {
                  ctx.addRect(thumb, radiusPt: Float(thumb.height / 2), fill: SIMD4(0, 0, 0, 0.06 * state.hover), layer: layer)
                }
                if state.press > 0 {
                  ctx.addRect(thumb, radiusPt: Float(thumb.height / 2), fill: SIMD4(0, 0, 0, 0.12 * state.press), layer: layer)
                }
                self.drawRing(ctx, thumb, amount: state.focus, radius: thumb.height / 2, layer: layer)
              }
            }
          }
        }
      }
    }
  }
}
