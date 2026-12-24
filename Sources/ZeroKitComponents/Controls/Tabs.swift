import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

struct TabsShape: Equatable {
  var items: [Segment]
  var label: String?
}

@MainActor final class TabsSlot {
  typealias Instance = Tabs.Instance
  let instance: Instance
  var shape: TabsShape

  init(_ instance: Instance, shape: TabsShape) {
    self.instance = instance
    self.shape = shape
  }
}

extension Kit {
  /// A row of tabs and the panel of the selected one.
  public func tabs(_ id: String, _ choices: [Segment], value: Control<String?>, label: String? = nil,
                   keepsState: Bool = false, content: @escaping @MainActor (String) -> KitBox) -> KitBox {
    let shape = TabsShape(items: choices, label: label)
    let items = choices.map { NavigationItem($0.key, label: $0.title, isDisabled: $0.isDisabled) }
    let slot = touch(&tabs, id, keep: keepsState) {
      var options = Tabs.Options(items: items, value: value)
      options.label = label
      let instance = Tabs.primitive.make(id: id, host: ui.runtime, options: options)
      return SlotBox(TabsSlot(instance, shape: shape)) { $0.instance.destroy() }
    }
    if slot.value.shape != shape {
      slot.value.shape = shape
      var options = Tabs.Options(items: items, value: value)
      options.label = label
      slot.value.instance.setOptions(options)
    }
    let instance = slot.value.instance
    let selected = instance.state.value ?? choices.first { !$0.isDisabled }?.key
    let contentBox = selected.map { content($0) } ?? Box(.column, gap: 0, align: .start, [])
    let padding: CGFloat = 12, trayPadding: CGFloat = 3, gap: CGFloat = 3, height: CGFloat = 32, pillHeight: CGFloat = 26
    let widths = choices.map { choice in ceil((ui.context.map { theme.text.width(choice.title, $0.atlas) } ?? 0)) + padding * 2 }
    let barWidth = widths.reduce(0, +) + gap * CGFloat(max(0, widths.count - 1)) + trayPadding * 2
    let panelGap: CGFloat = 8
    let width = max(barWidth, contentBox.size.width)
    let totalHeight = height + (selected == nil ? 0 : panelGap + contentBox.size.height)
    return box(CGSize(width: max(width, 80), height: totalHeight)) { [weak self] frame, layer in
      guard let self, let ctx = self.ui.context else { return }
      self.ui.part(instance.part(\.root), frame: frame) { _ in
        let listFrame = CGRect(x: frame.minX, y: frame.minY, width: barWidth, height: height)
        self.ui.part(instance.part(\.list), frame: listFrame) { _ in
          let colors = ctx.palette
          Surface.tray(ctx, listFrame, radius: 10, fill: colors.surfaceSubtle, hairline: .init(colors.border), layer: layer)
          var x = listFrame.minX + trayPadding
          let current = instance.state.value
          for (index, item) in choices.enumerated() {
            let itemWidth = widths[index]
            let tabFrame = CGRect(x: x, y: listFrame.minY + trayPadding, width: itemWidth, height: pillHeight)
            self.ui.part(instance.part(\.tab, item.key), frame: tabFrame) { look in
              let state = look.state
              if current == item.key {
                Surface.pill(ctx, tabFrame, fill: colors.surfaceElevated, hairline: .init(colors.border),
                             shadows: [.init(SIMD4(0, 0, 0, 0.06), y: 1, sigma: 1)], layer: layer)
              } else if state.hover > 0 {
                ctx.addRect(tabFrame, radiusPt: Float(pillHeight / 2), fill: SIMD4(0, 0, 0, 0.05 * state.hover), layer: layer)
              }
              let color = self.color(look.isDisabled ? .muted : .primary, ctx)
              Surface.centredLabel(ctx, item.title, self.theme.text, in: tabFrame, color: color, layer: layer)
              self.drawRing(ctx, tabFrame, amount: state.focus, radius: pillHeight / 2, layer: layer)
            }
            x += itemWidth + gap
          }
        }
        if let selected {
          let panelFrame = CGRect(x: frame.minX, y: frame.minY + height + panelGap,
                                  width: max(contentBox.size.width, 1), height: contentBox.size.height)
          self.ui.part(instance.part(\.panel, selected, .init()), frame: panelFrame) { _ in
            contentBox.place(in: panelFrame) { piece, rect in piece.draw(rect, layer) }
          }
        }
      }
    }
  }
}
