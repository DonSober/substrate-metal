// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/checkbox/checkbox.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. A checkbox in a group is one of the group's parts.

public struct CheckboxOptions: FieldControlOptions {
  public var checked: Control<CheckedState>
  public var label: String?
  public var isDisabled = false
  public var isReadOnly = false
  public var isRequired = false
  public var field: FieldModel?
  public init(_ checked: Control<CheckedState> = Control(initial: .off), _ configure: (inout CheckboxOptions) -> Void = { _ in }) {
    self.checked = checked
    configure(&self)
  }
}

public struct CheckboxState: Equatable {
  public var status: ToggleControl.Status
  public var label: String?
  public var checked: CheckedState { status.checked }
}

@MainActor public final class CheckboxApi {
  private let context: PrimitiveContext<CheckboxOptions, CheckboxState>
  public let control: ToggleControl

  init(_ context: PrimitiveContext<CheckboxOptions, CheckboxState>) {
    self.context = context
    control = ToggleControl(
      status: { [unowned context] in context.state.status },
      latest: { [unowned context] in context.latest(\.status.checked) },
      write: { [unowned context] in context.change(\.status.checked, \.checked, to: $0, reason: $1, event: $2) },
      submit: { [weak field = context.options.field] in field?.form?.submit() })
    context.joinField("root", value: { .flag($0.checked == .on) }, disabled: \.status.isDisabled) { [weak self] in
      self?.reset()
    }
  }

  public var field: FieldModel? { context.options.field }
  public var checked: CheckedState { context.state.checked }
  /// Disabled and read-only checkboxes ignore it.
  @discardableResult public func setChecked(_ checked: CheckedState, reason: ChangeReason = .imperative,
                                            event: InputEvent? = nil) -> Bool {
    control.set(checked, reason: reason, event: event)
  }
  @discardableResult public func toggle(reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    control.toggle(reason: reason, event: event)
  }
  /// A controlled one keeps its value.
  public func reset() {
    guard !context.options.checked.isControlled else { return }
    context.change(\.status.checked, \.checked, to: context.options.checked.initial, reason: .reset)
  }
}

/// Props of the part that shows a checkbox's mark.
public struct CheckboxIndicatorProps {
  /// Keeps the part while unchecked, so it can animate both ways.
  public var staysMounted: Bool
  public init(staysMounted: Bool = false) { self.staysMounted = staysMounted }
}

@MainActor public struct CheckboxSlots {
  public let root = Slot<CheckboxState, CheckboxApi, Void>(
    "root", role: { _ in .checkbox },
    focus: { $0.state.status.isDisabled ? .none : .tabStop },
    semantics: { part in
      Semantics {
        $0.label = part.state.label
        part.api.control.describe(&$0)
        part.api.field?.describe(&$0)
      }
    },
    press: { part, event in part.api.toggle(reason: .press, event: event) },
    onKey: { part, key in part.api.control.key(key) },
    onFocus: { part, input in part.api.field?.focusChanged(input) })
  /// The mark, there while checked or mixed.
  public let indicator = Slot<CheckboxState, CheckboxApi, CheckboxIndicatorProps>(
    "indicator", present: { $0.props.staysMounted || $0.state.checked != .off },
    semantics: { _ in Semantics { $0.isHidden = true } })
}

@MainActor public let checkbox = definePrimitive(
  name: "checkbox",
  state: { CheckboxState(status: ToggleControl.Status(checked: $0.checked.start)) },
  sync: { (options: CheckboxOptions, state: inout CheckboxState) in
    options.checked.sync(&state.status.checked)
    state.label = options.label
    state.status.isDisabled = options.isDisabledNow
    state.status.isReadOnly = options.isReadOnly
    state.status.isRequired = options.isRequired
  },
  api: CheckboxApi.init, slots: CheckboxSlots())
