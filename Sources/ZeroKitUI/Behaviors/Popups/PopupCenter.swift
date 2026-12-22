// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/platform/layers.ts and foundation/popups/popup-features.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. One per host, on top of its LayerStack. It hears focus, the pointer and the window from the adapter.

import CoreGraphics
import Foundation

/// What the popups of one host share: which are open, which tooltip is warm, and what goes on
/// outside their own parts.
///
/// A part hears only its own input, so whoever feeds the host calls `pointer(_:)` after each
/// pointer event, `focusChanged()` whenever focus moved, and `windowChanged(isKey:)`.
@MainActor public final class PopupCenter {
  private static let centers = NSMapTable<AnyObject, PopupCenter>.weakToStrongObjects()
  public static func of(_ host: any UIHost) -> PopupCenter {
    if let found = centers.object(forKey: host) { return found }
    let made = PopupCenter(host: host)
    centers.setObject(made, forKey: host)
    return made
  }

  private unowned let host: any UIHost
  /// The open popups on screen, bottom to top.
  public private(set) var open: [Popup] = []
  let warmth: HoverWarmth
  /// Animating out, so no longer fit to take focus.
  private var leaving: [Popup] = []
  private var triggered: [Weak] = []
  private(set) var persistent: [PartRef] = []
  private var windowListeners: [Int: @MainActor (Bool) -> Void] = [:]
  private var nextID = 0
  private(set) var hearsPointer = false
  /// Counts opens, so what waited can tell whether something opened meanwhile.
  private(set) var openings = 0
  /// Where focus would have gone from the popup that closed last, for one that opens as it closes.
  private var lastClosed: (targets: [PartRef], time: Double)?
  /// A popup is moving focus itself, which isn't the user reaching a tooltip's trigger.
  private(set) var isMovingFocus = false
  private var pass: Pass?
  private var covered: [Covered] = []

  private struct Weak { weak var popup: Popup? }
  /// One outside press on its way down through the popups.
  private struct Pass {
    var event: InputEvent
    var order: Int
    var isConsumed = false
    var isStopped = false
  }
  /// A popup that hover closed by going into a trigger nested in its own. Once the one that
  /// covered it closes, it shows again if the pointer or focus is still on its trigger.
  private struct Covered {
    var popup: Popup
    var by: Popup
    var key: String?
    var payload: AnyHashable?
    var opener: PopupOpener
  }

  private init(host: any UIHost) {
    self.host = host
    warmth = HoverWarmth(host: host)
  }

  // MARK: From the adapter

  /// Call after the host took a pointer event.
  public func pointer(_ input: PointerInput) {
    hearsPointer = true
    for popup in hoverable { popup.hover.moved(input) }
  }

  /// Call when the host's focus moved or was lost.
  public func focusChanged() {
    for popup in hoverable { popup.focusChanged() }
    for popup in open.reversed() where popup.isShowing { popup.focusChanged() }
  }

  /// The window became key or stopped being it.
  public func windowChanged(isKey: Bool) {
    if !isKey {
      for popup in open.reversed() where popup.kind.closesOnWindowBlur {
        popup.close(PopupCloseRequest(reason: .windowBlur, focus: .never))
      }
    }
    for listener in windowListeners.values { listener(isKey) }
  }

  func onWindow(_ body: @escaping @MainActor (Bool) -> Void) -> Cleanup {
    nextID += 1
    let id = nextID
    windowListeners[id] = body
    return { [weak self] in self?.windowListeners[id] = nil }
  }

  /// Keeps presses in a part from closing popups, like in a region of toasts.
  public func keepUsable(_ ref: PartRef) -> Cleanup {
    persistent.append(ref)
    layAgain(from: open.first)
    return { [weak self] in
      guard let self, let index = persistent.firstIndex(of: ref) else { return }
      persistent.remove(at: index)
      layAgain(from: open.first)
    }
  }

  // MARK: Popups

  private var hoverable: [Popup] { triggered.compactMap(\.popup) }
  func add(triggersOf popup: Popup) {
    triggered.removeAll { $0.popup == nil || $0.popup === popup }
    triggered.append(Weak(popup: popup))
  }
  func remove(triggersOf popup: Popup) { triggered.removeAll { $0.popup == nil || $0.popup === popup } }

  /// The topmost open popup a part is in.
  public func popup(containing ref: PartRef) -> Popup? { open.last { host.isInside(ref, $0.content) } }

  func willShow() { openings += 1 }
  func show(_ popup: Popup) {
    leaving.removeAll { $0 === popup }
    open.append(popup)
    lay(popup)
    restack()
  }
  func hide(_ popup: Popup, targets: [PartRef]) {
    open.removeAll { $0 === popup }
    lastClosed = (targets, host.now)
    leaving.append(popup)
    restack()
  }
  func left(_ popup: Popup) { leaving.removeAll { $0 === popup } }
  func remove(_ popup: Popup) {
    open.removeAll { $0 === popup }
    left(popup)
    remove(triggersOf: popup)
    release(popup)
    covered.removeAll { $0.popup === popup }
    restack()
  }

