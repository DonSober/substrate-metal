import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

typealias ToastRegionInstance = PrimitiveInstance<ToastRegionOptions, ToastRegionState, ToastRegionApi, ToastRegionSlots>

extension Kit {
  /// Shows a one-line toast at the bottom centre.
  @discardableResult
  public func toast(_ title: String, description: String? = nil, kind: Toast.Kind = .standard,
                    action: ToastButton? = nil) -> String {
    if toastRegion == nil {
      toastRegion = ZeroKitUI.toastRegion.make(id: "kit/toasts", host: ui.runtime, options: ToastRegionOptions(
        toaster: toaster, side: .bottom, align: .center, maxVisible: 3, isExpanded: true, enter: 0.2, exit: 0.15))
    }
    return toaster.show(title, description: description, kind: kind, action: action)
  }

  func drawToasts(_ ctx: RenderContext, _ viewport: CGSize) {
    guard let region = toastRegion else { return }
    let items = region.state.items, layer = RenderLayer.popover, z = 900
    let height: CGFloat = 36, gap: CGFloat = 8, margin: CGFloat = 16
    let button = theme[button: .standard]
    let stack = ToastStack(items, heights: Dictionary(uniqueKeysWithValues: items.map { ($0.id, height + gap) }))
    @MainActor func width(_ toast: Toast) -> CGFloat {
      let action = toast.action.map { size(ButtonFace(title: $0.label), button).width + 12 - margin + 5 } ?? 0
      return min(max(140, labelWidth(toast.title ?? "") + 2 * margin + action), viewport.width - 32)
    }
    let widest = items.reduce(1) { max($0, width($1.toast)) }, total = max(1, stack.total - gap)
    let area = CGRect(x: (viewport.width - widest) / 2, y: viewport.height - total - margin, width: widest, height: total)
    ui.part(region.part(\.region), frame: area, z: z) { _ in
      for item in items {
        let offset = stack.offsets[item.id] ?? CGFloat(item.index) * (height + gap), width = width(item.toast)
        let frame = CGRect(x: ((viewport.width - width) / 2).rounded(), y: viewport.height - margin - offset - height, width: width, height: height)
        ui.part(region.part(\.toast, item.id), frame: frame) { look in
          let shown = look.presence
          @MainActor func body() {
            theme.house(PanelLook.Shape(ctx: ctx, frame: frame, radius: height / 2, glass: layer, content: layer), finish)
            write(ctx, item.toast.title ?? "", theme.text, x: frame.minX + margin, midY: frame.midY, ctx.palette.textPrimary, layer: layer)
            guard let action = item.toast.action else { return }
            let face = ButtonFace(title: action.label), size = size(face, button)
            let area = CGRect(x: frame.maxX - size.width - 5, y: frame.midY - size.height / 2, width: size.width, height: size.height)
            ui.part(region.part(\.action, item.id), frame: area) { drawButton($0, face, button, layer: layer) }
          }
          // Up from the edge it comes from.
          ctx.withOpacity(shown) {
            ctx.withScale(0.92 + 0.08 * shown, pivotPt: CGPoint(x: frame.midX, y: frame.maxY + 20), body)
          }
        }
      }
    }
  }
}
