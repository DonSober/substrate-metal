// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/date-picker/{date-picker,date-picker-api,date-picker-parts}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. A button that opens a calendar: no typed date fields,
// presets or sheet.

import Foundation

public struct DatePickerOptions: PopupOptionsProviding {
  /// What the calendar chooses from, and the value.
  public var calendar: CalendarOptions
  public var popup = PopupOptions()
  public var label: String?
  /// What the trigger says with nothing chosen.
  public var placeholder = "Pick a date"

  public init(calendar: CalendarOptions = CalendarOptions(), _ configure: (inout DatePickerOptions) -> Void = { _ in }) {
    self.calendar = calendar
    configure(&self)
  }
}

public struct DatePickerState: PopupStateProviding {
  public var popup: PopupState
  /// The chosen date, or a range's start and end.
  public internal(set) var value: [PlainDate]
  public internal(set) var isDisabled = false
  public internal(set) var isReadOnly = false
}

@MainActor public final class DatePickerApi: PopupApi {
  public let popup: Popup
  /// The calendar in the content. Render its parts there, like `calendar.part(\.day, date.description)`.
  public let calendar: PrimitiveInstance<CalendarOptions, CalendarState, CalendarApi, CalendarSlots>
  private let context: PrimitiveContext<DatePickerOptions, DatePickerState>

  init(_ context: PrimitiveContext<DatePickerOptions, DatePickerState>) {
    self.context = context
    popup = Popup(context, kind: .popover)
    calendar = ZeroKitUI.calendar.make(id: context.id + ".calendar", host: context.host, options: context.options.calendar)
    // It opens on the chosen day, in that day's month.
    popup.rules.preferredFocus = { [unowned self] in PartRef(calendar.context.id, "day", calendar.state.focused.description) }
    popup.rules.willOpen = { [unowned context] _ in !context.state.isDisabled }
    calendar.api.onPick = { [unowned self] event in popup.close(PopupCloseRequest(reason: .itemPress, event: event)) }
    context.onDestroy(calendar.subscribe { [weak context] _, new in
      if context?.state.value != new.value { context?.store.update { $0.value = new.value } }
    })
    context.onOptions { [weak self] in self?.calendar.setOptions($0.calendar) }
    context.onDestroy { [weak self] in self?.calendar.destroy() }
  }

  public var value: [PlainDate] { context.state.value }
  var label: String? { context.options.label }
  /// What the trigger shows: the date, the range, or the placeholder.
  public var text: String {
    let locale = context.options.calendar.locale
    guard !value.isEmpty else { return context.options.placeholder }
    return value.map { $0.formatted(locale: locale) }.joined(separator: " – ")
  }
  public var canClear: Bool { !value.isEmpty && !context.state.isDisabled && !context.state.isReadOnly }
  public func clear(event: InputEvent? = nil) {
    if canClear { calendar.api.setValue([], reason: .clearPress, event: event) }
  }
}

@MainActor public struct DatePickerSlots {
  public typealias Slots = PopupSlots<DatePickerState, DatePickerApi>
  /// Opens the calendar, and says what's chosen.
  public let trigger: Slot<DatePickerState, DatePickerApi, PopupTriggerProps> = {
    var slot: Slot<DatePickerState, DatePickerApi, PopupTriggerProps> = Slots.trigger()
    let semantics = slot.semantics
    slot.semantics = { part in
      var result = semantics(part)
      let name = part.props.label ?? part.api.label
      result.label = name.map { "\($0), \(part.api.text)" } ?? part.api.text
      result.isDisabled = part.state.isDisabled
      return result
    }
    return slot
  }()
  public let clear = Slot<DatePickerState, DatePickerApi, Void>(
    "clear", role: { _ in .button }, present: { $0.api.canClear }, focus: { _ in .tabStop },
    semantics: { _ in Semantics { $0.label = "Clear date" } },
    press: { part, event in
      part.api.clear(event: event)
      part.api.focusTrigger()
    })
  public let content = Slots.content()
  public let title = Slots.title()
}

/// A button showing a date, which opens a calendar to choose it. Choosing closes it.
@MainActor public let datePicker = definePrimitive(
  name: "date-picker",
  state: { (options: DatePickerOptions) in
    DatePickerState(popup: PopupState(options.popup, kind: .popover), value: options.calendar.value.start)
  },
  sync: { (options: DatePickerOptions, state: inout DatePickerState) in
    state.popup.sync(options.popup, kind: .popover)
    options.calendar.value.sync(&state.value)
    state.isDisabled = options.calendar.isDisabled
    state.isReadOnly = options.calendar.isReadOnly
  },
  api: DatePickerApi.init, slots: DatePickerSlots())
