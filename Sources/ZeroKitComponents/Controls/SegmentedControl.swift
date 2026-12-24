import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

public struct Segment: Hashable, Sendable {
  public var key: String
  public var title: String
  public var isDisabled: Bool

  public init(_ key: String, _ title: String? = nil, isDisabled: Bool = false) {
    self.key = key
    self.title = title ?? key
    self.isDisabled = isDisabled
  }
}

struct SegmentedShape: Equatable {
  var items: [Segment]
  var label: String?
  var isDisabled: Bool
}

@MainActor final class SegmentedSlot {
  typealias Instance = RadioGroup.Instance
  let instance: Instance
  var shape: SegmentedShape

  init(_ instance: Instance, shape: SegmentedShape) {
    self.instance = instance
    self.shape = shape
  }
}

extension Kit {
  /// A row of segments, one chosen.
  public func segmented(_ id: String, _ choices: [Segment], value: Control<String?>, label: String? = nil,
                        isDisabled: Bool = false, keepsState: Bool = false) -> KitBox {
    let shape = SegmentedShape(items: choices, label: label, isDisabled: isDisabled)
    let items = choices.map { NavigationItem($0.key, label: $0.title, isDisabled: $0.isDisabled) }
    let slot = touch(&segments, id, keep: keepsState) {
      var options = RadioGroup.Options(items: items, value: value, isDisabled: isDisabled)
      options.label = label
      let instance = SegmentedControl.primitive.make(id: id, host: ui.runtime, options: options)
      return SlotBox(SegmentedSlot(instance, shape: shape)) { $0.instance.destroy() }
    }
    if slot.value.shape != shape {
      slot.value.shape = shape
      var options = RadioGroup.Options(items: items, value: value, isDisabled: isDisabled)
      options.label = label
      slot.value.instance.setOptions(options)
    }
    let padding: CGFloat = 12, trayPadding: CGFloat = 3, gap: CGFloat = 3, height: CGFloat = 32, pillHeight: CGFloat = 26
    let widths = choices.map { choice in ceil((ui.context.map { theme.text.width(choice.title, $0.atlas) } ?? 0)) + padding * 2 }
    let total = widths.reduce(0, +) + gap * CGFloat(max(0, widths.count - 1)) + trayPadding * 2
    return box(CGSize(width: max(total, 60), height: height)) { [weak self] frame, layer in
      guard let self, let ctx = self.ui.context else { return }
      let instance = slot.value.instance
      self.ui.part(instance.part(\.root), frame: frame) { _ in
        let colors = ctx.palette
        Surface.tray(ctx, frame, radius: 10, fill: colors.surfaceSubtle, hairline: .init(colors.border), layer: layer)
        var x = frame.minX + trayPadding
        let selected = instance.state.value
        for (index, segment) in choices.enumerated() {
          let width = widths[index]
          let itemFrame = CGRect(x: x, y: frame.minY + trayPadding, width: width, height: pillHeight)
          self.ui.part(instance.part(\.item, segment.key), frame: itemFrame) { look in
            let state = look.state
            if selected == segment.key {
              Surface.pill(ctx, itemFrame, fill: colors.surfaceElevated, hairline: .init(colors.border),
                           shadows: [.init(SIMD4(0, 0, 0, 0.06), y: 1, sigma: 1)], layer: layer)
            } else if state.hover > 0 {
              ctx.addRect(itemFrame, radiusPt: Float(pillHeight / 2), fill: SIMD4(0, 0, 0, 0.05 * state.hover), layer: layer)
            }
            let color = self.color(look.isDisabled ? .muted : .primary, ctx)
            Surface.centredLabel(ctx, segment.title, self.theme.text, in: itemFrame, color: color, layer: layer)
            self.drawRing(ctx, itemFrame, amount: state.focus, radius: pillHeight / 2, layer: layer)
          }
          x += width + gap
        }
      }
    }
  }
}

