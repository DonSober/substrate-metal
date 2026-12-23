// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/kernel.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with a UIHost in place of the DOM.

import CoreGraphics
import Foundation

/// How the user caused a change. For analytics and focus choices, never for behavior.
public enum ChangeSource: String, Sendable {
  case mouse, touch, pen, keyboard, virtual, programmatic, agent
}

/// Why a value changed. The names are UI SDK's shared vocabulary.
public struct ChangeReason: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral {
  public let rawValue: String
  public init(rawValue: String) { self.rawValue = rawValue }
  public init(stringLiteral value: String) { rawValue = value }

  public static let triggerPress: Self = "trigger-press"
  public static let triggerHover: Self = "trigger-hover"
  public static let triggerFocus: Self = "trigger-focus"
  public static let itemPress: Self = "item-press"
  public static let itemHover: Self = "item-hover"
  public static let closePress: Self = "close-press"
  public static let press: Self = "press"
  public static let listNavigation: Self = "list-navigation"
  public static let outsidePress: Self = "outside-press"
  public static let escapeKey: Self = "escape-key"
  public static let focusOut: Self = "focus-out"
  public static let focusIn: Self = "focus-in"
  public static let windowBlur: Self = "window-blur"
  public static let submenuSwitch: Self = "submenu-switch"
  public static let parentClose: Self = "parent-close"
  public static let anchorHidden: Self = "anchor-hidden"
  public static let itemRemoved: Self = "item-removed"
  public static let reset: Self = "reset"
  public static let swipe: Self = "swipe"
  public static let scroll: Self = "scroll"
  public static let imperative: Self = "imperative"
  public static let shortcut: Self = "shortcut"
  public static let timeout: Self = "timeout"
  public static let clearPress: Self = "clear-press"
  public static let inputChange: Self = "input-change"
  public static let inputCommit: Self = "input-commit"
  public static let historyKey: Self = "history-key"
  public static let removePress: Self = "remove-press"
  public static let stepKey: Self = "step-key"
  public static let trackPress: Self = "track-press"
  public static let drag: Self = "drag"
  public static let moveKey: Self = "move-key"
  public static let collapse: Self = "collapse"
  public static let resize: Self = "resize"
  public static let incrementPress: Self = "increment-press"
  public static let decrementPress: Self = "decrement-press"
  public static let wheel: Self = "wheel"
  public static let scrub: Self = "scrub"
  public static let accessibilityAdjust: Self = "accessibility-adjust"
  public static let undo: Self = "undo"
  public static let redo: Self = "redo"
  public static let previousPress: Self = "previous-press"
  public static let nextPress: Self = "next-press"
}

/// What every change callback receives after the new value.
@MainActor public final class ChangeDetails {
  public let reason: ChangeReason
  public let event: InputEvent?
  public let source: ChangeSource
  public private(set) var isCanceled = false
  public init(reason: ChangeReason, event: InputEvent? = nil, source: ChangeSource? = nil) {
    self.reason = reason
    self.event = event
    self.source = source ?? event?.source ?? .programmatic
  }
  /// Stops the change. A controlled value ignores it, since its next value comes from the owner.
  public func cancel() { isCanceled = true }
}

/// A value its owner may control. Uncontrolled, the component keeps it, starting at `initial`.
/// Controlled, the component only asks, and the owner keeps it:
///
/// - `Control(get:set:)` reads the owner's value whenever the component needs it, so there's nothing
///   to keep in step. Use it when the owner holds the value somewhere it can be read.
/// - `Control(value:onChange:)` takes the value as it is now. The owner passes new options to change it.
public struct Control<Value: Equatable> {
  private var fixed: Value?
  private var read: (@MainActor () -> Value)?
  public var initial: Value
  public var onChange: (@MainActor (Value, ChangeDetails) -> Void)?
  /// Runs once when an interaction that changes the value in steps ends, like a slider's drag.
  public var onCommit: (@MainActor (Value, ChangeDetails) -> Void)?

  /// Uncontrolled.
  public init(
    initial: Value,
    onChange: (@MainActor (Value, ChangeDetails) -> Void)? = nil,
    onCommit: (@MainActor (Value, ChangeDetails) -> Void)? = nil
  ) {
    self.initial = initial
    self.onChange = onChange
    self.onCommit = onCommit
  }

  /// Controlled by a value.
  public init(
    value: Value,
    onChange: @escaping @MainActor (Value, ChangeDetails) -> Void,
    onCommit: (@MainActor (Value, ChangeDetails) -> Void)? = nil
  ) {
    fixed = value
    initial = value
    self.onChange = onChange
    self.onCommit = onCommit
  }

  /// Controlled by a binding. `set` is asked for each change; a `get` that then returns something
  /// else has refused or corrected it.
  @MainActor public init(
    get: @escaping @MainActor () -> Value,
    set: @escaping @MainActor (Value, ChangeDetails) -> Void,
    onCommit: (@MainActor (Value, ChangeDetails) -> Void)? = nil
  ) {
    read = get
    initial = get()
    onChange = set
    self.onCommit = onCommit
  }

  /// The owner's value now, or nil when uncontrolled.
  @MainActor public var value: Value? {
    if let read {
      LiveControls.wereRead = true
      return read()
    }
    return fixed
  }

  public var isControlled: Bool { read != nil || fixed != nil }
  /// What the state starts at.
  @MainActor public var start: Value { value ?? initial }
  /// For a primitive's `sync`: writes the controlled value onto state, if there is one.
  @MainActor public func sync(_ state: inout Value) { if let value { state = value } }

  /// The same control seen as another type, still live if it was.
  @MainActor func map<Other: Equatable>(
    _ to: @escaping @MainActor (Value) -> Other, back: @escaping @MainActor (Other) -> Value
  ) -> Control<Other> {
    var mapped = Control<Other>(initial: to(initial))
    mapped.fixed = fixed.map(to)
    if let read { mapped.read = { to(read()) } }
    if let onChange { mapped.onChange = { onChange(back($0), $1) } }
    if let onCommit { mapped.onCommit = { onCommit(back($0), $1) } }
    return mapped
  }
}

/// Set while options are synced onto state if any of them was read through a binding, which is how a
/// primitive knows it has to look again.
@MainActor enum LiveControls {
  static var wereRead = false
}
