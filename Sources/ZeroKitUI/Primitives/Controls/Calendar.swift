// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/calendar/{calendar,calendar-api,calendar-model}.ts and foundation/date/{plain-date,week}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. One month at a time, choosing one date or a range: no several
// dates, month and year selects, several months side by side or limits on a range's length.

import Foundation

/// A date on the Gregorian calendar, with no time or time zone.
public struct PlainDate: Hashable, Comparable, Sendable, CustomStringConvertible {
  public let year: Int, month: Int, day: Int

  /// A day or month past the end carries over, so January 32 is February 1.
  public init(_ year: Int, _ month: Int, _ day: Int) {
    let date = Self.gregorian.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? .distantPast
    self.init(date, in: Self.gregorian.timeZone)
  }
  public init(_ date: Date, in timeZone: TimeZone = .current) {
    var calendar = Self.gregorian
    calendar.timeZone = timeZone
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    year = parts.year ?? 1
    month = parts.month ?? 1
    day = parts.day ?? 1
  }
  /// Reads "2026-12-22", which is also its `description`.
  public init?(_ text: String) {
    let parts = text.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    self.init(parts[0], parts[1], parts[2])
    guard description == text else { return nil }
  }

  static let gregorian: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
  }()

  public static var today: PlainDate { PlainDate(Date()) }
  /// Noon UTC on it, for formatting.
  public var date: Date { Self.gregorian.date(from: DateComponents(year: year, month: month, day: day, hour: 12))! }
  public var description: String { String(format: "%04d-%02d-%02d", year, month, day) }
  /// From 0 for Sunday.
  public var weekday: Int { Self.gregorian.component(.weekday, from: date) - 1 }
  public var firstOfMonth: PlainDate { PlainDate(year, month, 1) }
  public var daysInMonth: Int { Self.gregorian.range(of: .day, in: .month, for: date)!.count }
  public func adding(days: Int) -> PlainDate { PlainDate(year, month, day + days) }
  /// The same day that many months on, or the month's last day when it has no such day.
  public func adding(months: Int) -> PlainDate {
    let first = PlainDate(year, month + months, 1)
    return PlainDate(first.year, first.month, min(day, first.daysInMonth))
  }
  public static func < (a: PlainDate, b: PlainDate) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }

  /// Written for a reader, like "Dec 22, 2026" with the template "MMMdyyyy".
  public func formatted(_ template: String = "MMMdyyyy", locale: Locale = .current) -> String {
    Formatters.shared.formatter(template, locale).string(from: date)
  }
}

/// One formatter for each template and locale asked for. A calendar names its 42 days at every render, and making
/// a formatter costs far more than using one.
private final class Formatters: @unchecked Sendable {
  static let shared = Formatters()
  private let lock = NSLock()
  private var made: [String: DateFormatter] = [:]

  func formatter(_ template: String, _ locale: Locale) -> DateFormatter {
    let key = template + "|" + locale.identifier
    lock.lock()
    defer { lock.unlock() }
    if let found = made[key] { return found }
    let formatter = DateFormatter()
    formatter.locale = locale
    formatter.calendar = PlainDate.gregorian
    formatter.timeZone = PlainDate.gregorian.timeZone
    formatter.setLocalizedDateFormatFromTemplate(template)
    made[key] = formatter
    return formatter
  }
}

public enum CalendarMode: Sendable, Hashable {
  case single
  /// A start and an end, picked one after the other.
  case range
}

public struct CalendarOptions {
  public var mode = CalendarMode.single
  /// The chosen date, or a range's start and end. Empty for none.
  public var value: Control<[PlainDate]>
  /// A day of the month to show. Starts as the value's, else today's.
  public var month = Control<PlainDate?>(initial: nil)
  public var min: PlainDate?
  public var max: PlainDate?
  /// Dates that can't be picked. They still take focus, so keyboard users hear them.
  public var isUnavailable: @MainActor (PlainDate) -> Bool = { _ in false }
  /// Whether a range may hold unavailable dates.
  public var allowsUnavailableInRange = false
  public var isDisabled = false
  public var isReadOnly = false
  /// Whether pressing the chosen date again clears it, choosing one.
  public var isDeselectable = false
  /// The first day of the week, 0 for Sunday. The locale's when nil.
  public var weekStartsOn: Int?
  /// Every month shows six weeks, so the height doesn't change.
  public var hasFixedWeeks = false
  public var showsOutsideDays = true
  public var today = PlainDate.today
  public var locale = Locale.current

