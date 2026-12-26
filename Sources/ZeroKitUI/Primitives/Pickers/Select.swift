// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/select/{select,select-api,select-keyboard,select-parts}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. The value is a list of keys, focus always stays on the trigger or the search field, and there are no sheets.

import CoreGraphics
import Foundation

public struct SelectOptions: PopupOptionsProviding, FieldControlOptions {
  /// Keep the array rather than building it on each render, since it's compared to know what changed.
  public var items: [ListEntry]
  /// Shown instead while the search field is empty, like recent choices.
  public var emptyItems: [ListEntry]?
  /// The chosen keys. At most one without `isMultiple`.
  public var value: Control<[String]>
  /// The text of the search field, for a select that renders one.
  public var query = Control(initial: "")
  public var popup = PopupOptions()
  public var isMultiple = false
  /// Adds an option that chooses everything that matches, with `isMultiple`.
  public var selectAllLabel: String?
  public var filter = ListFilter.contains
  /// Shown while nothing is chosen.
  public var placeholder: String?
  public var label: String?
  /// Whether arrows go around the ends.
  public var loops = true
  public var status = PickerStatus.idle
  public var isDisabled = false
  /// It opens, but nothing can be chosen.
  public var isReadOnly = false
  public var isRequired = false
  public var field: FieldModel?
  /// Runs when the highlight moves, so a virtualized list can scroll to it.
  public var onHighlight: (@MainActor (String?, Listbox.HighlightDetails) -> Void)?
  public var onLoadMore: (@MainActor () -> Void)?
  /// Words what VoiceOver hears, or keeps quiet with nil.
  public var announcement: (@MainActor (PickerAnnouncement) -> String?)?

  @MainActor public init(_ items: [ListEntry], value: Control<[String]> = Control(initial: []),
                         _ configure: (inout SelectOptions) -> Void = { _ in }) {
    self.items = items
    self.value = value
    configure(&self)
  }
}

public struct SelectState: PopupStateProviding {
  public var popup: PopupState
  public var value: [String]
  public var query: String
  public internal(set) var highlighted: String?
  public internal(set) var isMultiple = false
  public internal(set) var isDisabled = false
  public internal(set) var isReadOnly = false
  public internal(set) var isRequired = false
}

@MainActor public final class SelectApi: PickerPopupApi {
  private typealias Context = PrimitiveContext<SelectOptions, SelectState>
  /// Where the highlight goes as the list opens.
  private enum Start { case selected, first, last }
  private struct Press { var input: PointerInput; var opens: Bool }

  private let context: Context
  public let popup: Popup
  private let labels = PickerLabels()
  private let pages = PickerPages()
  private var start = Start.selected
  private var press: Press?
  private var pointer: CGPoint?
  private var alignment: CGFloat?

  public private(set) lazy var listbox = Listbox(host: context.host, .init(
    items: { [unowned self] in showsEmptyItems ? options.emptyItems ?? [] : options.items },
    leading: { [unowned self] in
      guard state.isMultiple, let label = options.selectAllLabel else { return [] }
      return [ListItem(PickerKey.selectAll, label: label)]
    },
    query: { [unowned self] in filterQuery }, filter: { [unowned self] in filter },
    highlight: StateLink(context.store, \.highlighted), focus: { .virtual }, isActive: { [unowned self] in popup.isOpen },
    loops: { [unowned self] in options.loops }, part: { [unowned self] in context.ref("item", $0) },
    onHighlight: { [unowned self] in options.onHighlight?($0, $1) }, onEnd: { [unowned self] in reachedEnd() }))
  private lazy var announcer = PickerAnnouncer(self, host: context.host) { [unowned self] in options.announcement }

