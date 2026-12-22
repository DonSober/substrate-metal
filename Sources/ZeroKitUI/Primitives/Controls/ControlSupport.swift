// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/forms and foundation/kernel/change.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit.

/// What every control with a value may be given: a field to report to, and its own `isDisabled`.
@MainActor protocol FieldControlOptions {
  var isDisabled: Bool { get }
  var field: FieldModel? { get }
}
extension FieldControlOptions {
  var isDisabledNow: Bool { isDisabled || field?.state.isDisabled ?? false }
}

extension PrimitiveContext where Options: FieldControlOptions {
  /// Reports the control's value to its field for as long as it lives, and follows the field's
  /// `isDisabled`. The field is taken once, when the instance is made.
  func joinField(_ slot: String, value: @escaping @MainActor (State) -> FieldValue,
                 disabled: WritableKeyPath<State, Bool>, reset: @escaping @MainActor () -> Void) {
    guard let field = options.field else { return }
    onDestroy(field.join(ref(slot), host: host, value: value(state), reset: reset) { [weak self] _ in
      guard let self else { return }
      let isDisabled = options.isDisabledNow
      store.update { $0[keyPath: disabled] = isDisabled }
    })
    onDestroy(store.subscribe { old, new in
      if value(old) != value(new) { field.setValue(value(new)) }
    })
  }
}

extension PrimitiveContext {
  /// `change` for a value that can be nil. The kernel's own drops a change to nil, since it can't
  /// tell "no change under way" from "changing to nil".
  @discardableResult func changeOptional<Value: Equatable>(
    _ key: WritableKeyPath<State, Value?>, _ control: KeyPath<Options, Control<Value?>>, to value: Value?,
    reason: ChangeReason, event: InputEvent? = nil
  ) -> Bool {
    if value != nil { return change(key, control, to: value, reason: reason, event: event) }
    let old = state[keyPath: key]
    guard old != nil else { return false }
    let details = ChangeDetails(reason: reason, event: event)
    let isControlled = options[keyPath: control].isControlled
    options[keyPath: control].onChange?(nil, details)
    // A callback that asked for another value has set it already.
    if !details.isCanceled, !isControlled, state[keyPath: key] == old { store.update { $0[keyPath: key] = nil } }
    return !details.isCanceled
  }
}

extension SlotContext {
  /// Another part, if it's on screen, for semantics that point at one.
  func shown(_ slot: String, _ key: String = "") -> PartRef? {
    let ref = ref(slot, key)
    return host.part(ref) == nil ? nil : ref
  }
}

extension InputEvent {
  /// Whether two events are of one kind, so the one that ended an interaction can stand for it.
  func isSameKind(as other: InputEvent?) -> Bool {
    switch (self, other) {
    case (.pointer, .pointer), (.key, .key), (.scroll, .scroll), (.focus, .focus), (.accessibility, .accessibility): true
    default: false
    }
  }
}

enum ControlTiming {
  /// The host sends no key up, so step keys commit once none has come for this long. It outlasts
  /// the usual delay before a held key repeats.
  static let keyCommit = 0.5
  /// A wheel has no release either.
  static let wheelCommit = 0.3
  static let repeatDelay = 0.4
  static let repeatInterval = 0.06
  static let pendingAnnouncement = 1.0
  /// How far a press moves before it's a drag, in points.
  static let dragThreshold = 3.0
}

/// Values sorted by where they are in `order`. Ones missing from it keep their place at the end.
func inOrder(_ values: [String], _ order: [String]) -> [String] {
  let rank = Dictionary(order.enumerated().map { ($0.element, $0.offset) }) { first, _ in first }
  return values.enumerated()
    .sorted { (rank[$0.element] ?? .max, $0.offset) < (rank[$1.element] ?? .max, $1.offset) }
    .map(\.element)
}
