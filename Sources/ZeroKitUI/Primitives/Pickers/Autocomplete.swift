// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/autocomplete/{autocomplete,autocomplete-api,autocomplete-parts}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. No links, sheets or item text parts. `completion` says what
// to select, since the editor is the adapter's.

import Foundation

public struct AutocompleteOptions: PopupOptionsProviding, FieldControlOptions {
  /// The suggestions. Keep the array rather than building it on each render.
  public var items: [ListEntry]
  /// Shown instead while the field is empty, like recent searches.
  public var emptyItems: [ListEntry]?
  /// The field's text, which can be anything.
  public var value: Control<String>
  public var popup = PopupOptions()
  /// Use `.none` for results that were filtered elsewhere.
  public var filter = ListFilter.contains
  /// Completes the text with the first suggestion that starts with it, and fills in what arrows
  /// highlight.
  public var completesInline = false
  /// Highlights the best match once something is typed, so Enter chooses it.
  public var autoHighlights = false
  public var opensOnFocus = false
  /// Choosing a suggestion also submits.
  public var submitsOnSelect = false
  /// Runs on Enter, with the text.
  public var onSubmit: (@MainActor (String) -> Void)?
  public var placeholder: String?
  public var label: String?
  /// Whether arrows go around the ends.
  public var loops = true
  public var status = PickerStatus.idle
  public var isDisabled = false
  public var isReadOnly = false
  public var isRequired = false
  public var field: FieldModel?
  public var onHighlight: (@MainActor (String?, Listbox.HighlightDetails) -> Void)?
  public var onLoadMore: (@MainActor () -> Void)?
  /// Words what VoiceOver hears, or keeps quiet with nil.
  public var announcement: (@MainActor (PickerAnnouncement) -> String?)?

  @MainActor public init(_ items: [ListEntry], value: Control<String> = Control(initial: ""),
                         _ configure: (inout AutocompleteOptions) -> Void = { _ in }) {
    self.items = items
    self.value = value
    configure(&self)
  }
}

public struct AutocompleteState: PopupStateProviding {
  public var popup: PopupState
  /// The field's text, with an inline completion if one shows.
  public var value: String
  /// What was typed, which filters. It differs from `value` while a suggestion fills the field in.
  public internal(set) var query: String
  public internal(set) var highlighted: String?
  public internal(set) var isDisabled = false
  public internal(set) var isReadOnly = false
  public internal(set) var isRequired = false
  public var isEditable: Bool { !isDisabled && !isReadOnly }
}

@MainActor public final class AutocompleteApi: PickerPopupApi {
  private let context: PrimitiveContext<AutocompleteOptions, AutocompleteState>
  public let popup: Popup
  private let pages = PickerPages()
  /// The text this asked for last. Any other that arrives, like from a controlled value, filters too.
  private var requested: String
  /// The end an arrow opens the list at.
  private var openingEnd: Listbox.Step?
  /// The highlight placed without being asked, until something else moves it.
  private var placed: String?
  private var isSettling = false
  /// What filtered before a choice, so the list doesn't change while it animates out.
  private var lastQuery: String?

  public private(set) lazy var listbox = Listbox(host: context.host, .init(
    items: { [unowned self] in isBlank ? options.emptyItems ?? options.items : options.items },
    query: { [unowned self] in filterQuery }, filter: { [unowned self] in filter },
    highlight: StateLink(context.store, \.highlighted), focus: { .virtual }, isActive: { [unowned self] in popup.isOpen },
    loops: { [unowned self] in options.loops },
    part: { [unowned self] in context.ref("item", $0) },
    onHighlight: { [unowned self] in options.onHighlight?($0, $1) }, onEnd: { [unowned self] in reachedEnd() }))
  private lazy var announcer = PickerAnnouncer(self, host: context.host) { [unowned self] in options.announcement }

