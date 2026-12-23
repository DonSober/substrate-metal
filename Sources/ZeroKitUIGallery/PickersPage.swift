import CoreGraphics
import Foundation
import ZeroKitUI
import ZeroKitUIAdapter

/// An autocomplete, a date picker, a calendar, a drawer, avatars and separators.
@MainActor final class PickersPage {
  typealias CalendarInstance = PrimitiveInstance<CalendarOptions, CalendarState, CalendarApi, CalendarSlots>
  typealias AvatarInstance = PrimitiveInstance<AvatarOptions, AvatarState, AvatarApi, AvatarSlots>
  typealias SeparatorInstance = PrimitiveInstance<SeparatorOptions, SeparatorState, Void, SeparatorSlots>

  let ui: ZeroKitRenderer
  let fruit: PrimitiveInstance<AutocompleteOptions, AutocompleteState, AutocompleteApi, AutocompleteSlots>
  let due: PrimitiveInstance<DatePickerOptions, DatePickerState, DatePickerApi, DatePickerSlots>
  let stay: CalendarInstance
  let details: PrimitiveInstance<DrawerOptions, DialogState, DrawerApi, DrawerSlots>
  let people: [AvatarInstance]
  let line, bar: SeparatorInstance
  private(set) var searches: [String] { get { log.searches } set { log.searches = newValue } }
  private let log = Log()
  private final class Log { var searches: [String] = [] }
  private struct Missing: Error {}

  private static let today = PlainDate(2026, 12, 22)
  private static let cell = CGSize(width: 32, height: 28)

  init(ui: ZeroKitRenderer) {
    self.ui = ui
    let host = ui.runtime, log = log
    let leaves = PopupOptions(animation: .init(enter: 0.14, exit: 0.14))
    fruit = autocomplete.make(id: "search", host: host, options: AutocompleteOptions(
      [ListEntry](labels: ["Apple", "Apricot", "Banana", "Cherry", "Peach", "Plum"])) {
        $0.label = "Fruit"
        $0.placeholder = "Search fruit"
        $0.completesInline = true
        $0.popup = leaves
        $0.onSubmit = { log.searches.append($0) }
      })
    func dates(_ mode: CalendarMode) -> CalendarOptions {
      CalendarOptions {
        $0.mode = mode
        $0.today = Self.today
        $0.locale = Locale(identifier: "en_US")
        $0.min = PlainDate(2026, 11, 10)
        $0.hasFixedWeeks = true
      }
    }
    due = datePicker.make(id: "due", host: host, options: DatePickerOptions(calendar: dates(.single)) {
      $0.label = "Due date"
      $0.popup = leaves
    })
    var range = dates(.range)
    range.isUnavailable = { $0 == PlainDate(2026, 12, 25) }
    stay = calendar.make(id: "stay", host: host, options: range)
    var sheet = DrawerOptions()
    sheet.sheet.snapPoints = [.points(150), .content]
    details = drawer.make(id: "details", host: host, options: sheet)
    people = [("Ada Lovelace", "ada"), ("Grace Hopper", "missing"), ("Alan Turing", nil)].map { name, source in
      avatar.make(id: "avatar-\(name.prefix(1))-\(name.split(separator: " ")[1])", host: host, options: AvatarOptions(
        source: source, load: { if $0 == "missing" { throw Missing() } }) { $0.label = name })
    }
    line = separator.make(id: "line", host: host, options: SeparatorOptions())
    bar = separator.make(id: "bar", host: host, options: SeparatorOptions(.vertical, isDecorative: true))
  }

  /// Opens the date picker on a chosen day beside a picked range, or the drawer, for a snapshot.
  func show(drawer: Bool) {
    stay.api.setValue([PlainDate(2026, 12, 14), PlainDate(2026, 12, 18)])
    if drawer {
      details.api.open()
    } else {
      due.api.calendar.api.setValue([PlainDate(2026, 12, 29)])
      due.api.open()
    }
  }

  func render(_ draw: Draw) {
    renderAutocomplete(draw)
    renderDatePicker(draw)
    draw.string("Range", x: 24, y: 130, muted: true)
    renderCalendar(draw, stay, at: CGPoint(x: 24, y: 142))
    renderAvatars(draw)
    ui.part(details.part(\.trigger, "", .init()), frame: CGRect(280, 300, 130, 28)) { draw.button($0, "Open drawer") }
  }

