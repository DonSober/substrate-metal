// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/forms/toggle-control.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, without form posting.

extension CheckedState {
  public init(_ isOn: Bool) { self = isOn ? .on : .off }
}

/// What Checkbox and Switch share: a press flips it, mixed becomes on, Enter submits the form around
/// it and never toggles, and disabled or read-only stops them all.
@MainActor public struct ToggleControl {
  public struct Status: Equatable, Sendable {
    public var checked: CheckedState
    public var isDisabled = false
    public var isReadOnly = false
    public var isRequired = false
    public init(checked: CheckedState, isDisabled: Bool = false, isReadOnly: Bool = false, isRequired: Bool = false) {
      self.checked = checked
      self.isDisabled = isDisabled
      self.isReadOnly = isReadOnly
      self.isRequired = isRequired
    }
    public var isLocked: Bool { isDisabled || isReadOnly }
    /// Required and not on. Mixed doesn't count.
    public var isMissing: Bool { isRequired && checked != .on }
  }

  private let status: @MainActor () -> Status
  private let latest: @MainActor () -> CheckedState
  private let write: @MainActor (CheckedState, ChangeReason, InputEvent?) -> Bool
  private let submit: @MainActor () -> Void

  /// - Parameters:
  ///   - latest: The state a press flips, when that's ahead of `status`, like one a controlled owner
  ///     was just asked for.
  ///   - write: Asks for a new state. Returns false when that was refused.
  ///   - submit: Submits the form the control is in, if any.
  public init(status: @escaping @MainActor () -> Status,
              latest: (@MainActor () -> CheckedState)? = nil,
              write: @escaping @MainActor (CheckedState, ChangeReason, InputEvent?) -> Bool,
              submit: @escaping @MainActor () -> Void = {}) {
    self.status = status
    self.latest = latest ?? { status().checked }
    self.write = write
    self.submit = submit
  }

  @discardableResult public func set(_ checked: CheckedState, reason: ChangeReason = .imperative,
                                     event: InputEvent? = nil) -> Bool {
    !status().isLocked && write(checked, reason, event)
  }
  @discardableResult public func toggle(reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    set(CheckedState(latest() != .on), reason: reason, event: event)
  }

  /// Takes Enter before it becomes a press.
  public func key(_ press: KeyPress) -> Bool {
    guard press.key == .enter, press.modifiers.isEmpty else { return false }
    if !press.isRepeat { submit() }
    return true
  }

  public func describe(_ semantics: inout Semantics) {
    let status = status()
    semantics.checked = status.checked
    semantics.isDisabled = status.isDisabled
    semantics.isReadOnly = status.isReadOnly
    semantics.isRequired = status.isRequired
  }
}
