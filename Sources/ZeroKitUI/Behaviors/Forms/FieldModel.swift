// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/field and foundation/forms.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, as a model that controls report to, with rules in place of the browser's validation.

/// A control's value, as its field and form see it.
public enum FieldValue: Equatable, Sendable {
  case empty
  case flag(Bool)
  case text(String)
  case number(Double)
  case numbers([Double])
  case texts([String])

  /// What `isRequired` refuses: no text, no number, nothing checked.
  public var isMissing: Bool {
    switch self {
    case .empty: true
    case .flag(let isOn): !isOn
    case .text(let text): text.isEmpty
    case .texts(let texts): texts.isEmpty
    case .number, .numbers: false
    }
  }
}

/// One thing wrong with a field.
public struct FieldProblem: Equatable, Sendable {
  public enum Kind: Hashable, Sendable {
    case valueMissing, typeMismatch, patternMismatch, tooLong, tooShort, rangeUnderflow, rangeOverflow, stepMismatch
    case badInput, custom
  }
  public var kind: Kind
  public var message: String
  public init(_ kind: Kind = .custom, _ message: String) {
    self.kind = kind
    self.message = message
  }
}

/// Ties a control to its label, description and errors, and to its form. Problems show once a submit
/// finds them, or at once when the owner sets `isInvalid`. The control reports its value and focus
/// here (`join`) and reads its name and errors back (`describe`). A control with a field is required
/// when the field is: only the field's `isRequired` is checked.
@MainActor public final class FieldModel {
  public struct State: Equatable {
    public var value: FieldValue = .empty
    /// What the value started as. A reset returns to it.
    public var initial: FieldValue = .empty
    public var isDisabled = false
    public var isRequired = false
    /// The owner's verdict: true shows the field as invalid now, false never, nil leaves it to the rules.
    public var isInvalid: Bool?
    /// Focus has been in the control and left it.
    public var isTouched = false
    public var isFocused = false
    /// A submit found the field invalid, so its problems show until a reset.
    public fileprivate(set) var isRevealed = false
    public fileprivate(set) var problems: [FieldProblem] = []
    /// Messages from outside, like a server's, until the next edit.
    public fileprivate(set) var outsideErrors: [String] = []

    public var isDirty: Bool { value != initial }
    /// Whether the field shows as invalid.
    public var showsInvalid: Bool {
      isInvalid ?? (!outsideErrors.isEmpty || (isRevealed && !problems.isEmpty))
    }
    /// Whether the rules pass, once shown. Never while the owner decides.
    public var showsValid: Bool { isInvalid == nil && isRevealed && problems.isEmpty && outsideErrors.isEmpty }
    /// The messages to show now.
    public var errors: [String] {
      guard showsInvalid, !isDisabled else { return [] }
      return outsideErrors + problems.map(\.message)
    }
    /// Whether an error made for one kind of problem shows. With nil, any problem shows it.
    public func shows(_ kind: FieldProblem.Kind?) -> Bool {
      guard !isDisabled, showsInvalid else { return false }
      guard let kind else { return true }
      return isInvalid == nil && isRevealed && problems.contains { $0.kind == kind }
    }
  }

  public typealias Rule = @MainActor (FieldValue) -> FieldProblem?

  /// The name its value has in the form.
  public let name: String
  public let store = Store(State())
  /// What `isRequired` says about an empty control.
  public var missingMessage: String
  /// Checked in order on every change. All problems are kept.
  public var rules: [Rule] { didSet { validate() } }
  public fileprivate(set) weak var form: FormModel?
  /// Set by the `field` primitive while its parts are on screen.
  public var label: PartRef?
  public var descriptionPart: PartRef?
  public var errorPart: PartRef?
  public private(set) var control: PartRef?
  /// True while a submit reveals problems, when moving focus reads them out already.
  private(set) var isRevealing = false
  private weak var host: (any UIHost)?
  private var restore: (@MainActor () -> Void)?