  private func renderAutocomplete(_ draw: Draw) {
    let api = fruit.api, box = CGRect(24, 80, 224, 28)
    ui.part(fruit.part(\.root), frame: box) { _ in
      draw.text(fruit.part(\.label), "Fruit", at: CGPoint(x: 24, y: 68), width: 100, muted: true)
      ui.textEditor(fruit.part(\.input), frame: box, text: api.text, selection: api.completion, trailingInsetPt: 44) { api.setText($0) }
      ui.part(fruit.part(\.clear), frame: CGRect(box.maxX - 42, box.minY + 4, 18, 20)) {
        draw.string("x", x: $0.frame.minX + 6, y: $0.frame.midY - 1, size: 12)
      }
      ui.part(fruit.part(\.trigger), frame: CGRect(box.maxX - 22, box.minY + 4, 18, 20)) {
        draw.string("▾", x: $0.frame.minX + 4, y: $0.frame.midY, size: 12)
      }
    }
  }

  private func renderDatePicker(_ draw: Draw) {
    draw.string("Date picker", x: 280, y: 68, muted: true)
    ui.part(due.part(\.trigger, "", .init()), frame: CGRect(280, 80, 190, 28)) { draw.button($0, due.api.text) }
    ui.part(due.part(\.clear), frame: CGRect(478, 80, 60, 28)) { draw.button($0, "Clear") }
  }

  private func renderAvatars(_ draw: Draw) {
    draw.string("Avatar", x: 280, y: 160, muted: true)
    for (index, person) in people.enumerated() {
      let frame = CGRect(280 + CGFloat(index) * 52, 172, 40, 40)
      let initials = (person.options.label ?? "").split(separator: " ").map { String($0.prefix(1)) }.joined()
      ui.part(person.part(\.root), frame: frame) { _ in
        // The picture is the app's to draw. A plain disc stands in here.
        ui.part(person.part(\.image), frame: frame) { draw.fill($0.frame, draw.colors.accent, radius: 20) }
        ui.part(person.part(\.fallback), frame: frame) { look in
          draw.fill(look.frame, draw.colors.borderStrong, radius: 20)
          draw.string(initials, x: look.frame.minX + 11, y: look.frame.midY)
        }
      }
    }
    draw.string("Separator", x: 280, y: 240, muted: true)
    ui.part(line.part(\.root), frame: CGRect(280, 254, 396, 1)) { draw.fill($0.frame, draw.colors.borderStrong) }
    draw.string("Docs", x: 280, y: 272)
    ui.part(bar.part(\.root), frame: CGRect(330, 263, 1, 18)) { draw.fill($0.frame, draw.colors.borderStrong) }
    draw.string("Source", x: 344, y: 272)
  }

  private func renderCalendar(_ draw: Draw, _ instance: CalendarInstance, at origin: CGPoint) {
    let api = instance.api, cell = Self.cell, width = cell.width * 7
    ui.part(instance.part(\.root), frame: CGRect(origin.x, origin.y, width, 52 + cell.height * 6)) { _ in
      ui.part(instance.part(\.previous), frame: CGRect(origin.x, origin.y, 28, 24)) { draw.box($0, "‹", inset: 10) }
      ui.part(instance.part(\.heading), frame: CGRect(origin.x + 34, origin.y, width - 68, 24)) {
        draw.string(api.title, x: $0.frame.minX + ($0.frame.width - draw.width(api.title)) / 2, y: $0.frame.midY)
      }
      ui.part(instance.part(\.next), frame: CGRect(origin.x + width - 28, origin.y, 28, 24)) { draw.box($0, "›", inset: 10) }
      let top = origin.y + 52
      ui.part(instance.part(\.grid), frame: CGRect(origin.x, origin.y + 28, width, 24 + cell.height * 6)) { _ in
        for (column, weekday) in api.weekdays.enumerated() {
          let frame = CGRect(origin.x + CGFloat(column) * cell.width, origin.y + 30, cell.width, 18)
          ui.part(instance.part(\.weekday, String(weekday.day)), frame: frame) {
            draw.string(String(weekday.short.prefix(2)), x: $0.frame.minX + 9, y: $0.frame.midY, muted: true, size: 11)
          }
        }
        for (row, week) in api.weeks.enumerated() {
          for (column, date) in week.enumerated() {
            let frame = CGRect(origin.x + CGFloat(column) * cell.width, top + CGFloat(row) * cell.height, cell.width, cell.height)
            ui.part(instance.part(\.day, date.description), frame: frame) { renderDay(draw, $0, api.day(date), date.day) }
          }
        }
      }
    }
  }

