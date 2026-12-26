// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/combobox/{combobox-api,combobox-keyboard}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. A canvas can't see the editor's caret, so the arrow toward the chips goes there from an empty field only.

import CoreGraphics
import Foundation

@MainActor public final class ComboboxApi: PickerPopupApi {
  private typealias Context = PrimitiveContext<ComboboxOptions, ComboboxState>
  /// What the list shows: what it's filtered by, and whether the field counts as empty.
  private struct View { var query: String; var isBlank: Bool }

  private let context: Context
  public let popup: Popup
  private let labels = PickerLabels()
  private let pages = PickerPages()
  /// A choice sets the text itself, with its own reason.
  private var isCommitting = false
  /// The end an arrow opens the list at.
  private var openingEnd: Listbox.Step?
  /// The highlight `autoHighlight` placed, until something else moves it.
  private var placed: String?
  private var isSettling = false
  /// Counts closes, so what `onCreate` made doesn't close a list opened since.
  private var session = 0
  /// What deleting the text emptied while the list is open, which Escape brings back.
  private var cleared: [String]?
  /// The text goes back as the list closes, but the list keeps what it showed while it animates out.
  private var lastView: View?
  /// The label the field was last given, to follow when the option is renamed.
  private var shownLabel: String?
  private var exact: (items: [ListEntry], text: String, isFound: Bool)?

  public private(set) lazy var listbox = Listbox(host: context.host, .init(
    items: { [unowned self] in view.isBlank ? options.emptyItems ?? options.items : options.items },
    leading: { [unowned self] in
      guard state.isMultiple, let label = options.selectAllLabel else { return [] }
      return [ListItem(PickerKey.selectAll, label: label)]
    },
    trailing: { [unowned self] in
      showsCreate ? [ListItem(PickerKey.create, label: options.createLabel(trimmedText))] : []
    },
    query: { [unowned self] in view.query }, filter: { [unowned self] in filter },
    highlight: StateLink(context.store, \.highlighted), focus: { .virtual }, isActive: { [unowned self] in popup.isOpen },
    loops: { [unowned self] in options.loops },
    isBlocked: { [unowned self] in isFull && !PickerKey.isAdded($0.key) && !state.value.contains($0.key) },
    part: { [unowned self] in context.ref("item", $0) },
    onHighlight: { [unowned self] in options.onHighlight?($0, $1) }, onEnd: { [unowned self] in reachedEnd() }))
  private lazy var announcer = PickerAnnouncer(self, host: context.host) { [unowned self] in options.announcement }
  private lazy var pending = PopupPendingAnnouncer(host: context.host) { [unowned self] in options.pendingAnnouncement }

  init(_ context: PrimitiveContext<ComboboxOptions, ComboboxState>) {
    self.context = context
    popup = Popup(context, kind: .combobox)
    popup.rules.trigger = { [unowned context] in context.element("chips")?.ref ?? context.ref("input") }
    popup.rules.usable = { [unowned context] in ["root", "input", "trigger", "clear", "chips", "label"].map { context.ref($0) } }
    popup.rules.willOpen = { [unowned self] _ in state.isEditable }
    popup.rules.onChange = { [unowned self] in $0 ? opened() : closed() }
    context.joinField("input", value: { state in
      state.isMultiple ? .texts(state.value) : state.value.first.map(FieldValue.text) ?? .empty
    }, disabled: \.isDisabled) { [weak self] in self?.reset() }
    _ = announcer
    shownLabel = selectedLabel
    context.onDestroy(context.store.subscribe { [weak self] in self?.changed($0, $1) })
    context.onOptions { [weak self] _ in self?.optionsChanged() }
    context.onDestroy { [weak self] in
      self?.announcer.stop()
      self?.pending.set(false)
    }
    if state.popup.open { opened() }
  }

  private var state: ComboboxState { context.state }
  private var options: ComboboxOptions { context.options }
  private var trimmedText: String { state.query.trimmingCharacters(in: .whitespacesAndNewlines) }

  // MARK: For callers