  public init(value: Control<[PlainDate]> = Control(initial: []), _ configure: (inout CalendarOptions) -> Void = { _ in }) {
    self.value = value
    configure(&self)
  }
}

public struct CalendarState: Equatable {
  public internal(set) var value: [PlainDate]
  /// The first of the month shown. Always set; optional to match the option that controls it.
  public internal(set) var month: PlainDate?
  /// The day with the Tab stop.
  public internal(set) var focused: PlainDate
  /// A range's start while its end is being picked.
  public internal(set) var anchor: PlainDate?
  var hovered: PlainDate?
}

/// How one day shows.
public struct CalendarDay: Equatable, Sendable {
  public var isSelected = false
  public var isRangeStart = false
  public var isRangeEnd = false
  /// Between a range's ends, or what they'd be if this were picked.
  public var isInRange = false
  public var isToday = false
  /// In the month before or after.
  public var isOutside = false
  /// Outside `min` and `max`.
  public var isDisabled = false
  public var isUnavailable = false
}

@MainActor public final class CalendarApi {
  private let context: PrimitiveContext<CalendarOptions, CalendarState>
  private var refocus: Cleanup?
  /// Hears a choice that's complete, like a date picker's that closes on it.
  var onPick: (@MainActor (InputEvent?) -> Void)?

  init(_ context: PrimitiveContext<CalendarOptions, CalendarState>) {
    self.context = context
    context.onDestroy { [weak self] in self?.refocus?() }
    context.onDestroy(context.store.subscribe { [weak context] old, new in
      // A value set from outside is what shows and takes focus.
      guard old.value != new.value, let first = new.value.first, let context else { return }
      if new.anchor != nil { context.store.update { $0.anchor = nil } }
      if !new.value.contains(new.focused) { context.store.update { $0.focused = first } }
    })
  }

  private var state: CalendarState { context.state }
  private var options: CalendarOptions { context.options }

  // MARK: For callers

  public var value: [PlainDate] { state.value }
  public var locale: Locale { options.locale }
  /// The first of the month shown.
  public var month: PlainDate { state.month ?? options.today.firstOfMonth }
  /// Like "December 2026".
  public var title: String { month.formatted("MMMMyyyy", locale: options.locale) }

  private var weekStart: Int {
    if let start = options.weekStartsOn { return ((start % 7) + 7) % 7 }
    var calendar = Calendar(identifier: .gregorian)
    calendar.locale = options.locale
    return calendar.firstWeekday - 1
  }

  /// The columns, in order: each weekday's number, with its short and full names.
  public var weekdays: [(day: Int, short: String, name: String)] {
    let formatter = DateFormatter()
    formatter.locale = options.locale
    let short = formatter.shortStandaloneWeekdaySymbols!, long = formatter.standaloneWeekdaySymbols!
    return (0..<7).map { (weekStart + $0) % 7 }.map { ($0, short[$0], long[$0]) }
  }

  /// The month's rows of seven days, with the ones that fill them out. Render each with the `day` part,
  /// keyed by its `description`; skip the outside ones when `showsOutsideDays` is off.
  public var weeks: [[PlainDate]] {
    let first = self.month
    let lead = (first.weekday - weekStart + 7) % 7
    let rows = options.hasFixedWeeks ? 6 : (lead + first.daysInMonth + 6) / 7
    return (0..<rows).map { row in (0..<7).map { first.adding(days: row * 7 + $0 - lead) } }
  }

