// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/forms/text-field.ts and components/input/input.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. The adapter's editor sends its text through setText, and Enter or leaving the field commits.

public struct InputOptions: FieldControlOptions {
  /// `onCommit` runs when Enter is pressed or focus leaves, if the text changed since the last one.
  public var value: Control<String>
  public var label: String?
  public var placeholder: String?
  public var clearLabel = "Clear"
  /// Says it's a search field. It behaves the same.
  public var isSearch = false
  public var isDisabled = false
  public var isReadOnly = false
  public var isRequired = false
  public var field: FieldModel?
  public init(_ value: Control<String> = Control(initial: ""), _ configure: (inout InputOptions) -> Void = { _ in }) {
    self.value = value
    configure(&self)
  }
}

public struct InputState: Equatable {
  public var value: String
  public var isSearch = false
  public var isDisabled = false
  public var isReadOnly = false
  public var isRequired = false
  public var isFilled: Bool { !value.isEmpty }
  public var isLocked: Bool { isDisabled || isReadOnly }
}

@MainActor public final class InputApi {
  private let context: PrimitiveContext<InputOptions, InputState>
  private var startValue: String
  private var pending: (reason: ChangeReason, event: InputEvent?)?
  /// What a controlled input asked for, until its owner answers with new options.
  private var asked: String?

  init(_ context: PrimitiveContext<InputOptions, InputState>) {
    self.context = context
    startValue = context.state.value
    context.onOptions { [weak self] _ in self?.asked = nil }
    context.joinField("control", value: { .text($0.value) }, disabled: \.isDisabled) { [weak self] in self?.reset() }
  }

  public var field: FieldModel? { context.options.field }
  public var value: String { context.state.value }

  /// Sets the value from code. Returns false when that was canceled or changed nothing.
  @discardableResult public func setValue(_ value: String, reason: ChangeReason = .imperative,
                                          event: InputEvent? = nil) -> Bool { change(value, reason, event) }
  /// The editor's text changed. Returns false when that was refused; the editor then goes back to
  /// `value`. A controlled input answers with its next options.
  @discardableResult public func setText(_ text: String, event: InputEvent? = nil) -> Bool {
    guard !context.state.isLocked else { return false }
    return text == value || write(text, .inputChange, event)
  }
  /// Empties the field as the clear button does, and focuses it.
  @discardableResult public func clear(event: InputEvent? = nil) -> Bool {
    guard !context.state.isLocked else { return false }
    let isDone = write("", .clearPress, event)
    focus()
    return isDone
  }
  /// Reports the value, if it changed since the last commit.
  public func commit(event: InputEvent? = nil) {
    guard let last = pending else { return }
    pending = nil
    let value = asked ?? value
    guard value != startValue else { return }
    context.commit(\.value, value, reason: last.reason, event: event?.isSameKind(as: last.event) == true ? event : last.event)
  }
  @discardableResult public func focus() -> Bool { context.host.focus(context.ref("control")) }
  /// A controlled one keeps its value.
  public func reset() {
    guard !context.options.value.isControlled else { return }
    pending = nil
    change(context.options.value.initial, .reset, nil)
  }

  fileprivate func key(_ press: KeyPress) -> Bool {
    switch press.key {
    case .enter where press.modifiers.isEmpty:
      commit(event: .key(press))
      guard !press.isRepeat, let form = field?.form else { return false }
      form.submit()
      return true
    // Escape empties a filled field that has a clear button, and a dialog around it stays open.
    case .escape where context.state.isFilled && !context.state.isLocked && context.element("clear") != nil:
      clear(event: .key(press))
      return true
    default: return false
    }
  }

  fileprivate func adjust(_ action: AccessibilityAction) -> Bool {
    guard case .setValue(let text) = action, setText(text, event: .accessibility(action)) else { return false }
    commit(event: .accessibility(action))
    return true
  }

  @discardableResult private func write(_ value: String, _ reason: ChangeReason, _ event: InputEvent?) -> Bool {
    let before = context.state.value
    guard change(value, reason, event) else { return false }
    if pending == nil { startValue = before }
    pending = (reason, event)
    return true
  }
  @discardableResult private func change(_ value: String, _ reason: ChangeReason, _ event: InputEvent?) -> Bool {
    if context.options.value.isControlled { asked = value }
    let isDone = context.change(\.value, \.value, to: value, reason: reason, event: event)
    if !isDone { asked = nil }
    return isDone
  }

  fileprivate func describe(_ semantics: inout Semantics) {
    let state = context.state
    semantics.label = context.options.label
    semantics.placeholder = context.options.placeholder
    semantics.value = state.value
    semantics.isDisabled = state.isDisabled
    semantics.isReadOnly = state.isReadOnly
    semantics.isRequired = state.isRequired
    field?.describe(&semantics)
  }
  fileprivate var clearLabel: String { context.options.clearLabel }
}

@MainActor public struct InputSlots {
  /// The field and what's around its text. A press on its icons focuses the field, as a label would.
  public let root = Slot<InputState, InputApi, Void>(
    "root",
    onPointer: { part, input in
      if input.phase == .down, input.button == 0 { part.api.focus() }
      return false
    })
  /// Where the adapter puts a text editor. It shows `api.value` and sends edits to `api.setText`.
  public let control = Slot<InputState, InputApi, Void>(
    "control", role: { $0.state.isSearch ? .searchField : .textField },
    focus: { $0.state.isDisabled ? .none : .tabStop },
    semantics: { part in Semantics { part.api.describe(&$0) } },
    onKey: { part, key in part.api.key(key) },
    onFocus: { part, input in
      if !input.isFocused { part.api.commit(event: .focus(input)) }
      part.api.field?.focusChanged(input)
    },
    onAction: { part, action in part.api.adjust(action) })
  /// There while the field has text it can clear. It takes no focus, so a press doesn't commit the
  /// text it's about to clear; Escape is its key.
  public let clear = Slot<InputState, InputApi, Void>(
    "clear", role: { _ in .button }, present: { $0.state.isFilled && !$0.state.isLocked },
    semantics: { part in Semantics { $0.label = part.api.clearLabel; $0.controls = part.ref("control") } },
    press: { part, event in part.api.clear(event: event) })
}

@MainActor public let input = definePrimitive(
  name: "input",
  state: { InputState(value: $0.value.start) },
  sync: { (options: InputOptions, state: inout InputState) in
    options.value.sync(&state.value)
    state.isSearch = options.isSearch
    state.isDisabled = options.isDisabledNow
    state.isReadOnly = options.isReadOnly
    state.isRequired = options.isRequired
  },
  api: InputApi.init, slots: InputSlots())
