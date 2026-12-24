import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

@MainActor final class ToastRegionSlot {
  typealias Instance = PrimitiveInstance<ToastRegionOptions, ToastRegionState, ToastRegionApi, ToastRegionSlots>
  let instance: Instance

  init(_ instance: Instance) { self.instance = instance }
}

extension Kit {
  /// Shows a one-line toast at the bottom centre.
  @discardableResult
  public func toast(_ title: String, description: String? = nil, kind: Toast.Kind = .standard,
                    action: ToastButton? = nil) -> String {
    if toastRegion == nil {
      let instance = ZeroKitUI.toastRegion.make(id: "kit/toasts", host: ui.runtime, options: ToastRegionOptions(
        toaster: toaster, side: .bottom, align: .center, maxVisible: 3, isExpanded: true, enter: 0, exit: 0))
      toastRegion = SlotBox(ToastRegionSlot(instance)) { $0.instance.destroy() }
      toastRegion?.keepsState = true
    }
    toastRegion?.lastSeen = frameIndex
    return toaster.show(title, description: description, kind: kind, action: action)
  }

  func drawToasts(_ slot: ToastRegionSlot, _ ctx: RenderContext, _ viewport: CGSize) {
    let instance = slot.instance
    let items = instance.state.items
    let height: CGFloat = 36
    let gap: CGFloat = 8
    let stack = ToastStack(items, heights: Dictionary(uniqueKeysWithValues: items.map { ($0.id, height + gap) }))
    let widest = items.map { item -> CGFloat in
      let titleWidth = self.labelWidth(item.toast.title ?? "")
      let actionWidth = item.toast.action == nil ? 0 : self.labelWidth(item.toast.action?.label ?? "") + 28
      return min(max(140, titleWidth + actionWidth + 32), viewport.width - 32)
    }.max() ?? 160
    let totalHeight = max(0, stack.total - gap)
    let region = items.isEmpty ? CGRect(x: (viewport.width - 1) / 2, y: viewport.height - 16, width: 1, height: 1)
      : CGRect(x: (viewport.width - widest) / 2, y: viewport.height - totalHeight - 16, width: widest, height: totalHeight)
    ui.part(instance.part(\.region), frame: region, z: 300) { _ in
      for item in items {
        let offset = stack.offsets[item.id] ?? CGFloat(item.index) * (height + gap)
        let width = min(max(140, self.labelWidth(item.toast.title ?? "") + 32
          + (item.toast.action == nil ? 0 : self.labelWidth(item.toast.action?.label ?? "") + 28)), viewport.width - 32)
        let frame = CGRect(x: (viewport.width - width) / 2, y: viewport.height - 16 - offset - height, width: width, height: height)
        ui.part(instance.part(\.toast, item.id), frame: frame) { look in
          ctx.withOpacity(look.presence) {
            Surface.pill(ctx, frame, fill: ctx.palette.surfaceElevated, hairline: .init(ctx.palette.borderStrong),
                         shadows: [.init(SIMD4(0, 0, 0, 0.16), y: 2, sigma: 6)], layer: .overlay)
            let titleFrame = CGRect(x: frame.minX + 16, y: frame.minY, width: frame.width - 32, height: frame.height)
            Surface.label(ctx, item.toast.title ?? "", self.theme.text, x: titleFrame.minX, in: titleFrame,
                          color: ctx.palette.textPrimary, layer: .overlay)
            if let action = item.toast.action {
              let actionWidth = ceil(self.labelWidth(action.label) + 16)
              let actionFrame = CGRect(x: frame.maxX - actionWidth - 8, y: frame.minY + 5, width: actionWidth, height: height - 10)
              ui.part(instance.part(\.action, item.id), frame: actionFrame) { actionLook in
                Surface.pill(ctx, actionFrame, fill: ctx.palette.surface, hairline: .init(ctx.palette.border),
                             opacity: actionLook.isDisabled ? 0.4 : 1, layer: .overlay)
                Surface.centredLabel(ctx, action.label, self.theme.text, in: actionFrame,
                                     color: ctx.palette.textPrimary, layer: .overlay)
              }
            }
          }
        }
      }
    }
  }
}