  public func day(_ date: PlainDate) -> CalendarDay {
    var day = CalendarDay()
    day.isToday = date == options.today
    day.isOutside = date.firstOfMonth != month
    day.isDisabled = options.isDisabled || isOutOfBounds(date)
    day.isUnavailable = options.isUnavailable(date)
    switch options.mode {
    case .single: day.isSelected = state.value.first == date
    case .range:
      var ends = state.value.count == 2 ? (state.value[0], state.value[1]) : nil
      if let anchor = state.anchor {
        let other = state.hovered ?? state.focused
        ends = (min(anchor, other), max(anchor, other))
      }
      if let (start, end) = ends {
        day.isRangeStart = date == start
        day.isRangeEnd = date == end
        day.isInRange = date > start && date < end
        day.isSelected = date >= start && date <= end
      }
    }
    return day
  }

  public var canGoBack: Bool { !options.isDisabled && (options.min.map { month > $0.firstOfMonth } ?? true) }
  public var canGoForward: Bool { !options.isDisabled && (options.max.map { month < $0.firstOfMonth } ?? true) }
  /// Turns to the month before or after.
  public func turn(_ months: Int, event: InputEvent? = nil) {
    guard months < 0 ? canGoBack : canGoForward else { return }
    show(month.adding(months: months), reason: .imperative, event: event)
  }

  @discardableResult public func setValue(_ value: [PlainDate], reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    context.change(\.value, \.value, to: value, reason: reason, event: event)
  }

  /// What a press on a day does.
  public func pick(_ date: PlainDate, event: InputEvent? = nil) {
    guard !options.isDisabled, !options.isReadOnly, !isOutOfBounds(date), !options.isUnavailable(date) else { return }
    switch options.mode {
    case .single:
      let isClear = options.isDeselectable && state.value.first == date
      if state.value == [date], !isClear { onPick?(event) }
      else if setValue(isClear ? [] : [date], reason: .itemPress, event: event), !isClear { onPick?(event) }
    case .range:
      guard let anchor = state.anchor else {
        context.store.update { $0.anchor = date }
        return
      }
      let (start, end) = (min(anchor, date), max(anchor, date))
      if !options.allowsUnavailableInRange {
        var next = start
        while next < end {
          if options.isUnavailable(next) { return }
          next = next.adding(days: 1)
        }
      }
      context.store.update { $0.anchor = nil }
      if setValue([start, end], reason: .itemPress, event: event) { onPick?(event) }
    }
  }

  // MARK: Focus and keys

  private func isOutOfBounds(_ date: PlainDate) -> Bool {
    options.min.map { date < $0 } ?? false || options.max.map { date > $0 } ?? false
  }

  private func show(_ target: PlainDate, reason: ChangeReason, event: InputEvent?) {
    let first = target.firstOfMonth
    guard first != month else { return }
    if context.change(\.month, \.month, to: first, reason: reason, event: event) {
      // The Tab stop stays in view.
      if state.focused.firstOfMonth != month {
        let months = (month.year - state.focused.year) * 12 + month.month - state.focused.month
        context.store.update { $0.focused = clamped($0.focused.adding(months: months)) }
      }
    }
  }

  private func clamped(_ date: PlainDate) -> PlainDate {
    var date = date
    if let min = options.min { date = Swift.max(date, min) }
    if let max = options.max { date = Swift.min(date, max) }
    return date
  }

  private func move(to date: PlainDate, event: InputEvent) {
    let date = clamped(date)
    context.store.update {
      $0.focused = date
      $0.hovered = nil
    }
    show(date, reason: .listNavigation, event: event)
    let ref = context.ref("day", date.description)
    refocus?()
    refocus = nil
    if context.host.part(ref) != nil {
      context.host.focus(ref)
      return
    }
    // Its month isn't drawn yet, and focus still sits on a day that may stay.
    var tries = 0
    refocus = context.host.onFrame { [weak host = context.host] _ in
      guard let host else { return false }
      tries += 1
      return !host.focus(ref) && tries < 10
    }
  }

  func focusChanged(_ date: PlainDate, _ input: FocusInput) {
    if input.isFocused, state.focused != date { context.store.update { $0.focused = date } }
  }

  func hover(_ date: PlainDate?) {
    if state.anchor != nil, state.hovered != date { context.store.update { $0.hovered = date } }
  }

