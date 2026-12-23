// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/button/button.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with async functions in place of promises.

/// What a press of a button does.
public enum ButtonAction {
  case run(@MainActor (InputEvent?) throws -> Void)
  /// Shows as pending, and ignores presses, until it returns.
  case wait(@MainActor (InputEvent?) async throws -> Void)
  case submit(FormModel)
  case reset(FormModel)
}

public struct ButtonOptions {
  public var action: ButtonAction
  /// Names the button when its content doesn't.
  public var label: String?
  /// For a button that is one of a set, like a row of a list: whether it's the chosen one, which
  /// VoiceOver then says. Leave nil for a button that isn't.
  public var isSelected: Bool?
  public var isDisabled = false
  /// Keeps a disabled button on the Tab path, so it can say why it's disabled.
  public var isFocusableWhenDisabled = false
  /// Spoken once the button has been pending for a second. Empty says nothing.
  public var pendingAnnouncement = "Loading"
  public init(_ action: ButtonAction, _ configure: (inout ButtonOptions) -> Void = { _ in }) {
    self.action = action
    configure(&self)
  }
}

public struct ButtonState: Equatable {
  public var label: String?
  public var isSelected: Bool?
  public var isDisabled = false
  public var isFocusableWhenDisabled = false
  public var isPending = false
  /// The last press threw. `api.error` is what. The next press clears it.
  public var hasFailed = false
}

@MainActor public final class ButtonApi {
  private let context: PrimitiveContext<ButtonOptions, ButtonState>
  public private(set) var error: (any Error)?
  private var running: Task<Void, Never>?
  private var stopAnnouncement: Cleanup?

  init(_ context: PrimitiveContext<ButtonOptions, ButtonState>) {
    self.context = context
    context.onDestroy { [weak self] in
      self?.running?.cancel()
      self?.stopAnnouncement?()
    }
  }

  public func press(_ event: InputEvent? = nil) {
    guard !context.state.isDisabled, !context.state.isPending else { return }
    finish(nil)
    switch context.options.action {
    case .run(let body): do { try body(event) } catch { finish(error) }
    case .submit(let form): form.submit()
    case .reset(let form): form.reset()
    case .wait(let body):
      context.store.update { $0.isPending = true }
      let message = context.options.pendingAnnouncement
      if !message.isEmpty {
        stopAnnouncement = context.host.after(ControlTiming.pendingAnnouncement) { [weak context] in
          context?.host.announce(message)
        }
      }
      running = Task { [weak self] in
        var failure: (any Error)?
        do { try await body(event) } catch { failure = error }
        guard !Task.isCancelled else { return }
        self?.finish(failure)
      }
    }
  }

  private func finish(_ failure: (any Error)?) {
    stopAnnouncement?()
    stopAnnouncement = nil
    error = failure
    context.store.update { $0.isPending = false; $0.hasFailed = failure != nil }
  }
}

@MainActor public struct ButtonSlots {
  public let root = Slot<ButtonState, ButtonApi, Void>(
    "root", role: { _ in .button },
    focus: { $0.state.isDisabled && !$0.state.isFocusableWhenDisabled ? .none : .tabStop },
    semantics: { part in
      Semantics {
        $0.label = part.state.label
        $0.isSelected = part.state.isSelected
        $0.isDisabled = part.state.isDisabled || part.state.isPending
        $0.isBusy = part.state.isPending
      }
    },
    press: { part, event in part.api.press(event) })
}

@MainActor public let button = definePrimitive(
  name: "button",
  state: { _ in ButtonState() },
  sync: { (options: ButtonOptions, state: inout ButtonState) in
    state.label = options.label
    state.isSelected = options.isSelected
    state.isDisabled = options.isDisabled
    state.isFocusableWhenDisabled = options.isFocusableWhenDisabled
  },
  api: ButtonApi.init, slots: ButtonSlots())