  /// The chosen keys.
  public var value: [String] { state.value }
  /// What the field shows.
  public var text: String { state.query }
  private let chosenKeys = KeyLookup()
  public func isSelected(_ key: String) -> Bool {
    key == PickerKey.selectAll ? selectAll.checked == .on : chosenKeys.contains(key, in: state.value)
  }
  /// The label of a chosen value, also once the data has dropped it.
  public func valueLabel(_ key: String) -> String { labels.label(of: key, in: options.items, listbox) }
  /// As many are chosen as can be.
  public var isFull: Bool { state.isMultiple && options.maxSelected.map { state.value.count >= $0 } ?? false }
  /// How "Select all" shows.
  public var selectAll: (checked: CheckedState, isDisabled: Bool) {
    PickerSelectAll.state(listbox, state.value, limit: options.maxSelected)
  }
  /// Whether the option that makes one from the text shows: no option has that name.
  public var showsCreate: Bool {
    let text = trimmedText
    guard options.onCreate != nil, state.isEditable, state.isMultiple || state.isDirty,
          !text.isEmpty, text.count >= options.createLength else { return false }
    if let exact, exact.text == text, exact.items == options.items { return !exact.isFound }
    let isFound = item(labelled: text, in: options.items.allItems) != nil
    exact = (options.items, text, isFound)
    return !isFound
  }

  @discardableResult public func setValue(_ value: [String], reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    context.change(\.value, \.value, to: state.isMultiple ? value : Array(value.prefix(1)), reason: reason, event: event)
  }
  /// Types from code: the text filters, as if the user had typed it, but the list stays as it is.
  @discardableResult public func setQuery(_ query: String, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    let isDone = write(query, reason, event, isDirty: true)
    settle()
    return isDone
  }
  /// Empties the value and the text. Canceling the value's change keeps both.
  @discardableResult public func clear(reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    guard state.isEditable else { return false }
    let hadValue = !state.value.isEmpty
    if hadValue, !commit([], reason, event) { return false }
    cleared = nil
    let isEmptied = write("", reason, event)
    if popup.isOpen { settle() }
    return hadValue || isEmptied
  }
  /// Removes one value, like a chip's.
  public func remove(_ key: String, event: InputEvent? = nil) {
    guard state.isEditable, state.value.contains(key) else { return }
    let label = valueLabel(key)
    // It leaves no trace on screen, so VoiceOver hears it went.
    if setValue(context.latest(\.value).filter { $0 != key }, reason: .removePress, event: event) { announcer.say(.removed(label: label)) }
  }
  /// The editor's text changed: it filters, and the list opens. Returns false when that was refused;
  /// the editor then goes back to `text`.
  @discardableResult public func setText(_ text: String, event: InputEvent? = nil) -> Bool {
    guard state.isEditable else { return false }
    guard text != state.query else { return true }
    let isDone = write(text, .inputChange, event, isDirty: true)
    let selected = state.value
    if isDone, !state.isMultiple, text.isEmpty, !selected.isEmpty, setValue([], reason: .inputChange, event: event) {
      cleared = selected
    }
    if !popup.isOpen { show(event, reason: .inputChange) }
    settle()
    return isDone
  }

  // MARK: PickerApi

  public var filterQuery: String { view.query }
  public var filter: ListFilter { options.filter }
  public var status: PickerStatus { options.status }
  public var isListOpen: Bool { popup.isOpen }
  public var allowsMultiple: Bool { state.isMultiple }
  var label: String? { options.label }
  func focusField() { context.host.focus(context.ref("input")) }

  public func hover(_ key: String, _ input: PointerInput) {
    if popup.isOpen { listbox.hover(key, input) }
  }
  public func reachedEnd() {
    pages.reached(count: listbox.count, query: view.query, status: status, load: options.onLoadMore)
  }

