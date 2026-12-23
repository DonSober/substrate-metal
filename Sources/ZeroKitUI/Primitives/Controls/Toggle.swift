// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/toggle/toggle.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Groups of toggles are a primitive of their own.

public struct ToggleOptions {
  /// `mixed` is partly pressed, like Bold over text that's only partly bold. A press asks for `on`.
  public var pressed: Control<CheckedState>
  public var label: String?
  public var isDisabled = false
  public var isFocusableWhenDisabled = false
  public init(_ pressed: Control<CheckedState> = Control(initial: .off), _ configure: (inout ToggleOptions) -> Void = { _ in }) {
    self.pressed = pressed
    configure(&self)
  }
}

public struct ToggleState: Equatable {
  public var pressed: CheckedState
  public var label: String?
  public var isDisabled = false
  public var isFocusableWhenDisabled = false
}

@MainActor public final class ToggleApi {
  private let context: PrimitiveContext<ToggleOptions, ToggleState>
  init(_ context: PrimitiveContext<ToggleOptions, ToggleState>) { self.context = context }

  public var isPressed: Bool { context.state.pressed == .on }
  @discardableResult public func setPressed(_ isPressed: Bool, reason: ChangeReason = .imperative,
                                            event: InputEvent? = nil) -> Bool {
    !context.state.isDisabled
      && context.change(\.pressed, \.pressed, to: CheckedState(isPressed), reason: reason, event: event)
  }
  @discardableResult public func toggle(reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    setPressed(context.latest(\.pressed) != .on, reason: reason, event: event)
  }
}

@MainActor public struct ToggleSlots {
  public let root = Slot<ToggleState, ToggleApi, Void>(
    "root", role: { _ in .button },
    focus: { $0.state.isDisabled && !$0.state.isFocusableWhenDisabled ? .none : .tabStop },
    semantics: { part in
      Semantics {
        $0.label = part.state.label
        $0.isDisabled = part.state.isDisabled
        $0.isPressed = part.state.pressed == .on
        if part.state.pressed == .mixed { $0.checked = .mixed }
      }
    },
    press: { part, event in part.api.toggle(reason: .press, event: event) })
}

@MainActor public let toggle = definePrimitive(
  name: "toggle",
  state: { ToggleState(pressed: $0.pressed.start) },
  sync: { (options: ToggleOptions, state: inout ToggleState) in
    options.pressed.sync(&state.pressed)
    state.label = options.label
    state.isDisabled = options.isDisabled
    state.isFocusableWhenDisabled = options.isFocusableWhenDisabled
  },
  api: ToggleApi.init, slots: ToggleSlots())