  init(_ context: PrimitiveContext<SelectOptions, SelectState>) {
    self.context = context
    popup = Popup(context, kind: .select)
    popup.rules.preferredFocus = { [unowned self] in searchField ?? popup.triggerRef }
    popup.rules.willOpen = { [unowned self] _ in !state.isDisabled }
    popup.rules.onChange = { [unowned self] in $0 ? opened() : closed() }
    context.joinField("trigger", value: { state in
      state.isMultiple ? .texts(state.value) : state.value.first.map(FieldValue.text) ?? .empty
    }, disabled: \.isDisabled) { [weak self] in self?.reset() }
    _ = announcer
    context.onDestroy(context.store.subscribe { [weak self] in self?.changed($0, $1) })
    context.onOptions { [weak self] _ in self?.optionsChanged() }
    context.onDestroy { [weak self] in self?.announcer.stop() }
    if state.popup.open { opened() }
  }

  private var state: SelectState { context.state }
  fileprivate var options: SelectOptions { context.options }

  // MARK: For callers

  /// The chosen keys.
  public var value: [String] { state.value }
  private let chosenKeys = KeyLookup()
  public func isSelected(_ key: String) -> Bool {
    key == PickerKey.selectAll ? selectAllState == .on : chosenKeys.contains(key, in: state.value)
  }
  /// The labels of what's chosen, for the trigger.
  public var valueLabels: [String] { state.value.map { labels.label(of: $0, in: options.items, listbox) } }
  /// What the trigger shows: the labels, or the placeholder.
  public var text: String { state.value.isEmpty ? options.placeholder ?? "" : valueLabels.joined(separator: ", ") }
  public var showsPlaceholder: Bool { state.value.isEmpty }
  /// How "Select all" shows: whether everything that matches is chosen, or some of it.
  public var selectAllState: CheckedState { PickerSelectAll.state(listbox, state.value, limit: nil).checked }

  @discardableResult public func setValue(_ value: [String], reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    context.change(\.value, \.value, to: state.isMultiple ? value : Array(value.prefix(1)), reason: reason, event: event)
  }
  /// Chooses nothing. Does nothing while it's disabled or read only.
  @discardableResult public func clear(reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    guard !state.isDisabled, !state.isReadOnly else { return false }
    return setValue([], reason: reason, event: event)
  }
  /// The search field's text.
  public var query: String { state.query }
  /// The search field's editor changed its text.
  @discardableResult public func setText(_ text: String, event: InputEvent? = nil) -> Bool {
    text == state.query || context.change(\.query, \.query, to: text, reason: .inputChange, event: event)
  }

  /// Where the list goes so that its chosen option covers the trigger, as in macOS's own pop-up
  /// buttons. `selectedCenter` is the middle of that option from the list's top, as laid out. It's
  /// read once each time the list opens, so scrolling and choosing don't move it. Without room for
  /// that, or without one chosen, it goes where `position(for:)` puts it.
  public func position(for size: CGSize, selectedCenter: CGFloat?) -> PopupPosition? {
    guard var position = popup.position(for: size), let trigger = popup.anchorFrame, popup.opener != .touch else {
      return popup.position(for: size)
    }
    alignment = alignment ?? (state.value.isEmpty ? nil : selectedCenter)
    guard let center = alignment else { return position }
    let top = trigger.midY - center
    guard top >= context.host.viewport.minY + 8, top + size.height <= context.host.viewport.maxY - 8 else { return position }
    position.frame = CGRect(x: position.frame.minX, y: top, width: position.frame.width, height: size.height)
    position.transformOrigin = CGPoint(x: position.transformOrigin.x, y: center)
    return position
  }

  // MARK: PickerApi

  public var filterQuery: String { state.query }
  public var filter: ListFilter { options.filter }
  public var status: PickerStatus { options.status }
  public var isListOpen: Bool { popup.isOpen }
  public var allowsMultiple: Bool { state.isMultiple }
  var label: String? { options.label }
  func focusField() { context.host.focus(searchField ?? popup.triggerRef) }