  /// Chooses an option and closes, or toggles it with `isMultiple`.
  public func choose(_ key: String, event: InputEvent? = nil) {
    guard state.isEditable else { return }
    if key == PickerKey.create { return create(event) }
    if key == PickerKey.selectAll {
      if let all = PickerSelectAll.toggled(listbox, state.value, limit: options.maxSelected) {
        setValue(all, reason: .itemPress, event: event)
      }
      return
    }
    guard listbox.canChoose(key), let item = listbox.item(key) else { return }
    listbox.remember(item)
    if state.isMultiple {
      // Canceled, the text stays, since it's what the list is filtered with.
      guard setValue(SelectionMath.toggling(key, in: context.latest(\.value)), reason: .itemPress, event: event) else { return }
      if options.keepsQuery || state.query.isEmpty {
        context.store.update { $0.isDirty = false }
      } else {
        write("", .itemPress, event)
        settle(isFresh: false)
      }
      return
    }
    // The label goes in while the list is still open, so it closes on what it showed before.
    lastView = view
    let isChosen = commit([key], .itemPress, event)
    write(isChosen ? item.label : selectedLabel, .itemPress, event)
    popup.close(PopupCloseRequest(reason: .itemPress, event: event))
    if popup.isOpen { lastView = nil }
  }

  // MARK: Text and value

  /// While its value's label shows, everything is listed until something is typed.
  private var view: View {
    if let lastView, !popup.isOpen, state.popup.isMounted { return lastView }
    return View(query: state.isMultiple || state.isDirty ? state.query : "", isBlank: trimmedText.isEmpty)
  }
  private var selectedLabel: String { state.isMultiple ? "" : state.value.first.map(valueLabel) ?? "" }

  @discardableResult private func write(_ query: String, _ reason: ChangeReason, _ event: InputEvent? = nil, isDirty: Bool = false) -> Bool {
    context.store.update { $0.isDirty = isDirty }
    if !isDirty { shownLabel = query }
    return context.change(\.query, \.query, to: query, reason: reason, event: event)
  }

  private func commit(_ value: [String], _ reason: ChangeReason, _ event: InputEvent? = nil) -> Bool {
    let outer = isCommitting
    isCommitting = true
    defer { isCommitting = outer }
    return state.value == value || setValue(value, reason: reason, event: event)
  }

  /// Text nobody chose becomes the value, with `allowsCustomValue`.
  private func commitText(_ reason: ChangeReason, _ event: InputEvent? = nil) -> Bool {
    let text = trimmedText
    guard options.allowsCustomValue, !text.isEmpty else { return false }
    listbox.remember(ListItem(text))
    if state.isMultiple {
      if !state.value.contains(text), !isFull { setValue(context.latest(\.value) + [text], reason: .inputChange, event: event) }
      if !options.keepsQuery { write("", reason, event) }
    } else if commit([text], .inputChange, event) {
      context.store.update { $0.isDirty = false }
      shownLabel = state.query
    } else {
      write(selectedLabel, reason, event)
    }
    return true
  }

  /// The list closed with text nobody chose: the field shows the value's label again, or nothing.
  private func revert(_ reason: ChangeReason) {
    let before = cleared
    cleared = nil
    if state.isMultiple {
      if !options.keepsQuery, !state.query.isEmpty { write("", reason) }
      return
    }
    guard state.isDirty, !commitText(reason) else { return }
    if let before, reason == .escapeKey, state.value.isEmpty { _ = commit(before, .escapeKey) }
    write(selectedLabel, reason)
  }

  private func reset() {
    if !options.value.isControlled { _ = commit(state.isMultiple ? options.value.initial : Array(options.value.initial.prefix(1)), .reset) }
    write(selectedLabel, .reset)
  }

  private func item(labelled text: String, in items: [ListItem]) -> ListItem? {
    let folded = foldedForMatching(text)
    return items.first { foldedForMatching($0.label) == folded }
  }

