import CoreGraphics
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// Popups: what opens each is on the page, and what opens is drawn after it, at the root of the tree.
///
/// Within a render layer all text is drawn over all shapes, so one popup that can cover another goes
/// in a higher layer as well as a higher `z`.
@MainActor final class PopupsPage {
  typealias DialogInstance = PrimitiveInstance<DialogOptions, DialogState, DialogApi, DialogSlots>
  typealias PopoverInstance = PrimitiveInstance<PopupOptions, PopupState, PopoverApi, PopoverSlots>
  typealias TooltipInstance = PrimitiveInstance<TooltipOptions, PopupState, TooltipApi, TooltipSlots>
  private let ui: ZeroKitRenderer
  let dialog, alert: DialogInstance
  /// `rename` opens from inside the dialog.
  let filters, rename: PopoverInstance
  let bold, italic: TooltipInstance
  let card: PrimitiveInstance<PopupOptions, PopupState, HoverCardApi, HoverCardSlots>
  let toasts: PrimitiveInstance<ToastRegionOptions, ToastRegionState, ToastRegionApi, ToastRegionSlots>
  let toaster = Toaster()
  /// How far the popover's trigger has moved from its place, as if scrolled.
  var shift: CGFloat = 0
  /// What was pressed, and the file the alert dialog asks about.
  private(set) var presses: [String] = []
  private(set) var isFileDeleted = false

  private static let arrow = CGSize(width: 12, height: 6)
  private static let toastSize = CGSize(width: 260, height: 52)

  init(ui: ZeroKitRenderer) {
    self.ui = ui
    let host = ui.runtime
    let beside = PopupPlacement(sideOffset: 8)
    dialog = ZeroKitUI.dialog.make(id: "dialog", host: host, options: .init())
    alert = alertDialog.make(id: "alert", host: host, options: .init())
    filters = popover.make(id: "filters", host: host, options: .init(placement: beside, animation: .init(exit: 0.1)))
    rename = popover.make(id: "rename", host: host, options: .init(placement: beside))
    let above = TooltipOptions(popup: .init(placement: PopupPlacement(side: .top, sideOffset: 8)))
    bold = tooltip.make(id: "bold", host: host, options: above)
    italic = tooltip.make(id: "italic", host: host, options: above)
    card = hoverCard.make(id: "card", host: host, options: .init(placement: beside))
    toasts = toastRegion.make(id: "toasts", host: host, options: .init(toaster: toaster, isExpanded: true, exit: 0.1))
  }

  /// Opens what can be open together: the popups beside something, or the dialog with one over it.
  func show(dialog isDialog: Bool) {
    if isDialog {
      dialog.api.open()
      rename.api.open()
    } else {
      filters.api.open()
      bold.api.open()
      card.api.open()
      notify(isError: true)
    }
    notify(isError: false)
  }

  private func notify(isError: Bool) {
    if isError {
      toaster.show("Upload failed", description: "The file is too large", kind: .error)
    } else {
      toaster.show("File moved", description: "It's in Archive now", action: ToastButton("Undo") { [weak self] in self?.presses.append("undo") })
    }
  }

  // MARK: What opens them

  func render(_ draw: Draw) {
    ui.part(dialog.part(\.trigger, "", .init()), frame: CGRect(24, 108, 150, 28)) { draw.button($0, "Open dialog") }
    ui.part(alert.part(\.trigger, "", .init()), frame: CGRect(24, 152, 150, 28)) {
      draw.button($0, isFileDeleted ? "File deleted" : "Delete file")
    }
    renderButton(draw, "Show toast", "notify", frame: CGRect(24, 196, 150, 28)) { [unowned self] in notify(isError: false) }
    renderButton(draw, "Show error", "fail", frame: CGRect(24, 240, 150, 28)) { [unowned self] in notify(isError: true) }

    draw.string("Popover", x: 300, y: 92, muted: true)
    ui.part(filters.part(\.trigger, "", .init()), frame: CGRect(300 + shift, 108, 110, 28)) { draw.button($0, "Filters") }

    draw.string("Tooltips", x: 540, y: 230, muted: true)
    // The first is named by its tooltip, the second described by it.
    renderTip(draw, bold, "B", TooltipTriggerProps("Bold", trigger: .init(onPress: { [unowned self] _ in presses.append("bold") })), x: 540)
    renderTip(draw, italic, "I", TooltipTriggerProps("Slants the text", trigger: .init(label: "Italic")), x: 584)

    draw.string("Hover card", x: 260, y: 290, muted: true)
    ui.part(card.part(\.trigger, "", .init(label: "@ada")), frame: CGRect(260, 304, 80, 20)) { look in
      draw.string("@ada", x: 264, y: 314, muted: !look.isHovered)
      draw.fill(CGRect(264, 322, 32, 1), draw.colors.accent)
      draw.ring(look.frame, look.showsFocus)
    }
  }

