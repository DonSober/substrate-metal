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

/// A value its owner may control. With `value` set the component only asks, through `onChange`, and
/// waits for new options; without it the component keeps the value itself, starting at `initial`.
public struct Control<Value: Equatable> {
  public var value: Value?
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

  /// Controlled.
  public init(
    value: Value,
    onChange: @escaping @MainActor (Value, ChangeDetails) -> Void,
    onCommit: (@MainActor (Value, ChangeDetails) -> Void)? = nil
  ) {
    self.value = value
    initial = value
    self.onChange = onChange
    self.onCommit = onCommit
  }

  public var isControlled: Bool { value != nil }
  /// What the state starts at.
  public var start: Value { value ?? initial }
  /// For a primitive's `sync`: writes the controlled value onto state, if there is one.
  public func sync(_ state: inout Value) { if let value { state = value } }
}