  private func create(_ event: InputEvent?) {
    guard showsCreate, !state.isCreating, let onCreate = options.onCreate else { return }
    let (typed, text, started) = (state.query, trimmedText, session)
    context.store.update {
      $0.isCreating = true
      $0.createFailure = nil
    }
    pending.set(true)
    runPopupAction({ try await onCreate(text) }) { [weak self] failure in
      guard let self else { return }
      pending.set(false)
      context.store.update {
        $0.isCreating = false
        $0.createFailure = failure
      }
      guard failure == nil else { return }
      if state.isMultiple {
        if !options.keepsQuery, state.query == typed { write("", .itemPress, event) }
      } else if started == session {
        // What was made is chosen by now, so its label takes the text's place.
        write(selectedLabel, .itemPress, event)
        popup.close(PopupCloseRequest(reason: .itemPress, event: event))
      }
    }
  }

  // MARK: Following the state

  private func opened() {
    lastView = nil
    let end = openingEnd
    openingEnd = nil
    switch options.autoHighlight {
    case .always: settle(isFresh: false)
    case .selected where target != nil: settle(isFresh: false)
    case .typing, .selected:
      if end == .first, !view.query.isEmpty { settle() } else if let end { listbox.move(end) }
    case .never: if let end { listbox.move(end) }
    }
  }

  private func closed() {
    // `view` is what showed until now, since the text goes back below.
    lastView = lastView ?? view
    session += 1
    placed = nil
    openingEnd = nil
    listbox.highlight(nil)
    revert(popup.closeReason)
  }

  private func changed(_ old: ComboboxState, _ new: ComboboxState) {
    if old.highlighted != new.highlighted, !isSettling { placed = nil }
    // A value set from outside shows its label, unless the user is typing.
    if old.value != new.value, !isCommitting, !new.isMultiple, !new.isDirty { write(selectedLabel, .imperative) }
    announcer.update()
  }

  private func optionsChanged() {
    // A label that arrived or changed takes the place of the one shown.
    if !state.isMultiple, !state.isDirty, let first = state.value.first, state.query == shownLabel || state.query == first,
       state.query != selectedLabel { write(selectedLabel, .imperative) }
    if popup.isOpen { settle(isFresh: false) }
    announcer.update()
  }

  /// What `autoHighlight` highlights: the first match for text, and without any what's chosen, or
  /// the first. Nil when it has nothing to say, and nil inside that when nothing can be highlighted.
  private var target: String?? {
    let mode = options.autoHighlight
    if !view.query.isEmpty {
      return mode == .never ? nil : .some(listbox.firstMatch ?? (showsCreate ? PickerKey.create : nil))
    }
    guard mode == .always || mode == .selected else { return nil }
    let selected = listbox.matches.first { !$0.isDisabled && state.value.contains($0.key) }?.key
    if mode == .selected { return selected.map { .some($0) } }
    return .some(selected ?? listbox.firstMatch)
  }

  /// After the text or the list changed. A highlight the user moved stays while its option does, and
  /// one that `autoHighlight` placed follows the list.
  private func settle(isFresh: Bool = true) {
    guard popup.isOpen else { return }
    let current = state.highlighted
    let kept = listbox.highlighted
    let target = target
    let follows = target != nil && (isFresh || kept == nil || current == placed)
    let next = follows ? target ?? nil : kept
    isSettling = true
    if next != current { listbox.highlight(next) }
    isSettling = false
    if follows { placed = next }
  }

  // MARK: Keys

  func show(_ event: InputEvent?, reason: ChangeReason) {
    guard state.isEditable, !popup.isOpen, !options.popup.isDisabled else { return }
    popup.open(PopupOpenRequest(reason: reason, event: event))
    openingEnd = nil
  }
  func toggle(_ event: InputEvent?) {
    focusField()
    if popup.isOpen {
      popup.close(PopupCloseRequest(reason: .triggerPress, event: event))
    } else {
      show(event, reason: .triggerPress)
    }
  }

