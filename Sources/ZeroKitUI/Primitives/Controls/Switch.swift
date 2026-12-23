// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/switch/switch.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit.

public struct SwitchOptions: FieldControlOptions {
  public var isOn: Control<Bool>
  public var label: String?
  public var isDisabled = false
  public var isReadOnly = false
  public var isRequired = false
  public var field: FieldModel?
  public init(_ isOn: Control<Bool> = Control(initial: false), _ configure: (inout SwitchOptions) -> Void = { _ in }) {
    self.isOn = isOn
    configure(&self)
  }
}

public struct SwitchState: Equatable {
  public var isOn: Bool
  public var label: String?
  public var isDisabled = false
  public var isReadOnly = false
  public var isRequired = false
}

@MainActor public final class SwitchApi {
  private let context: PrimitiveContext<SwitchOptions, SwitchState>
  public let control: ToggleControl

  init(_ context: PrimitiveContext<SwitchOptions, SwitchState>) {
    self.context = context
    control = ToggleControl(
      status: { [unowned context] in
        let state = context.state
        return ToggleControl.Status(checked: CheckedState(state.isOn), isDisabled: state.isDisabled,
                                    isReadOnly: state.isReadOnly, isRequired: state.isRequired)
      },
      latest: { [unowned context] in CheckedState(context.latest(\.isOn)) },
      write: { [unowned context] in context.change(\.isOn, \.isOn, to: $0 == .on, reason: $1, event: $2) },
      submit: { [weak field = context.options.field] in field?.form?.submit() })
    context.joinField("root", value: { .flag($0.isOn) }, disabled: \.isDisabled) { [weak self] in self?.reset() }
  }

  public var field: FieldModel? { context.options.field }
  public var isOn: Bool { context.state.isOn }
  /// Disabled and read-only switches ignore it.
  @discardableResult public func setOn(_ isOn: Bool, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    control.set(CheckedState(isOn), reason: reason, event: event)
  }
  @discardableResult public func toggle(reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    control.toggle(reason: reason, event: event)
  }
  /// A controlled one keeps its value.
  public func reset() {
    guard !context.options.isOn.isControlled else { return }
    context.change(\.isOn, \.isOn, to: context.options.isOn.initial, reason: .reset)
  }
}

@MainActor public struct SwitchSlots {
  public let root = Slot<SwitchState, SwitchApi, Void>(
    "root", role: { _ in .switch },
    focus: { $0.state.isDisabled ? .none : .tabStop },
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
  /// The part that slides.
  public let thumb = Slot<SwitchState, SwitchApi, Void>("thumb", semantics: { _ in Semantics { $0.isHidden = true } })
}

/// `switch` is Swift's own word.
@MainActor public let switchControl = definePrimitive(
  name: "switch",
  state: { SwitchState(isOn: $0.isOn.start) },
  sync: { (options: SwitchOptions, state: inout SwitchState) in
    options.isOn.sync(&state.isOn)
    state.label = options.label
    state.isDisabled = options.isDisabledNow
    state.isReadOnly = options.isReadOnly
    state.isRequired = options.isRequired
  },
  api: SwitchApi.init, slots: SwitchSlots())