  /// Chooses an option and closes, or toggles it with `isMultiple`.
  public func choose(_ key: String, event: InputEvent? = nil) {
    guard !state.isDisabled, !state.isReadOnly else { return }
    if key == PickerKey.selectAll {
      if let all = PickerSelectAll.toggled(listbox, state.value, limit: nil) { setValue(all, reason: .itemPress, event: event) }
      return
    }
    guard listbox.canChoose(key), let item = listbox.item(key) else { return }
    listbox.remember(item)
    if state.isMultiple {
      setValue(SelectionMath.toggling(key, in: context.latest(\.value)), reason: .itemPress, event: event)
    } else {
      setValue([key], reason: .itemPress, event: event)
      popup.close(PopupCloseRequest(reason: .itemPress, event: event))
    }
  }

  public func hover(_ key: String, _ input: PointerInput) {
    // The list can move under a pointer that's still.
    let isStill = pointer == input.location
    pointer = input.location
    guard popup.isOpen, !isStill || state.highlighted == nil else { return }
    listbox.hover(key, input)
  }

  public func reachedEnd() {
    pages.reached(count: listbox.count, query: filterQuery, status: status, load: options.onLoadMore)
  }

  // MARK: Following the state

  private var searchField: PartRef? { context.element("input")?.ref }
  private var showsEmptyItems: Bool {
    options.emptyItems != nil && searchField != nil && state.popup.isMounted
      && state.query.trimmingCharacters(in: .whitespaces).isEmpty
  }

  private func opened() {
    alignment = nil
    pointer = nil
    let start = start
    self.start = .selected
    listbox.resetTyping()
    listbox.highlight(target(start))
  }
  private func target(_ start: Start) -> String? {
    switch start {
    case .first: listbox.firstMatch
    case .last: listbox.lastMatch
    case .selected: listbox.matches.first { !$0.isDisabled && state.value.contains($0.key) }?.key ?? listbox.firstMatch
    }
  }

  private func closed() {
    listbox.resetTyping()
    listbox.highlight(nil)
  }

  private func changed(_ old: SelectState, _ new: SelectState) {
    if old.query != new.query, new.popup.open { listbox.highlight(listbox.firstMatch) }
    // The search empties once the list has left, so it doesn't jump while it animates out.
    if old.popup.isMounted, !new.popup.isMounted, !new.query.isEmpty {
      context.change(\.query, \.query, to: "", reason: popup.closeReason)
    }
    announcer.update()
  }

  private func optionsChanged() {
    if popup.isOpen {
      listbox.refresh()
      if state.highlighted == nil { listbox.highlight(target(.selected)) }
    }
    announcer.update()
  }

  private func reset() {
    guard !options.value.isControlled else { return }
    setValue(options.value.initial, reason: .reset)
  }

  // MARK: Keys

  @discardableResult private func open(_ start: Start, _ event: InputEvent?, reason: ChangeReason = .triggerPress) -> Bool {
    let key = popup.triggerRef?.key
    let props = key.flatMap { context.props("trigger", $0, as: PopupTriggerProps.self) }
    guard props?.isDisabled != true, !options.popup.isDisabled else { return false }
    self.start = start
    let isOpening = popup.open(PopupOpenRequest(reason: reason, event: event, trigger: key, payload: props?.payload))
    if !isOpening { self.start = .selected }
    return isOpening
  }

  /// Keys on the trigger. The open list takes them there too, since focus stays.
  fileprivate func triggerKey(_ input: KeyPress) -> Bool {
    if popup.isOpen { return listKey(input, isInField: false) }
    guard !state.isDisabled, input.modifiers.isDisjoint(with: [.command, .control]) else { return false }
    let event = InputEvent.key(input)
    switch input.key {
    case .space where listbox.isTyping:
      if chooseTyped(input) { return true }
      listbox.resetTyping()
      open(.selected, event)
    case .up, .down: open(.selected, event)
    case .home: open(.first, event)
    case .end: open(.last, event)
    case .enter, .space: if !input.isRepeat { open(.selected, event) }
    default: return chooseTyped(input)
    }
    return true
  }

