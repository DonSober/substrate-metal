import CoreGraphics
import ZeroKitCore
import ZeroKitMotion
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
        toaster: toaster, side: .bottom, align: .center, maxVisible: 3, isExpanded: true, enter: MotionToken.enter.spec.seconds,
        exit: MotionToken.exit.spec.seconds))
    }
    return toaster.show(title, description: description, kind: kind, action: action)
  }

  func drawToasts(_ ctx: RenderContext) {
    guard let region = toastRegion else { return }
    let items = region.state.items, page = ctx.viewportPt, gap: CGFloat = 8, margin: CGFloat = 16
    let boxes = items.map { item in
      row(theme.toast, region.part(\.toast, item.id)) {
        label(item.toast.title ?? "").sized(width: .fill)
        if let action = item.toast.action { button(region.part(\.action, item.id), ButtonFace(title: action.label), theme[button: .standard]) }
      }.limited(maxWidth: page.width - 2 * margin)
    }
    let stack = ToastStack(items, heights: Dictionary(uniqueKeysWithValues: zip(items, boxes).map { ($0.id, $1.size.height + gap) }))
    let widest = boxes.reduce(1) { max($0, $1.size.width) }, total = max(1, stack.total - gap)
    let area = CGRect(x: (page.width - widest) / 2, y: page.height - total - margin, width: widest, height: total)
    ui.popup(region.part(\.region), frame: area, isTopmost: true) { _ in
      for (item, box) in zip(items, boxes) {
        let size = box.size, offset = stack.offsets[item.id] ?? CGFloat(item.index) * (size.height + gap)
        draw(box, in: CGRect(x: ((page.width - size.width) / 2).rounded(), y: page.height - margin - offset - size.height,
                             width: size.width, height: size.height))
      }
    }
  }
}