  func key(_ date: PlainDate, _ input: KeyPress) -> Bool {
    let event = InputEvent.key(input)
    let step = context.host.layoutDirection == .rightToLeft ? -1 : 1
    let offset = (date.weekday - weekStart + 7) % 7
    let next: PlainDate
    switch input.key {
    case .left: next = date.adding(days: -step)
    case .right: next = date.adding(days: step)
    case .up: next = date.adding(days: -7)
    case .down: next = date.adding(days: 7)
    case .home: next = date.adding(days: -offset)
    case .end: next = date.adding(days: 6 - offset)
    case .pageUp: next = date.adding(months: input.modifiers.contains(.shift) ? -12 : -1)
    case .pageDown: next = date.adding(months: input.modifiers.contains(.shift) ? 12 : 1)
    case .escape:
      // Drops a range's start before anything around it closes.
      guard state.anchor != nil else { return false }
      context.store.update { $0.anchor = nil }
      return true
    default: return false
    }
    move(to: next, event: event)
    return true
  }
}

@MainActor public struct CalendarSlots {
  public typealias Part = Slot<CalendarState, CalendarApi, Void>
  public let root = Part("root", role: { _ in .group })
  /// The month and year shown.
  public let heading = Part("heading", role: { _ in .heading }, semantics: { part in Semantics { $0.label = part.api.title } })
  public let previous = Part(
    "previous", role: { _ in .button }, focus: { $0.api.canGoBack ? .tabStop : .programmatic },
    semantics: { part in Semantics { $0.label = "Previous month"; $0.isDisabled = !part.api.canGoBack } },
    press: { part, event in part.api.turn(-1, event: event) })
  public let next = Part(
    "next", role: { _ in .button }, focus: { $0.api.canGoForward ? .tabStop : .programmatic },
    semantics: { part in Semantics { $0.label = "Next month"; $0.isDisabled = !part.api.canGoForward } },
    press: { part, event in part.api.turn(1, event: event) })
  /// Around the days.
  public let grid = Part("grid", role: { _ in .grid }, semantics: { part in Semantics { $0.label = part.api.title } })
  /// A column's header, keyed by its weekday's number.
  public let weekday = Part("weekday", role: { _ in .text }, semantics: { part in
    Semantics { semantics in semantics.label = part.api.weekdays.first { String($0.day) == part.key }?.name }
  })
  /// A day, keyed by its `description`. Draw it by `api.day(_:)`.
  public let day = Part(
    "day", role: { _ in .gridCell },
    focus: { part in
      guard let date = PlainDate(part.key) else { return .none }
      return date == part.state.focused ? .tabStop : .programmatic
    },
    semantics: { part in
      Semantics {
        guard let date = PlainDate(part.key) else { return }
        let day = part.api.day(date)
        $0.label = date.formatted("EEEEMMMMdyyyy", locale: part.api.locale)
        $0.isSelected = day.isSelected
        $0.isDisabled = day.isDisabled || day.isUnavailable
      }
    },
    press: { part, event in if let date = PlainDate(part.key) { part.api.pick(date, event: event) } },
    onKey: { part, input in PlainDate(part.key).map { part.api.key($0, input) } ?? false },
    onPointer: { part, input in
      if input.phase == .move { part.api.hover(PlainDate(part.key)) }
      return false
    },
    onFocus: { part, input in if let date = PlainDate(part.key) { part.api.focusChanged(date, input) } })
}

/// A month of days to choose from: one date, or a range. Arrows move by day and week, Page Up and
/// Page Down by month.
@MainActor public let calendar = definePrimitive(
  name: "calendar",
  state: { (options: CalendarOptions) in
    let value = options.value.start
    let shown = (options.month.value ?? nil) ?? options.month.initial ?? value.first ?? options.today
    var focused = value.first ?? options.today
    if focused.firstOfMonth != shown.firstOfMonth { focused = shown.firstOfMonth }
    if let min = options.min { focused = Swift.max(focused, min) }
    if let max = options.max { focused = Swift.min(focused, max) }
    return CalendarState(value: value, month: shown.firstOfMonth, focused: focused)
  },
  sync: { (options: CalendarOptions, state: inout CalendarState) in
    options.value.sync(&state.value)
    if options.month.isControlled, let month = options.month.value ?? nil { state.month = month.firstOfMonth }
  },
  api: CalendarApi.init, slots: CalendarSlots())