  public init(_ name: String, isRequired: Bool = false, missingMessage: String = "Fill out this field.",
              rules: [Rule] = []) {
    self.name = name
    self.missingMessage = missingMessage
    self.rules = rules
    store.update { $0.isRequired = isRequired }
    validate()
  }

  public var state: State { store.state }

  public func setRequired(_ isRequired: Bool) { store.update { $0.isRequired = isRequired }; validate() }
  public func setDisabled(_ isDisabled: Bool) { store.update { $0.isDisabled = isDisabled } }
  /// Setting or clearing the owner's verdict starts the field's own validation over.
  public func setInvalid(_ isInvalid: Bool?) {
    store.update {
      if ($0.isInvalid == nil) != (isInvalid == nil) { $0.isRevealed = false }
      $0.isInvalid = isInvalid
    }
  }
  public func setErrors(_ errors: [String]) { store.update { $0.outsideErrors = errors } }

  // MARK: For the control

  /// The control this field is for. One field has one control. Returns what to run as it goes.
  ///
  /// - Parameters:
  ///   - part: The control, or the group around its parts.
  ///   - reset: Puts the control back to its starting value.
  ///   - changed: Runs when the field changes, so the control can follow `isDisabled`.
  public func join(_ part: PartRef, host: any UIHost, value: FieldValue, reset: @escaping @MainActor () -> Void,
                   changed: @escaping @MainActor (State) -> Void = { _ in }) -> Cleanup {
    control = part
    self.host = host
    restore = reset
    store.update { $0.value = value; $0.initial = value }
    validate()
    let unsubscribe = store.subscribe { [weak host] old, new in
      changed(new)
      if old != new { host?.invalidate() }
    }
    return { [weak self] in
      unsubscribe()
      guard let self, control == part else { return }
      control = nil
      restore = nil
    }
  }

  /// The control's value changed. An edit clears errors from outside.
  public func setValue(_ value: FieldValue) {
    guard value != state.value else { return }
    store.update { $0.value = value; $0.outsideErrors = [] }
    validate()
  }

  /// Focus came to one of the control's parts, or left it. Moving between its parts is neither.
  public func focusChanged(_ input: FocusInput) {
    if let other = input.other, other.instance == control?.instance { return }
    store.update {
      if $0.isFocused, !input.isFocused { $0.isTouched = true }
      $0.isFocused = input.isFocused
    }
  }

  /// Names and describes the control, and marks it required, invalid or disabled. The label wins
  /// over the control's own.
  public func describe(_ semantics: inout Semantics) {
    if let label { semantics.labelledBy = label }
    let described = state.errors.isEmpty ? descriptionPart : errorPart ?? descriptionPart
    if let described { semantics.describedBy = described }
    semantics.isRequired = semantics.isRequired || state.isRequired
    semantics.isInvalid = state.showsInvalid
    semantics.isDisabled = semantics.isDisabled || state.isDisabled
  }

  // MARK: For the label and the form

  /// What a press on the label does: focuses the control, and presses one that toggles or is a
  /// plain button. One that opens a popup only takes focus.
  public func activate(_ event: InputEvent? = nil) {
    guard !state.isDisabled, let control, let part = host?.part(control) else { return }
    focusControl()
    switch part.role {
    case .checkbox, .switch, .radio: part.press(event)
    case .button where part.semantics.isExpanded == nil: part.press(event)
    default: break
    }
  }

  /// Focuses the control, or the Tab stop inside one that is a group.
  @discardableResult public func focusControl() -> Bool {
    guard let host, let control, let part = host.part(control) else { return false }
    if part.focusPolicy != .none { return host.focus(control) }
    return host.tabStops(in: control).first.map { host.focus($0) } ?? false
  }

  /// Runs the rules again. Whether they pass; a disabled field always does.
  @discardableResult public func validate() -> Bool {
    let state = state
    var problems = rules.compactMap { $0(state.value) }
    if state.isRequired, state.value.isMissing { problems.insert(FieldProblem(.valueMissing, missingMessage), at: 0) }
    store.update { $0.problems = problems }
    return problems.isEmpty || state.isDisabled
  }