  /// Keys in the field. Returns false for those that edit it.
  func key(_ input: KeyPress) -> Bool {
    guard state.isEditable else { return false }
    let event = InputEvent.key(input)
    let isOpen = popup.isOpen
    if input.modifiers.contains(.option) {
      if input.key == .down, !isOpen {
        show(event, reason: .triggerPress)
        return true
      }
      if input.key == .up {
        popup.close(PopupCloseRequest(reason: .escapeKey, event: event))
        return true
      }
    }
    if let step = Listbox.step(for: input) {
      if isOpen {
        listbox.move(step, event: event)
        return true
      }
      guard step == .by(1) || step == .by(-1) else { return false }
      openingEnd = step == .by(1) ? .first : .last
      show(event, reason: .triggerPress)
      return true
    }
    switch input.key {
    case .enter:
      if isOpen || state.isMultiple && options.allowsCustomValue && !trimmedText.isEmpty {
        if !input.isRepeat { enter(event) }
        return true
      }
      guard !input.isRepeat, input.modifiers.isEmpty, let form = options.field?.form else { return false }
      form.submit()
      return true
    case .tab:
      // Focus moves on by itself.
      popup.close(PopupCloseRequest(reason: .focusOut, event: event))
      return false
    case .backspace:
      guard state.isMultiple, state.query.isEmpty, let last = state.value.last else { return false }
      remove(last, event: event)
      return true
    case .left, .right:
      guard state.query.isEmpty, isBack(input.key), let last = chips.last else { return false }
      return context.host.focus(last)
    default: return false
    }
  }

  /// The highlighted option, else the one the text names, else a new one, else the text itself.
  private func enter(_ event: InputEvent) {
    if popup.isOpen, let key = listbox.highlighted { return choose(key, event: event) }
    let text = trimmedText
    if !text.isEmpty, let named = item(labelled: text, in: listbox.matches) { return choose(named.key, event: event) }
    if showsCreate { return create(event) }
    if commitText(.inputChange, event), !state.isMultiple {
      popup.close(PopupCloseRequest(reason: .itemPress, event: event))
    }
  }

  private func isBack(_ key: Key) -> Bool { (key == .left) == (context.host.layoutDirection == .leftToRight) }
  private var chips: [PartRef] { context.elements("chip").map(\.ref) }

  func chipKey(_ key: String, _ input: KeyPress) -> Bool {
    let chips = chips
    guard let index = chips.firstIndex(where: { $0.key == key }) else { return false }
    switch input.key {
    case .left, .right:
      let isBack = isBack(input.key)
      let next = index + (isBack ? -1 : 1)
      if chips.indices.contains(next) { context.host.focus(chips[next]) } else if !isBack { focusField() }
    case .backspace, .delete:
      let near = index > 0 ? chips[index - 1] : chips.count > 1 ? chips[1] : nil
      remove(key, event: .key(input))
      if state.value.contains(key) { return true }
      if near.map({ !context.host.focus($0) }) ?? true { focusField() }
    case .escape: focusField()
    default: return false
    }
    return true
  }

  // MARK: Focus

  /// Focus came to one of its parts, or left them all, which closes the list.
  func focusChanged(_ input: FocusInput) {
    options.field?.focusChanged(input)
    guard !input.isFocused, input.other?.instance != context.id else { return }
    if popup.isOpen {
      popup.close(PopupCloseRequest(reason: .focusOut, event: .focus(input)))
    } else if state.isDirty {
      revert(.focusOut)
    }
  }

  func fieldLeft() {
    _ = context.host.after(0) { [weak self] in
      guard let self, context.element("input") == nil else { return }
      popup.anchorHidden()
    }
  }

  func describe(_ semantics: inout Semantics) {
    semantics.label = options.label
    if context.element("label") != nil { semantics.labelledBy = context.ref("label") }
    semantics.placeholder = options.placeholder
    semantics.value = state.query
    semantics.isDisabled = state.isDisabled
    semantics.isReadOnly = state.isReadOnly
    semantics.isRequired = state.isRequired
    semantics.hasPopup = .listbox
    semantics.isExpanded = popup.isOpen
    if state.popup.isMounted { semantics.controls = context.element("list")?.ref ?? popup.content }
    if popup.isOpen { semantics.activeDescendant = listbox.activeDescendant }
    options.field?.describe(&semantics)
  }
}
