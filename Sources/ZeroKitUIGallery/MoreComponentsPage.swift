import CoreGraphics
import ZeroKitComponents
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

/// The later ready-made components: tabs, radio group, toggle and badges, and popups opened from inside popups.
@MainActor final class MoreComponentsPage {
  final class Model {
    var tab: String? = "overview"
    var size: String? = "medium"
    var bold = false
    static let under = "Under the popup"
    var under = Model.under
    var plain = false
    var version = 1
    var ran = 0
    var fine = 0.5
    var isNestOpen = false
    var isAsking = false
    var nested = "one"
    var nestedRan = "nothing"
  }

  let model = Model()
  let kit: Kit
  private let ui: ZeroKitRenderer
  private let rawBadge: PrimitiveInstance<BadgeOptions, BadgeState, Void, BadgeSlots>

  init(ui: ZeroKitRenderer) {
    self.ui = ui
    kit = Kit(ui: ui)
    rawBadge = badge.make(id: "m-raw-badge", host: ui.runtime, options: BadgeOptions("Raw"))
  }

  func render(_ draw: Draw) {
    kit.render(draw.ctx, viewport: draw.ctx.viewportPt) {
      renderPage(draw)
    }
  }

  private func place(_ box: KitBox, _ x: CGFloat, _ y: CGFloat, _ draw: Draw) {
    kit.draw(box, in: CGRect(x: x, y: y, width: box.size.width, height: box.size.height), layer: draw.layer)
  }

  private func heading(_ text: String, _ x: CGFloat, _ y: CGFloat, _ draw: Draw) {
    place(kit.label(text, kit.theme.smallText, ink: .muted, width: kit.labelWidth(text, kit.theme.smallText), height: 16), x, y, draw)
  }

  private func lines(_ count: Int) -> [KitBox] {
    (0..<count).map { _ in kit.label(model.under, width: 220) }
  }

  private func renderNewest(_ draw: Draw) {
    let model = self.model
    heading("Told by value", 300, 150, draw)
    place(kit.checkbox("m-plain", "Plain value", isOn: Control(value: model.plain, onChange: { value, _ in model.plain = value })), 300, 168, draw)
    let version = model.version
    place(kit.menu("m-newest", "Newest", items: [MenuItem("run", label: "Run")]) { _ in model.ran = version }, 420, 164, draw)
    place(kit.slider("m-fine", value: Control(model, \.fine), in: 0...1, step: 0.05, label: "Fine"), 300, 200, draw)
  }

  private func renderNested(_ draw: Draw) {
    let model = self.model
    let choices = [SelectOption("one", "One"), SelectOption("two", "Two"), SelectOption("three", "Three")]
    heading("Popups in popups", 300, 240, draw)
    place(kit.popover("m-nest", "Popover", isOpen: Control(model, \.isNestOpen)) { [self] in
      let bar = Box(.row, gap: 8, align: .start, [
        kit.menu("m-nest-menu", "Menu", items: [MenuItem("first", label: "First"), MenuItem("second", label: "Second")]) { model.nestedRan = $0 },
        kit.select("m-nest-select", Control(model, \.nested), choices, label: "Choice", width: 120),
      ])
      return Box(.column, gap: 8, align: .start, [bar] + lines(4))
    }, 300, 256, draw)
    place(kit.button("m-ask", "Dialog") { model.isAsking = true }, 400, 256, draw)
    kit.dialog("m-ask-dialog", isOpen: Control(model, \.isAsking), title: "Choose one", message: "The list opens above the dialog.") { [self] in
      Box(.column, gap: 8, align: .start, [kit.select("m-ask-select", Control(model, \.nested), choices, label: "Choice", width: 180)] + lines(4))
    }
  }

  private func renderPage(_ draw: Draw) {
    let model = self.model
    renderNewest(draw)
    renderNested(draw)
    heading("Tabs", 24, 64, draw)
    let tabs = kit.tabs("m-tabs", [Segment("overview", "Overview"), Segment("details", "Details"), Segment("activity", "Activity")],
                        value: Control(model, \.tab), label: "Sections") { selected in
      Box(.column, gap: 4, align: .start, [
        self.kit.label("The \(selected) panel", width: 260, height: 22),
        self.kit.label("Its content changes with the chosen tab.", self.kit.theme.smallText, ink: .muted, width: 260, height: 16),
      ])
    }
    place(tabs, 24, 80, draw)

    heading("Radio group", 24, 180, draw)
    let radio = kit.radioGroup("m-size", [Segment("small", "Small"), Segment("medium", "Medium"), Segment("large", "Large")],
                               value: Control(model, \.size), label: "Size")
    place(radio, 24, 196, draw)

    heading("Toggle", 24, 286, draw)
    let bold = kit.toggle("m-bold", "Bold", isOn: Control(model, \.bold))
    place(bold, 24, 302, draw)

    heading("Badges", 300, 64, draw)
    var x: CGFloat = 300
    for (key, title, tone) in [("draft", "Draft", BadgeTone.neutral), ("paid", "Paid", .success),
                               ("overdue", "Overdue", .danger), ("new", "New", .accent)] {
      let badge = kit.badge("m-badge-\(key)", title, tone: tone)
      place(badge, x, 84, draw)
      x += badge.size.width + 6
    }
    let rawFrame = CGRect(x: 300, y: 110, width: 44, height: 18)
    ui.part(rawBadge.part(\.root), frame: rawFrame) { look in
      let ctx = draw.ctx
      var fill = ctx.palette.textSecondary
      fill.w = 0.16
      Surface.pill(ctx, rawFrame, fill: fill, hairline: .init(ctx.palette.border, width: 0.6), layer: draw.layer)
      Surface.centredLabel(ctx, rawBadge.state.label, TextStyle(.semibold, 11), in: rawFrame, color: ctx.palette.textSecondary,
                           opacity: look.isDisabled ? 0.4 : 1, layer: draw.layer)
    }
  }
}