  /// Puts the control back to where it started and hides its problems.
  public func reset() {
    restore?()
    store.update { $0.isRevealed = false; $0.isTouched = false; $0.outsideErrors = [] }
  }

  fileprivate func reveal() {
    isRevealing = true
    store.update { $0.isRevealed = true }
    isRevealing = false
  }
  fileprivate var order: Int { control.flatMap { host?.part($0)?.order } ?? .max }
}

/// Collects fields, checks them and submits their values. It posts nothing: `onSubmit` gets the
/// values by name.
@MainActor public final class FormModel {
  public struct State: Equatable {
    /// Whether `onSubmit` is still running. Submits do nothing meanwhile.
    public var isSubmitting = false
    /// How many submits passed validation.
    public var submissions = 0
    /// Whether the last `onSubmit` threw. `error` is what.
    public var hasFailed = false
  }
  public typealias Values = [String: FieldValue]

  public let store = Store(State())
  public private(set) var error: (any Error)?
  public var onSubmit: @MainActor (Values) async throws -> Void
  /// Runs when a submit finds fields invalid, with them in screen order.
  public var onInvalid: (@MainActor ([FieldModel]) -> Void)?
  private var joined: [FieldModel] = []
  private var running: Task<Void, Never>?

  public init(fields: [FieldModel] = [], onSubmit: @escaping @MainActor (Values) async throws -> Void) {
    self.onSubmit = onSubmit
    for field in fields { add(field) }
  }

  public var state: State { store.state }

  /// The fields in the order they're on screen, then the ones that aren't, as added.
  public var fields: [FieldModel] {
    joined.enumerated().sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }.map(\.element)
  }

  @discardableResult public func add(_ field: FieldModel) -> Cleanup {
    if !joined.contains(where: { $0 === field }) { joined.append(field) }
    field.form = self
    return { [weak self, weak field] in
      guard let self, let field else { return }
      joined.removeAll { $0 === field }
      if field.form === self { field.form = nil }
    }
  }

  /// Every enabled field's value, by name.
  public var values: Values {
    Dictionary(fields.filter { !$0.state.isDisabled }.map { ($0.name, $0.state.value) }) { _, last in last }
  }
  public var isDirty: Bool { joined.contains(where: \.state.isDirty) }

  /// Shows what's wrong and focuses the first invalid field, or hands the values to `onSubmit`.
  /// Returns whether it did. A field its owner calls invalid doesn't stop a submit; its rules do.
  @discardableResult public func submit() -> Bool {
    guard !state.isSubmitting else { return false }
    let invalid = fields.filter { !$0.validate() }
    for field in fields { field.reveal() }
    guard invalid.isEmpty else {
      _ = invalid.first { $0.focusControl() }
      onInvalid?(invalid)
      return false
    }
    error = nil
    store.update { $0.isSubmitting = true; $0.submissions += 1; $0.hasFailed = false }
    let values = values
    running = Task { [weak self, onSubmit] in
      var failure: (any Error)?
      do { try await onSubmit(values) } catch { failure = error }
      guard let self, !Task.isCancelled else { return }
      error = failure
      store.update { $0.isSubmitting = false; $0.hasFailed = failure != nil }
    }
    return true
  }

  /// Stops waiting for `onSubmit`, and cancels its task.
  public func cancelSubmit() {
    running?.cancel()
    store.update { $0.isSubmitting = false }
  }

  public func reset() { for field in joined { field.reset() } }

  /// Shows a server's messages, by field name, and focuses the first. The next edit of a field clears its own.
  public func setErrors(_ errors: [String: [String]]) {
    for field in joined { field.setErrors(errors[field.name] ?? []) }
    _ = fields.first { !$0.state.outsideErrors.isEmpty && $0.focusControl() }
  }
}