  private func renderTip(_ draw: Draw, _ tip: TooltipInstance, _ letter: String, _ props: TooltipTriggerProps, x: CGFloat) {
    ui.part(tip.part(\.trigger, "", props), frame: CGRect(x, 188, 36, 28)) { draw.box($0, letter, inset: 14) }
  }

  private func renderButton(_ draw: Draw, _ title: String, _ key: String, frame: CGRect, press: @escaping () -> Void) {
    ui.part(draw.area.part(\.button, key, .init(label: title, press: press)), frame: frame) { draw.box($0, title) }
  }

  // MARK: What opens

  func renderPopups(_ draw: Draw, _ size: CGSize) {
    var draw = draw
    draw.layer = .glassChrome
    renderDialog(draw, dialog, size, title: "A modal dialog", description: "The page waits until it's closed.") { frame in
      ui.part(rename.part(\.trigger, "", .init()), frame: CGRect(frame.minX + 20, frame.minY + 72, 100, 28)) { draw.button($0, "Rename") }
      renderButton(draw, "Notify", "notify-dialog", frame: CGRect(frame.minX + 132, frame.minY + 72, 84, 28)) { [unowned self] in notify(isError: false) }
      ui.part(dialog.part(\.close, "", .init()), frame: CGRect(frame.maxX - 104, frame.maxY - 44, 84, 28)) { draw.button($0, "Done") }
    }
    renderDialog(draw, alert, size, title: "Delete the file?", description: "You can't undo this.") { frame in
      ui.part(alert.part(\.close, "cancel", .init()), frame: CGRect(frame.maxX - 200, frame.maxY - 44, 84, 28)) { draw.button($0, "Cancel") }
      let delete = DialogCloseProps(value: DialogApi.confirmed) { [weak self] in
        await Task.yield()
        self?.isFileDeleted = true
      }
      ui.part(alert.part(\.close, "delete", delete), frame: CGRect(frame.maxX - 104, frame.maxY - 44, 84, 28)) { draw.button($0, "Delete") }
    }

    draw.layer = .promotedCard
    renderPopover(draw, filters, "Filters", "Everything beside it stays usable")
    renderPopover(draw, rename, "Rename", "Opened from inside the dialog")
    renderCard(draw)

    draw.layer = .overlay
    renderTooltip(draw, bold)
    renderTooltip(draw, italic)
  }

  private func renderDialog(_ draw: Draw, _ instance: DialogInstance, _ size: CGSize, title: String, description: String,
                            content: (CGRect) -> Void) {
    ui.part(instance.part(\.backdrop), frame: CGRect(origin: .zero, size: size), z: 100) { draw.fill($0.frame, SIMD4(0, 0, 0, 0.3)) }
    ui.part(instance.part(\.content), frame: CGRect((size.width - 300) / 2, 140, 300, 190), z: 101) { look in
      draw.panel(look.frame)
      draw.text(instance.part(\.title), title, at: CGPoint(x: look.frame.minX + 20, y: look.frame.minY + 28), width: 260)
      draw.text(instance.part(\.description), description, at: CGPoint(x: look.frame.minX + 20, y: look.frame.minY + 50), width: 260, muted: true)
      content(look.frame)
    }
  }

  private func renderPopover(_ draw: Draw, _ instance: PopoverInstance, _ title: String, _ description: String) {
    guard let place = instance.api.position(for: CGSize(width: 230, height: 104), arrow: Self.arrow) else { return }
    draw.ctx.withOpacity(instance.state.phase == .leaving ? 0.5 : 1) {
      ui.part(instance.part(\.content), frame: place.frame, z: 200) { look in
        let frame = look.frame
        draw.panel(frame)
        renderArrow(draw, instance.part(\.arrow), place)
        draw.text(instance.part(\.title), title, at: CGPoint(x: frame.minX + 14, y: frame.minY + 20))
        draw.text(instance.part(\.description), description, at: CGPoint(x: frame.minX + 14, y: frame.minY + 40), width: 210, muted: true)
        ui.part(instance.part(\.close), frame: CGRect(frame.maxX - 86, frame.maxY - 38, 72, 28)) { draw.button($0, "Close") }
      }
    }
  }

