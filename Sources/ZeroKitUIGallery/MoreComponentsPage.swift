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
    var isStarred = false
    var days: [PlainDate] = []
    var side: String? = "left"
    var isGlass = true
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
    kit.render(draw.ctx) {
      renderPage(draw)
    }
  }

  private func place(_ box: KitBox, _ x: CGFloat, _ y: CGFloat, _ draw: Draw) {
    kit.draw(box, in: CGRect(x: x, y: y, width: box.size.width, height: box.size.height))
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

  /// What the kit hasn't got, made of what it's made of, and a part of the page with looks of its own.
  private func renderOwn(_ draw: Draw) {
    let model = self.model
    heading("Your own", 300, 300, draw)
    let finish = model.isGlass ? Finish.glass : .flat
    let sides = kit.themed(kit.segmented("m-side", [Segment("left", "Left"), Segment("right", "Right")], value: Control(model, \.side), label: "Side")) { $0.finish = finish }
    place(Box(.row, gap: 10, [
      kit.star("m-star", isOn: Control(model, \.isStarred)),
      kit.dayButton("m-day", "Pick a day", Control(model, \.days)),
      sides,
    ]), 300, 316, draw)
  }

  private func renderPage(_ draw: Draw) {
    let model = self.model
    renderOwn(draw)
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
      Surface.pill(ctx, rawFrame, fill: fill, hairline: .init(ctx.palette.border, width: 0.6))
      Surface.centredLabel(ctx, rawBadge.state.label, TextStyle(.semibold, 11), in: rawFrame, color: ctx.palette.textSecondary,
                           opacity: look.isDisabled ? 0.4 : 1)
    }
  }
}

extension Style {
  fileprivate static let star = Style("star") {
    $0.padding(x: 9, y: 0)
    $0.gap = 6
    $0.height = 26
    $0.radius = 8
    $0.fill = .surface
    $0.border = .border
    $0.ink = .muted
    $0.hover { $0.fill = .subtle; $0.ink = .secondary }
    $0.pressed { $0.scale = 0.95 }
    $0.on { $0.fill = .accentSoft; $0.border = .accent; $0.ink = .accent }
  }

  fileprivate static let day = Style("day") {
    $0.width = 28
    $0.height = 26
    $0.radius = 8
    $0.hover { $0.fill = .subtle }
    $0.on { $0.fill = .accentSoft }
  }
  fileprivate static let dayOutside = day.with("dayOutside") { $0.ink = .muted }
}

extension Kit {
  /// A control of your own: a primitive from `keeper`, a style, and what's in it.
  fileprivate func star(_ id: String, isOn: Control<Bool>) -> KitBox {
    row(.star, keeper.toggle(id, isOn.checked, label: "Star").part(\.root), isOn: isOn.start) {
      icon(isOn.start ? "star.fill" : "star", size: 12)
      label("Star")
    }
  }

  /// A popup of your own, on a primitive `keeper` has no method for.
  fileprivate func dayButton(_ id: String, _ title: String, _ days: Control<[PlainDate]>) -> KitBox {
    let picker = keeper.keep(id, datePicker, shape: title, input: days) { latest in
      DatePickerOptions(calendar: CalendarOptions(value: latest.control { $0 }) { $0.today = PlainDate(2026, 10, 14) }) { $0.placeholder = title }
    }
    let face = ButtonFace(title: picker.api.text, icon: Symbol("calendar", size: 12))
    return attached(button(picker.part(\.trigger, "", .init(label: title)), face, theme[button: .standard])) { [self] _, _ in
      popup(id, picker.api.popup, picker.part(\.content), position: { picker.api.position(for: $0) }) { month(picker.api.calendar) }
    }
  }

  private func month(_ calendar: PrimitiveInstance<CalendarOptions, CalendarState, CalendarApi, CalendarSlots>) -> KitBox {
    column {
      for week in calendar.api.weeks {
        row {
          for date in week {
            let day = calendar.api.day(date)
            stack(day.isOutside ? .dayOutside : .day, calendar.part(\.day, date.description), isOn: day.isSelected) { label(String(date.day)) }
          }
        }
      }
    }
  }
}
