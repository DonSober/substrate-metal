// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/popups/popup-features.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Times are in seconds.

import CoreGraphics
import Foundation

/// Opens a popup when the pointer or keyboard focus rests on one of its triggers.
@MainActor final class PopupHover {
  private unowned let popup: Popup
  private let intent: HoverIntent
  /// The triggers the pointer is on.
  private var hovered: Set<String> = []
  private var focusedKey: String?
  private var focusing: Cleanup?

  init(_ popup: Popup) {
    self.popup = popup
    intent = HoverIntent(
      host: popup.host, trigger: { [unowned popup] in popup.triggerRef.flatMap(popup.host.frame(of:)) },
      popup: { [unowned popup] in popup.host.frame(of: popup.content) },
      closesOnLeave: { [unowned popup] in popup.isOpen && popup.opener == .hover },
      closeDelay: { [unowned popup] in popup.options.closeDelay ?? popup.kind.closeDelay },
      close: { [weak popup] input in
        // Someone working inside the popup keeps it open.
        guard let popup, !(popup.host.focused.map { popup.host.isInside($0, popup.content) } ?? false) else { return }
        let event = InputEvent.pointer(input)
        if popup.close(PopupCloseRequest(reason: .triggerHover, event: event, focus: .never), handingOn: true) {
          popup.center.uncover(popup, event: event)
        }
      })
  }

  private var opens: Bool {
    !popup.options.isDisabled && (popup.kind.openers.contains(.hover) || popup.options.opensOnHover)
  }

  /// Forgets any pending open or close.
  func clear() {
    intent.clear()
    focusing?()
    focusing = nil
  }

  func moved(_ input: PointerInput) {
    intent.moved(input)
    if input.phase == .down { for key in hovered { popup.rules.onPressWhileHovered(key, .pointer(input)) } }
  }

  func enter(_ key: String, _ input: PointerInput) {
    if input.kind != .touch { hovered.insert(key) }
    guard opens, popup.triggers[key]?.isDisabled() != true else { return }
    // Disabled or gone while the delay ran, it stays closed.
    let open: Cleanup = { [weak self] in
      guard let self, opens, let trigger = popup.triggers[key], !trigger.isDisabled() else { return }
      let event = InputEvent.pointer(input)
      if !popup.kind.sharesWarmth { popup.center.closeOtherHovered(popup, trigger: trigger.ref, event: event) }
      popup.open(PopupOpenRequest(reason: .triggerHover, event: event, opener: .hover, trigger: key, payload: trigger.payload()))
    }
    if popup.isOpen {
      intent.enter(input)
      if input.kind != .touch, !popup.state.isOpen(from: key) { open() }
      return
    }
    let delay = popup.options.delay ?? popup.kind.delay
    intent.enter(input, delay: popup.kind.sharesWarmth ? popup.center.warmth.delay(delay) : delay, open: open)
  }

  func leave(_ key: String, _ input: PointerInput) {
    hovered.remove(key)
    intent.leave(input, hearsMoves: popup.center.hearsPointer)
  }
  func enterContent(_ input: PointerInput) { if opens { intent.enter(input) } }
  func leaveContent(_ input: PointerInput) { intent.leave(input, hearsMoves: popup.center.hearsPointer) }

  /// A trigger left the tree.
  func left(_ key: String) {
    hovered.remove(key)
    if focusedKey == key { focusedKey = nil }
    if !popup.isOpen { clear() }
  }

  /// Shows it again after what covered it closed. False when nobody is on its trigger any more.
  func reopen(key: String?, payload: AnyHashable?, opener: PopupOpener, event: InputEvent) -> Bool {
    guard !popup.isOpen, !popup.options.isDisabled, let key, let trigger = popup.triggers[key], !trigger.isDisabled() else { return false }
    let isFocused = opener == .keyboard && (popup.host.focused.map { popup.host.isInside($0, trigger.ref) } ?? false)
    guard isFocused || hovered.contains(key) else { return false }
    return popup.open(PopupOpenRequest(
      reason: .triggerHover, event: event, opener: isFocused ? .keyboard : .hover, trigger: key, payload: payload))
  }

  /// Keyboard focus resting on a trigger, or on a part in it, opens it. Focus leaving closes what
  /// focus opened, unless it went into the popup or on to another trigger. Focus that a popup moved
  /// isn't keyboard use.
  func focusChanged(to focused: PartRef?) {
    guard popup.kind.openers.contains(.focus) else { return }
    let host = popup.host
    let key = focused.flatMap { ref in popup.triggers.first { host.isInside(ref, $0.value.ref) }?.key }
    guard key != focusedKey else { return }
    focusedKey = key
    focusing?()
    focusing = nil
    guard let key, let trigger = popup.triggers[key], !trigger.isDisabled() else {
      if popup.isOpen, popup.opener != .hover, focused.map({ !popup.contains($0) }) ?? true {
        popup.close(PopupCloseRequest(reason: .focusOut, event: focusEvent(focused), focus: .never))
      }
      return
    }
    guard !popup.options.isDisabled, host.lastInput == .keyboard, !popup.center.isMovingFocus else { return }
    let open: Cleanup = { [weak self] in
      guard let self, focusedKey == key, !popup.options.isDisabled, let trigger = popup.triggers[key], !trigger.isDisabled() else { return }
      popup.open(PopupOpenRequest(
        reason: .triggerFocus, event: focusEvent(focused), opener: .keyboard, trigger: key, payload: trigger.payload()))
    }
    let delay = popup.kind.focusDelay ?? popup.options.delay ?? popup.kind.delay
    if popup.isOpen || delay <= 0 { open() } else { focusing = host.after(delay, open) }
  }

  private func focusEvent(_ focused: PartRef?) -> InputEvent {
    .focus(FocusInput(isFocused: focusedKey != nil, other: focused, source: popup.host.lastInput))
  }
}