  var justClosed: [PartRef]? { lastClosed.flatMap { $0.time == host.now ? $0.targets : nil } }

  /// Moves focus for a popup, so nothing takes it for the user's.
  func moveFocus(_ ref: PartRef) -> Bool {
    guard host.part(ref) != nil, !leaving.contains(where: { host.isInside(ref, $0.content) }) else { return false }
    let outer = isMovingFocus
    isMovingFocus = true
    defer { isMovingFocus = outer }
    return host.focus(ref) && host.focused == ref
  }

  /// Puts a popup's layer in the stack again after what it lets through changed, with the ones
  /// above it, since the stack only adds on top.
  func layAgain(from popup: Popup?) {
    guard let popup, let index = open.firstIndex(where: { $0 === popup }) else { return }
    for popup in open[index...] { lay(popup) }
  }

  private var order = 0
  private func lay(_ popup: Popup) {
    order += 1
    popup.lay(order: order, usable: persistent)
  }

  private func restack() {
    func depth(_ popup: Popup) -> Int { open.filter { $0.stacksOn === popup }.map { depth($0) + 1 }.max() ?? 0 }
    for popup in open where popup.kind.stacks { popup.setStack(depth(popup)) }
  }

  /// The host tells each layer about an outside press from the top down. This decides which of them
  /// close: all of them, down to one that shields the rest, which itself ignores a press that one
  /// above it used up.
  func pressOutside(_ popup: Popup, _ event: InputEvent) -> Bool {
    var pass = continued(event, at: popup.order)
    if popup.kind.shieldsBeneath, pass.isConsumed { pass.isStopped = true }
    let isHeard = !pass.isStopped
    if isHeard {
      if popup.state.modality.consumesOutsidePress { pass.isConsumed = true }
      pass.isStopped = popup.kind.shieldsBeneath
    }
    self.pass = pass
    if isHeard { popup.pressedOutside(event) }
    return pass.isConsumed
  }

  /// A press just closed this popup, and the rest of a double click isn't for what was under it.
  func pressWhileLeaving(_ popup: Popup, _ event: InputEvent) -> Bool {
    guard case .pointer(let input) = event, input.clickCount > 1 else { return false }
    pass = Pass(event: event, order: popup.order, isConsumed: true, isStopped: true)
    return true
  }

  private func continued(_ event: InputEvent, at order: Int) -> Pass {
    if var pass, pass.event == event, order < pass.order {
      pass.order = order
      return pass
    }
    return Pass(event: event, order: order)
  }

  // MARK: Hover

  /// Closes the other popups hover opened, so they don't pile up, but not one this trigger is in
  /// or one that has focus.
  func closeOtherHovered(_ popup: Popup, trigger: PartRef?, event: InputEvent) {
    for other in open.reversed() where other !== popup && other.opener == .hover && !other.kind.sharesWarmth {
      if let trigger, host.isInside(trigger, other.content) { continue }
      if let focused = host.focused, host.isInside(focused, other.content) { continue }
      take(other, for: popup, trigger: trigger, event: event, reason: .triggerHover)
    }
  }

  /// Only one tooltip is open at a time.
  func closeOtherWarm(_ popup: Popup, trigger: PartRef?, event: InputEvent?) {
    guard let other = warmth.open as? Popup, other !== popup else { return }
    let reason: ChangeReason = switch event {
    case nil: .imperative
    case .focus: .focusOut
    case .pointer(let input) where input.phase != .up: .triggerHover
    default: .outsidePress
    }
    take(other, for: popup, trigger: trigger, event: event, reason: reason)
  }

  private func take(_ other: Popup, for popup: Popup, trigger: PartRef?, event: InputEvent?, reason: ChangeReason) {
    let entry = Covered(popup: other, by: popup, key: other.state.trigger, payload: other.state.payload, opener: other.opener)
    let outer = other.triggerRef
    guard other.close(PopupCloseRequest(reason: reason, event: event, focus: .never), handingOn: true) else { return }
    if let outer, let trigger, outer != trigger, host.isInside(trigger, outer) {
      covered.append(entry)
    } else {
      for index in covered.indices where covered[index].by === other && covered[index].popup !== popup { covered[index].by = popup }
    }
  }

  func shown(_ popup: Popup) { covered.removeAll { $0.popup === popup } }

  /// What it covered stays closed, and what those covered too.
  func release(_ popup: Popup) {
    var gone = [popup]
    for index in covered.indices.reversed() where gone.contains(where: { $0 === covered[index].by }) {
      gone.append(covered.remove(at: index).popup)
    }
  }

  /// Hover closed a popup: the innermost one it covered whose trigger is still in use shows again.
  func uncover(_ popup: Popup, event: InputEvent) {
    var skipped = [popup]
    for index in covered.indices.reversed() where skipped.contains(where: { $0 === covered[index].by }) {
      let entry = covered.remove(at: index)
      if entry.popup.hover.reopen(key: entry.key, payload: entry.payload, opener: entry.opener, event: event) {
        for index in covered.indices where skipped.contains(where: { $0 === covered[index].by }) { covered[index].by = entry.popup }
        return
      }
      skipped.append(entry.popup)
    }
  }
}