  /// Typing on the closed trigger chooses the next option that starts with it.
  private func chooseTyped(_ input: KeyPress) -> Bool {
    guard !state.isMultiple, !state.isReadOnly, let found = listbox.search(input, from: state.value.first) else { return false }
    if let item = listbox.item(found) { listbox.remember(item) }
    setValue([found], reason: .listNavigation, event: .key(input))
    return true
  }

  /// Keys in the open list, from the trigger or the search field, which keeps the ones that edit it.
  fileprivate func listKey(_ input: KeyPress, isInField: Bool) -> Bool {
    guard popup.isOpen else { return false }
    let event = InputEvent.key(input)
    if input.modifiers.contains(.option) {
      if input.key == .down { return true }
      if input.key == .up {
        // As the ARIA practices ask: chooses and closes. With several it only closes.
        if let key = listbox.highlighted, !state.isMultiple { choose(key, event: event) }
        if popup.isOpen { popup.close(PopupCloseRequest(reason: .itemPress, event: event)) }
        return true
      }
    }
    if input.key == .tab { return popup.contentKey(input) }
    if let step = step(for: input, isInField: isInField) {
      listbox.move(step, event: event)
      return true
    }
    if !isInField, let found = listbox.search(input) {
      listbox.highlight(found, event: event)
      return true
    }
    guard input.key == .enter || input.key == .space && !isInField else { return false }
    listbox.resetTyping()
    if !input.isRepeat, let key = listbox.highlighted { choose(key, event: event) }
    return true
  }

  private func step(for input: KeyPress, isInField: Bool) -> Listbox.Step? {
    switch input.key {
    case .pageUp: .first
    case .pageDown: .last
    case .home where !isInField: .first
    case .end where !isInField: .last
    default: Listbox.step(for: input)
    }
  }

  // MARK: Pointer

  /// The list opens as the trigger is pressed. A drag or a hold from there chooses the option it
  /// ends on, and a quick click never does, even when the list covers the trigger.
  fileprivate func pointer(_ input: PointerInput) -> Bool {
    switch input.phase {
    case .down:
      guard input.button == 0, !state.isDisabled else { return false }
      let opens = !popup.isOpen
      let event = InputEvent.pointer(input)
      if opens { open(.selected, event) } else { popup.close(PopupCloseRequest(reason: .triggerPress, event: event)) }
      press = Press(input: input, opens: opens)
      return true
    case .move:
      guard press?.opens == true else { return false }
      if let key = option(at: input.location) { hover(key, input) }
      return true
    case .up:
      guard let start = press else { return false }
      press = nil
      let distance = hypot(input.location.x - start.input.location.x, input.location.y - start.input.location.y)
      if start.opens, input.time - start.input.time >= 0.2 || distance > 4, let key = option(at: input.location) {
        choose(key, event: .pointer(input))
      }
      return true
    case .cancel:
      press = nil
      return false
    case .enter, .leave: return false
    }
  }

  private func option(at point: CGPoint) -> String? {
    guard popup.isOpen, context.host.frame(of: popup.content)?.contains(point) == true else { return nil }
    return context.elements("item").first { $0.frame.contains(point) }?.ref.key
  }

  fileprivate func toggle(_ event: InputEvent?) {
    if popup.isOpen { popup.close(PopupCloseRequest(reason: .triggerPress, event: event)) } else { open(.selected, event) }
  }

  fileprivate func describe(_ semantics: inout Semantics) {
    if let label = options.label { semantics.label = label }
    if context.element("label") != nil { semantics.labelledBy = context.ref("label") }
    semantics.value = state.value.isEmpty ? nil : text
    semantics.placeholder = options.placeholder
    semantics.isDisabled = semantics.isDisabled || state.isDisabled
    semantics.isReadOnly = state.isReadOnly
    semantics.isRequired = state.isRequired
    semantics.hasPopup = .listbox
    if popup.isOpen, searchField == nil { semantics.activeDescendant = listbox.activeDescendant }
    options.field?.describe(&semantics)
  }
}

@MainActor public struct SelectSlots {
  typealias Parts = PickerParts<SelectState, SelectApi>
  public typealias Part = Slot<SelectState, SelectApi, Void>