  init(_ context: PrimitiveContext<AutocompleteOptions, AutocompleteState>) {
    self.context = context
    popup = Popup(context, kind: .combobox)
    requested = context.state.value
    popup.rules.trigger = { [unowned context] in context.ref("input") }
    popup.rules.usable = { [unowned context] in ["root", "input", "trigger", "clear", "label"].map { context.ref($0) } }
    popup.rules.willOpen = { [unowned self] _ in state.isEditable }
    popup.rules.onChange = { [unowned self] in $0 ? opened() : closed() }
    context.joinField("input", value: { .text($0.value) }, disabled: \.isDisabled) { [weak self] in self?.reset() }
    _ = announcer
    context.onDestroy(context.store.subscribe { [weak self] in self?.changed($0, $1) })
    context.onOptions { [weak self] _ in
      guard let self else { return }
      if popup.isOpen { settle(isFresh: false) }
      announcer.update()
    }
    context.onDestroy { [weak self] in self?.announcer.stop() }
    if state.popup.open { opened() }
  }

  private var state: AutocompleteState { context.state }
  private var options: AutocompleteOptions { context.options }
  private var isBlank: Bool { state.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

  // MARK: For callers

  /// The field's text.
  public var value: String { state.value }
  public var text: String { state.value }
  /// The part of the text that was filled in, in UTF-16, for the editor to select.
  public var completion: Range<Int>? {
    guard options.completesInline, state.value != state.query,
          foldedForMatching(state.value).hasPrefix(foldedForMatching(state.query)) else { return nil }
    let start = state.query.utf16.count, end = state.value.utf16.count
    return start <= end ? start..<end : nil
  }
  @discardableResult public func setValue(_ value: String, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    guard value != state.value else { return false }
    return write(value, reason, event)
  }
  @discardableResult public func clear(reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    guard state.isEditable, !state.value.isEmpty, write("", reason, event) else { return false }
    if popup.isOpen { settle() }
    return true
  }
  /// The editor's text changed: it filters, and the list opens. Returns false when that was refused.
  @discardableResult public func setText(_ text: String, event: InputEvent? = nil) -> Bool {
    guard state.isEditable else { return false }
    guard text != state.value else { return true }
    // Only text added at the end completes, so deleting a completion doesn't bring it back.
    let isInsertion = text.count > state.query.count && text.hasPrefix(state.query)
    let match = options.completesInline && isInsertion ? completion(for: text) : nil
    let completed = match.map { text + $0.label.dropFirst(text.count) } ?? text
    guard write(completed, .inputChange, event, query: text) else { return false }
    if !popup.isOpen { show(event, reason: .inputChange) }
    settle()
    return true
  }

  // MARK: PickerApi

  public var filterQuery: String {
    if let lastQuery, !popup.isOpen, state.popup.isMounted { return lastQuery }
    return state.query
  }
  public var filter: ListFilter { options.filter }
  public var status: PickerStatus { options.status }
  public var isListOpen: Bool { popup.isOpen }
  public var allowsMultiple: Bool { false }
  /// Suggestions fill the field in. None stays selected.
  public func isSelected(_ key: String) -> Bool { false }
  var label: String? { options.label }
  func focusField() { context.host.focus(context.ref("input")) }
  public func hover(_ key: String, _ input: PointerInput) {
    if popup.isOpen { listbox.hover(key, input) }
  }
  public func reachedEnd() {
    pages.reached(count: listbox.count, query: filterQuery, status: status, load: options.onLoadMore)
  }

  /// Fills the field with a suggestion's label and closes.
  public func choose(_ key: String, event: InputEvent? = nil) {
    guard fill(key, event) != nil else { return }
    if options.submitsOnSelect { submit() }
  }

  // MARK: Following the state

  private func fill(_ key: String, _ event: InputEvent?) -> String? {
    guard state.isEditable, listbox.canChoose(key), let item = listbox.item(key) else { return nil }
    lastQuery = filterQuery
    guard write(item.label, .itemPress, event) else { return nil }
    popup.close(PopupCloseRequest(reason: .itemPress, event: event))
    return item.label
  }

  /// Returns whether there was anything to submit to.
  @discardableResult private func submit() -> Bool {
    options.onSubmit?(state.value)
    options.field?.form?.submit()
    return options.onSubmit != nil || options.field?.form != nil
  }

  private func completion(for text: String) -> ListItem? {
    let needle = foldedForMatching(text)
    guard !needle.isEmpty else { return nil }
    return options.items.allItems.first { !$0.isDisabled && foldedForMatching($0.label).hasPrefix(needle) }
  }

  @discardableResult private func write(_ value: String, _ reason: ChangeReason, _ event: InputEvent?, query: String? = nil) -> Bool {
    guard state.isEditable || reason == .reset else { return false }
    requested = value
    if value != state.value, !context.change(\.value, \.value, to: value, reason: reason, event: event) { return false }
    // A change handler that set another value in its place has the query of that one.
    if requested == value { context.store.update { $0.query = query ?? value } }
    return true
  }

  private func reset() {
    if !options.value.isControlled { write(options.value.initial, .reset, nil) }
  }

  private func changed(_ old: AutocompleteState, _ new: AutocompleteState) {
    if old.highlighted != new.highlighted, !isSettling { placed = nil }
    if old.value != new.value, new.value != requested {
      requested = new.value
      context.store.update { $0.query = new.value }
    }
    announcer.update()
  }

  private func opened() {
    lastQuery = nil
    let end = openingEnd
    openingEnd = nil
    if let end { move(end, event: nil) } else { settle() }
  }

  private func closed() {
    lastQuery = lastQuery ?? state.query
    placed = nil
    openingEnd = nil
    listbox.highlight(nil)
  }

  /// After the text or the list changed. A highlight the user moved stays while its option does, and
  /// one placed for them follows the list.
  private func settle(isFresh: Bool = true) {
    guard popup.isOpen else { return }
    let isAutomatic = (options.autoHighlights || options.completesInline) && !isBlank
    let kept = listbox.highlighted
    let follows = isAutomatic && (isFresh || kept == nil || state.highlighted == placed)
    let best = follows ? (options.completesInline ? completion(for: state.query)?.key : nil) ?? listbox.firstMatch : nil
    let next = follows ? best : state.highlighted == placed && !isAutomatic ? nil : kept
    isSettling = true
    if next != state.highlighted { listbox.highlight(next) }
    isSettling = false
    if follows { placed = next }
  }

  /// Moves the highlight, which fills the field in with `completesInline`.
  private func move(_ step: Listbox.Step, event: InputEvent?) {
    listbox.move(step, event: event)
    guard options.completesInline, let key = listbox.highlighted, let item = listbox.item(key) else { return }
    write(item.label, .listNavigation, event, query: state.query)
  }

  // MARK: Keys

  func show(_ event: InputEvent?, reason: ChangeReason) {
    guard state.isEditable, !popup.isOpen, !options.popup.isDisabled else { return }
    popup.open(PopupOpenRequest(reason: reason, event: event))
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
      if input.key == .up, isOpen {
        popup.close(PopupCloseRequest(reason: .escapeKey, event: event))
        return true
      }
    }
    if let step = Listbox.step(for: input) {
      if isOpen {
        move(step, event: event)
        return true
      }
      guard step == .by(1) || step == .by(-1) else { return false }
      openingEnd = step == .by(1) ? .first : .last
      show(event, reason: .triggerPress)
      openingEnd = nil
      return true
    }
    switch input.key {
    case .enter:
      guard !input.isRepeat else { return isOpen }
      if isOpen, let key = listbox.highlighted {
        choose(key, event: event)
        return true
      }
      if isOpen { popup.close(PopupCloseRequest(reason: .inputCommit, event: event)) }
      return submit() || isOpen
    case .right, .end:
      // Moving the caret to the end takes the completion, so Escape keeps it.
      if completion != nil, !input.modifiers.contains(.shift) {
        context.store.update { $0.query = $0.value }
      }
      return false
    case .escape:
      // What was filled in comes back out before the list closes.
      if isOpen, state.value != state.query { write(state.query, .escapeKey, event) }
      return false
    case .tab:
      // Focus moves on by itself.
      if isOpen { popup.close(PopupCloseRequest(reason: .focusOut, event: event)) }
      return false
    default: return false
    }
  }

