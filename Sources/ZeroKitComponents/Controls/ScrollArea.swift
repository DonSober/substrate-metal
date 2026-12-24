import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

@MainActor final class ScrollSlot {
  typealias Instance = PrimitiveInstance<ScrollAreaOptions, ScrollAreaState, ScrollAreaApi, ScrollAreaSlots>
  let instance: Instance

  init(_ instance: Instance) { self.instance = instance }
}

extension Kit {
  /// A clipped region that scrolls its content, with fading scrollbars.
  public func scrollArea(_ id: String, height: CGFloat, width: CGFloat? = nil, label: String? = nil,
                         keepsState: Bool = false, _ content: @escaping @MainActor () -> KitBox) -> KitBox {
    let contentBox = content()
    let boxWidth = width ?? contentBox.size.width
    let slot = touch(&scrolls, id, keep: keepsState) {
      let instance = ZeroKitUI.scrollArea.make(id: id, host: ui.runtime, options: ScrollAreaOptions { $0.label = label })
      return SlotBox(ScrollSlot(instance)) { $0.instance.destroy() }
    }
    return box(CGSize(width: boxWidth, height: height)) { [weak self] frame, layer in
      guard let self, let ctx = self.ui.context else { return }
      let instance = slot.value.instance
      let contentFrame = instance.api.layout(in: frame, content: contentBox.size)
      self.ui.part(instance.part(\.root), frame: frame) { _ in
        self.ui.part(instance.part(\.viewport), frame: frame, clip: frame) { _ in
          self.ui.part(instance.part(\.content), frame: contentFrame) { _ in
            contentBox.place(in: contentFrame) { piece, rect in piece.draw(rect, layer) }
          }
        }
        let thickness: CGFloat = 6
        for axis in [Axis.vertical, .horizontal] {
          let key = ScrollAreaState.key(axis)
          let track = instance.api.track(axis, in: frame.insetBy(dx: 1, dy: 1), thickness: thickness)
          self.ui.part(instance.part(\.scrollbar, key), frame: track) { barLook in
            let colors = ctx.palette
            ctx.addRect(track, radiusPt: 3, fill: colors.surfaceSubtle, opacity: barLook.presence, layer: layer)
            let thumbFrame = instance.api.thumb(axis, in: track)
            self.ui.part(instance.part(\.thumb, key), frame: thumbFrame) { thumbLook in
              var color = colors.textPrimary
              color.w = 0.2
              ctx.addRect(thumbFrame, radiusPt: 3, fill: color, opacity: thumbLook.presence, layer: layer)
            }
          }
        }
      }
    }
  }
}