  private func renderDay(_ draw: Draw, _ look: PartVisuals, _ day: CalendarDay, _ number: Int) {
    let box = look.frame.insetBy(dx: 2, dy: 2)
    let isEnd = day.isSelected && !day.isInRange
    if isEnd { draw.fill(box, draw.colors.accent, radius: 6) }
    else if day.isInRange { draw.fill(look.frame.insetBy(dx: 0, dy: 2), draw.colors.surfaceSubtle) }
    else if look.isHovered, !day.isDisabled { draw.fill(box, draw.colors.surfaceSubtle, radius: 6) }
    if day.isToday, !isEnd { draw.fill(CGRect(box.midX - 2, box.maxY - 4, 4, 3), draw.colors.accent, radius: 1) }
    let text = String(number)
    draw.string(text, x: box.midX - draw.width(text, size: 12) / 2, y: box.midY,
                muted: day.isOutside || day.isDisabled || day.isUnavailable, size: 12, color: isEnd ? SIMD4(1, 1, 1, 1) : nil)
    if day.isUnavailable { draw.fill(CGRect(box.minX + 6, box.midY, box.width - 12, 1), draw.colors.textMuted) }
    draw.ring(box, look.showsFocus, radius: 6)
  }

  func renderPopups(_ draw: Draw, _ viewport: CGSize) {
    var draw = draw
    draw.layer = .glassChrome
    renderSuggestions(draw)
    if let place = due.api.position(for: CGSize(width: 240, height: 236)) {
      ui.part(due.part(\.content), frame: place.frame, z: 200) { look in
        draw.panel(look.frame)
        renderCalendar(draw, due.api.calendar, at: CGPoint(x: look.frame.minX + 8, y: look.frame.minY + 8))
      }
    }
    renderDrawer(draw, viewport)
  }

  private func renderSuggestions(_ draw: Draw) {
    let api = fruit.api, row: CGFloat = 28
    let height = CGFloat(max(1, api.listbox.count)) * row + 8
    guard let place = api.position(for: CGSize(width: 224, height: height)) else { return }
    ui.part(fruit.part(\.content), frame: place.frame, z: 200) { look in
      draw.panel(look.frame)
      if api.isEmpty {
        ui.part(fruit.part(\.empty), frame: CGRect(look.frame.minX + 4, look.frame.minY + 4, look.frame.width - 8, row)) {
          draw.string("No matches", x: $0.frame.minX + 8, y: $0.frame.midY, muted: true)
        }
      }
      for (index, entry) in api.entries.enumerated() {
        guard case .item(let item) = entry else { continue }
        let frame = CGRect(look.frame.minX + 4, look.frame.minY + 4 + CGFloat(index) * row, look.frame.width - 8, row)
        ui.part(fruit.part(\.item, item.key), frame: frame) { row in
          if api.isHighlighted(item.key) { draw.fill(row.frame, draw.colors.surfaceSubtle, radius: 6) }
          draw.string(item.label, x: row.frame.minX + 8, y: row.frame.midY)
        }
      }
    }
  }

  private func renderDrawer(_ draw: Draw, _ viewport: CGSize) {
    guard details.state.popup.isMounted else { return }
    let api = details.api
    ui.part(details.part(\.backdrop), frame: CGRect(origin: .zero, size: viewport), z: 100) {
      draw.fill($0.frame, SIMD4(0, 0, 0, 0.3 * Float(api.progress)))
    }
    let frame = api.layout(size: CGSize(width: viewport.width, height: 280), in: CGRect(origin: .zero, size: viewport))
    ui.part(details.part(\.content), frame: frame, z: 101) { look in
      draw.panel(look.frame)
      ui.part(details.part(\.handle), frame: CGRect(look.frame.midX - 30, look.frame.minY + 6, 60, 16)) { handle in
        draw.fill(CGRect(handle.frame.midX - 18, handle.frame.midY - 2, 36, 4), draw.colors.borderStrong, radius: 2)
        draw.ring(handle.frame, handle.showsFocus)
      }
      draw.text(details.part(\.title), "Shipment", at: CGPoint(x: look.frame.minX + 24, y: look.frame.minY + 44), width: 300)
      draw.text(details.part(\.description), "Drag up for more, or swipe down to close.",
                at: CGPoint(x: look.frame.minX + 24, y: look.frame.minY + 68), width: 400, muted: true)
      ui.part(details.part(\.close, "done", .init()), frame: CGRect(look.frame.minX + 24, look.frame.minY + 92, 80, 28)) {
        draw.button($0, "Done")
      }
    }
  }
}