  private func renderCard(_ draw: Draw) {
    guard let place = card.api.position(for: CGSize(width: 200, height: 66), arrow: Self.arrow) else { return }
    ui.part(card.part(\.content), frame: place.frame, z: 200) { look in
      draw.panel(look.frame)
      renderArrow(draw, card.part(\.arrow), place)
      draw.text("Ada Lovelace", "card-name", at: CGPoint(x: look.frame.minX + 14, y: look.frame.minY + 22), width: 170)
      draw.text("Wrote the first program", "card-about", at: CGPoint(x: look.frame.minX + 14, y: look.frame.minY + 42), width: 180, muted: true)
    }
  }

  private func renderTooltip(_ draw: Draw, _ tip: TooltipInstance) {
    let text = tip.api.text ?? ""
    let size = CGSize(width: CGFloat(text.count) * 7 + 20, height: 26)
    guard let place = tip.api.position(for: size, arrow: Self.arrow) else { return }
    ui.part(tip.part(\.content), frame: place.frame, z: 250) { look in
      draw.panel(look.frame)
      renderArrow(draw, tip.part(\.arrow), place)
      draw.string(text, x: look.frame.minX + 10, y: look.frame.midY)
    }
  }

  /// A row of rects for each point of its height, narrowing toward the anchor, over the popup's border.
  private func renderArrow(_ draw: Draw, _ part: AnyPart, _ place: PopupPosition) {
    let size = Self.arrow, x = place.frame.minX + place.arrowOffset, isBelow = place.side == .bottom
    let y = isBelow ? place.frame.minY - size.height : place.frame.maxY
    ui.part(part, frame: CGRect(x, y, size.width, size.height)) { _ in
      for step in 0...Int(size.height) {
        let step = CGFloat(step), inset = size.width / 2 - step
        let row = CGRect(x + inset, isBelow ? y + step : y + size.height - 1 - step, step * 2, 1)
        draw.fill(row.insetBy(dx: -1, dy: 0), draw.colors.borderStrong)
        draw.fill(row, draw.colors.surfaceElevated)
      }
    }
  }

  // MARK: Toasts

  /// Above everything, and on every page: a toast outlives what it's about.
  func renderToasts(_ draw: Draw, _ size: CGSize) {
    var draw = draw
    draw.layer = .overlay
    let toast = Self.toastSize, gap: CGFloat = 8
    let items = toasts.state.items
    let stack = ToastStack(items, heights: Dictionary(uniqueKeysWithValues: items.map { ($0.id, toast.height + gap) }))
    let region = CGRect(size.width - toast.width - 16, size.height - stack.total - 8, toast.width, max(0, stack.total - gap))
    ui.part(toasts.part(\.region), frame: region, z: 300) { _ in
      for item in items {
        let offset = stack.offsets[item.id] ?? CGFloat(item.index) * (toast.height + gap)
        let swipe = toasts.state.swipes[item.id]?.offset ?? .zero
        let frame = CGRect(region.minX + swipe.dx, size.height - 16 - offset - toast.height + swipe.dy, toast.width, toast.height)
        draw.ctx.withOpacity(item.isLeaving ? 0.5 : 1) { renderToast(draw, item, frame) }
      }
    }
  }

  private func renderToast(_ draw: Draw, _ item: ToastItem, _ frame: CGRect) {
    ui.part(toasts.part(\.toast, item.id), frame: frame) { look in
      draw.panel(frame)
      draw.ring(frame, look.showsFocus, radius: 12)
      draw.text(toasts.part(\.title, item.id), item.toast.title ?? "", at: CGPoint(x: frame.minX + 14, y: frame.minY + 17), width: 140)
      draw.text(toasts.part(\.description, item.id), item.toast.description ?? "", at: CGPoint(x: frame.minX + 14, y: frame.minY + 36), width: 150, muted: true, size: 11)
      ui.part(toasts.part(\.action, item.id), frame: CGRect(frame.maxX - 88, frame.minY + 12, 50, 28)) { draw.box($0, item.toast.action?.label ?? "") }
      ui.part(toasts.part(\.close, item.id, ToastButton("Dismiss")), frame: CGRect(frame.maxX - 32, frame.minY + 14, 24, 24)) { draw.box($0, "x", inset: 8) }
    }
  }
}