  // MARK: Focus

  func focusChanged(_ input: FocusInput) {
    options.field?.focusChanged(input)
    if input.isFocused {
      if options.opensOnFocus, input.other?.instance != context.id { show(.focus(input), reason: .triggerFocus) }
    } else if input.other?.instance != context.id, popup.isOpen {
      popup.close(PopupCloseRequest(reason: .focusOut, event: .focus(input)))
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
    semantics.value = state.value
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

@MainActor public struct AutocompleteSlots {
  typealias Parts = PickerParts<AutocompleteState, AutocompleteApi>
  public typealias Part = Slot<AutocompleteState, AutocompleteApi, Void>

  /// Around the field and what belongs to it. A press in it never closes the list.
  public let root = Part("root")
  /// Names the field. A press on it focuses that.
  public let label = Parts.label()
  /// The text field, where focus stays. The adapter's editor shows `api.text`, selects
  /// `api.completion` and sends edits to `api.setText`.
  public let input = Part(
    "input", role: { _ in .combobox }, focus: { $0.state.isDisabled ? .none : .tabStop },
    semantics: { part in Semantics { part.api.describe(&$0) } },
    onKey: { $0.api.key($1) },
    // The press goes on to the editor, for the caret.
    onPointer: { part, input in
      if input.phase == .down, input.button == 0 { part.api.show(.pointer(input), reason: .triggerPress) }
      return false
    },
    onFocus: { $0.api.focusChanged($1) },
    onAction: { part, action in
      switch action {
      case .setValue(let text): return part.api.setText(text, event: .accessibility(action))
      case .showMenu:
        part.api.toggle(.accessibility(action))
        return true
      default: return false
      }
    },
    bind: { part in { [weak api = part.api] in api?.fieldLeft() } })
  /// A button that opens and closes the list. It's off the Tab path.
  public let trigger = Part(
    "trigger", role: { _ in .button }, focus: { $0.state.isDisabled ? .none : .programmatic },
    semantics: { part in
      Semantics {
        $0.label = "Show suggestions"
        $0.isDisabled = !part.state.isEditable
        $0.hasPopup = .listbox
        $0.isExpanded = part.state.popup.open
      }
    },
    press: { part, event in part.api.toggle(event) },
    onFocus: { part, input in if input.isFocused { part.api.focusField() } })
  /// Empties the field. There while there's something to empty.
  public let clear = Part(
    "clear", role: { _ in .button },
    present: { $0.state.isEditable && !$0.state.value.isEmpty },
    focus: { _ in .programmatic },
    semantics: { part in Semantics { $0.label = "Clear"; $0.controls = part.ref("input") } },
    press: { part, event in
      part.api.clear(reason: .clearPress, event: event)
      part.api.focusField()
    },
    onFocus: { part, input in if input.isFocused { part.api.focusField() } })
  public let content = Parts.content()
  /// The suggestions, when the content holds more than them. Without it, `content` is the list.
  public let list = Parts.list()
  public let item = Parts.item()
  public let group = Parts.group()
  public let groupLabel = Parts.groupLabel()
  public let separator = Parts.separator()
  public let empty = Parts.empty()
  public let status = Parts.status()
}

/// A text field with suggestions. The value is the text, which needn't be one of them; a combobox
/// chooses from a list.
@MainActor public let autocomplete = definePrimitive(
  name: "autocomplete",
  state: { (options: AutocompleteOptions) in
    let text = options.value.start
    return AutocompleteState(popup: PopupState(options.popup, kind: .combobox), value: text, query: text)
  },
  sync: { (options: AutocompleteOptions, state: inout AutocompleteState) in
    state.popup.sync(options.popup, kind: .combobox)
    options.value.sync(&state.value)
    state.isDisabled = options.isDisabledNow
    state.isReadOnly = options.isReadOnly
    state.isRequired = options.isRequired
  },
  api: AutocompleteApi.init, slots: AutocompleteSlots())
