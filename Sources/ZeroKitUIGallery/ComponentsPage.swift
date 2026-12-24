import CoreGraphics
import ZeroKitComponents
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

/// The ready-made components, built on one kit.
@MainActor final class ComponentsPage {
  final class Model {
    var saves = 0
    var loads = 0
    var align: String? = "left"
    var subscribe = false
    var sync = true
    var volume = 40.0
    var email = ""
    var search = ""
    var period = "week"
    var last = "nothing"
    var filtersOpen = false
    var showHidden = false
    var dialogOpen = false
    var dialogPresses = 0
  }

  let model = Model()
  private let ui: ZeroKitRenderer
  let kit: Kit
  private let onOpen: () -> Void

  init(ui: ZeroKitRenderer, onOpen: @escaping () -> Void = {}) {
    self.ui = ui
    self.onOpen = onOpen
    kit = Kit(ui: ui)
  }

  func render(_ draw: Draw) {
    let size = draw.ctx.viewportPt
    kit.render(draw.ctx, viewport: size) {
      renderPage(draw)
    }
  }

  private func place(_ box: KitBox, _ x: CGFloat, _ y: CGFloat, _ draw: Draw, layer: RenderLayer? = nil) {
    kit.draw(box, in: CGRect(x: x, y: y, width: box.size.width, height: box.size.height), layer: layer ?? draw.layer)
  }

  private func heading(_ text: String, _ x: CGFloat, _ y: CGFloat, _ draw: Draw) {
    place(kit.label(text, kit.theme.smallText, ink: .muted, width: kit.labelWidth(text, kit.theme.smallText), height: 16), x, y, draw)
  }

  private func renderPage(_ draw: Draw) {
    let model = self.model
    heading("Buttons", 24, 58, draw)
    var x: CGFloat = 24
    let save = kit.button("c-save", "Save") { model.saves += 1 }
    place(save, x, 74, draw); x += save.size.width + 8
    let load = kit.button("c-load", "Load", wait: {
      try? await Task.sleep(nanoseconds: 250_000_000)
      model.loads += 1
    })
    place(load, x, 74, draw); x += load.size.width + 8
    let delete = kit.button("c-delete", "Delete", variant: .danger, isDisabled: true) { model.last = "delete" }
    place(delete, x, 74, draw); x += delete.size.width + 8
    let quiet = kit.button("c-quiet", "Quiet", variant: .quiet) { model.last = "quiet" }
    place(quiet, x, 74, draw); x += quiet.size.width + 8
    let icon = kit.button("c-icon", "", variant: .icon, icon: Symbol("plus", size: 12), label: "Add") { model.last = "plus" }
    place(icon, x, 74, draw)
    place(kit.label("Saved \(model.saves) times, loaded \(model.loads) times · \(model.last)", width: 520, height: 16),
          24, 108, draw)

    heading("Segmented", 24, 134, draw)
    let seg = kit.segmented("c-align", [Segment("left", "Left"), Segment("center", "Center"), Segment("right", "Right")],
                            value: Control(model, \.align), label: "Layout")
    place(seg, 24, 150, draw)

    heading("Checkbox and switch", 24, 190, draw)
    let sub = kit.checkbox("c-sub", "Subscribe", isOn: Control(model, \.subscribe))
    place(sub, 24, 206, draw)
    let sync = kit.switchControl("c-sync", isOn: Control(model, \.sync), label: "Sync")
    place(sync, 170, 204, draw)
    place(kit.label("Sync", width: 40, height: 16), 212, 205, draw)

    heading("Slider", 24, 238, draw)
    let volume = kit.slider("c-volume", value: Control(model, \.volume), in: 0...100, label: "Volume")
    place(volume, 24, 254, draw)
    place(kit.label(String(format: "%.0f", model.volume), width: 40, height: 16), 212, 259, draw)

    heading("Text fields", 24, 294, draw)
    let error = model.email.isEmpty || model.email.contains("@") ? nil : "Enter a valid email"
    let email = kit.textField("c-email", Control(model, \.email), label: "Email", placeholder: "you@example.com",
                              help: "We only use this for receipts.", error: error, width: 240)
    place(email, 24, 310, draw)
    let search = kit.textField("c-search", Control(model, \.search), label: "Search", placeholder: "Search",
                               isSearch: true, width: 240, showsLabel: false)
    place(search, 24, 392, draw)

    heading("Select", 300, 294, draw)
    let period = kit.select("c-period", Control(model, \.period), [SelectOption("week", "Week"), SelectOption("month", "Month"),
                                                                  SelectOption("year", "Year")], label: "Period",
                            width: 180)
    place(period, 300, 310, draw)

    heading("Menu, popover and tooltip", 300, 238, draw)
    let menu = kit.menu("c-menu", "Actions", items: [
      MenuItem("new", label: "New"), MenuItem("open", label: "Open"), MenuItem("remove", label: "Remove", isDestructive: true),
    ]) { key in model.last = key }
    place(menu, 300, 254, draw)
    let popover = kit.popover("c-filters", "Filters", isOpen: Control(model, \.filtersOpen)) {
      Box(.column, gap: 8, align: .start, [
        self.kit.checkbox("c-pop-hidden", "Show hidden", isOn: Control(model, \.showHidden)),
        self.kit.slider("c-pop-size", value: Control(model, \.volume), in: 0...100, label: "Size"),
      ])
    }
    place(popover, 400, 254, draw)
    let tip = kit.tooltip("c-tip", "Rows you archived are still searchable.")
    place(tip, 480, 254, draw)

    heading("Dialog and toast", 24, 438, draw)
    var bx: CGFloat = 24
    let openDialog = kit.button("c-open-dialog", "Open dialog", variant: .primary) { model.dialogOpen = true }
    place(openDialog, bx, 454, draw); bx += openDialog.size.width + 8
    let toastButton = kit.button("c-toast", "Show toast") {
      self.kit.toast("File moved", action: ToastButton("Undo") { model.last = "undo" })
    }
    place(toastButton, bx, 454, draw); bx += toastButton.size.width + 8
    let confirm = kit.button("c-confirm", "Confirm…", variant: .danger, wait: {
      let ok = await self.kit.confirm("Delete invoice?", message: "You can't undo this.", action: .danger("Delete"))
      model.last = ok ? "confirmed" : "cancelled"
    })
    place(confirm, bx, 454, draw)
    _ = kit.dialog("c-dialog", isOpen: Control(model, \.dialogOpen), title: "Delete invoice?",
                   message: "You can't undo this.", actions: [.cancel, .danger("Delete") { model.dialogPresses += 1 }])

    heading("Scroll area", 340, 356, draw)
    let scroll = kit.scrollArea("c-scroll", height: 140, width: 260, label: "Rows") {
      Box(.column, gap: 2, align: .start, (0..<12).map { index in
        self.kit.label("Row \(index + 1)", width: 220, height: 24)
      })
    }
    place(scroll, 340, 372, draw)
  }
}