  /// Names the trigger. A press on it focuses that.
  public let label = Parts.label()

  /// The button that shows what's chosen, from `api.text`.
  public let trigger: Slot<SelectState, SelectApi, PopupTriggerProps> = {
    var slot: Slot<SelectState, SelectApi, PopupTriggerProps> = PopupSlots.trigger(role: .combobox)
    let (focus, semantics, onPointer) = (slot.focus, slot.semantics, slot.onPointer)
    slot.focus = { $0.state.isDisabled ? .none : focus($0) }
    slot.semantics = { part in
      var result = semantics(part)
      part.api.describe(&result)
      return result
    }
    slot.onPointer = { part, input in
      _ = onPointer?(part, input)
      return !part.props.isDisabled && part.api.pointer(input)
    }
    // Only for what isn't a pointer or a key, like VoiceOver.
    slot.press = { part, event in
      part.props.onPress?(event)
      part.api.toggle(event)
    }
    slot.onKey = { $0.api.triggerKey($1) }
    slot.onFocus = { part, input in
      part.api.popup.focusChanged()
      part.api.options.field?.focusChanged(input)
    }
    return slot
  }()

  /// Empties the value. There while it has one that can change.
  public let clear = Part(
    "clear", role: { _ in .button },
    present: { !$0.state.value.isEmpty && !$0.state.isDisabled && !$0.state.isReadOnly },
    semantics: { part in Semantics { $0.label = "Clear"; $0.controls = part.ref("trigger") } },
    press: { part, event in
      part.api.clear(reason: .clearPress, event: event)
      part.api.focusField()
    })

  public let content = Parts.content()

  /// A search field in the list, which takes focus as that opens. The adapter's editor shows
  /// `api.query` and sends edits to `api.setText`.
  public let input = Part(
    "input", role: { _ in .searchField }, focus: { _ in .tabStop },
    semantics: { part in
      Semantics {
        $0.label = part.api.label
        $0.value = part.state.query
        $0.controls = part.shown("list") ?? part.ref("content")
        $0.activeDescendant = part.api.listbox.activeDescendant
      }
    },
    onKey: { $0.api.listKey($1, isInField: true) },
    onFocus: { part, input in part.api.options.field?.focusChanged(input) },
    onAction: { part, action in
      guard case .setValue(let text) = action else { return false }
      return part.api.setText(text, event: .accessibility(action))
    })

  /// The options, beside a search field. Without one, `content` is the list.
  public let list = Parts.list()
  /// Keyed by the option, or by `PickerKey.selectAll`.
  public let item: Part = {
    var slot = Parts.item()
    let semantics = slot.semantics
    slot.semantics = { part in
      var result = semantics(part)
      if part.key == PickerKey.selectAll {
        let state = PickerSelectAll.state(part.api.listbox, part.state.value, limit: nil)
        result.checked = state.checked
        result.isDisabled = state.isDisabled
      }
      return result
    }
    return slot
  }()
  public let indicator = Parts.indicator()
  public let group = Parts.group()
  public let groupLabel = Parts.groupLabel()
  public let separator = Parts.separator()
  public let empty = Parts.empty()
  public let status = Parts.status()
}

/// A button that shows a choice and opens a list to change it. It opens as it's pressed, and a drag
/// from there chooses the option it ends on. Typing on the closed one chooses without opening.
@MainActor public let select = definePrimitive(
  name: "select",
  state: { (options: SelectOptions) in
    SelectState(popup: PopupState(options.popup, kind: .select), value: options.value.start, query: options.query.start)
  },
  sync: { (options: SelectOptions, state: inout SelectState) in
    state.popup.sync(options.popup, kind: .select)
    options.value.sync(&state.value)
    options.query.sync(&state.query)
    state.isMultiple = options.isMultiple
    state.isDisabled = options.isDisabledNow
    state.isReadOnly = options.isReadOnly
    state.isRequired = options.isRequired
  },
  api: SelectApi.init, slots: SelectSlots())
