// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/popups/{popup-slots,popup-features}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. No viewport part, no `keepMounted` and no shortcuts on triggers.

import CoreGraphics
import Foundation

/// An api built on a `Popup`, which the slots here call.
@MainActor public protocol PopupApi: AnyObject {
  var popup: Popup { get }
}

extension PopupApi {
  public var isOpen: Bool { popup.isOpen }
  /// What the trigger that opened it, or the code that did, handed over.
  public var payload: AnyHashable? { popup.state.payload }

  /// Opens it from code, or gives the open one another payload.
  @discardableResult public func open(payload: AnyHashable? = nil, anchor: PopupAnchor? = nil, event: InputEvent? = nil) -> Bool {
    popup.open(PopupOpenRequest(event: event, payload: payload, anchor: anchor))
  }
  /// Opens it and returns once it closes, with why.
  public func present(payload: AnyHashable? = nil, anchor: PopupAnchor? = nil) async -> PopupResult {
    await popup.present(PopupOpenRequest(payload: payload, anchor: anchor))
  }
  @discardableResult public func close(event: InputEvent? = nil, value: AnyHashable? = nil) -> Bool {
    popup.close(PopupCloseRequest(event: event, value: value))
  }
  @discardableResult public func toggle(event: InputEvent? = nil) -> Bool { popup.toggle(PopupOpenRequest(event: event)) }
  @discardableResult public func focusTrigger() -> Bool { popup.focusTrigger() }
  /// Where the content goes at the size it would like. Its `available` size caps it.
  public func position(for size: CGSize, arrow: CGSize = .zero) -> PopupPosition? { popup.position(for: size, arrow: arrow) }
  /// The renderer finished animating the content in or out.
  public func animationFinished() { popup.animationFinished() }
}

/// What every trigger takes.
@MainActor public struct PopupTriggerProps {
  /// Names it when its own text doesn't, like an icon button.
  public var label: String?
  /// Handed to the content when this trigger opens it, like the row it belongs to.
  public var payload: AnyHashable?
  /// Stops it from opening the popup.
  public var isDisabled: Bool
  /// Keeps a disabled one on the Tab path, so a tooltip on it can say why.
  public var isFocusableWhenDisabled: Bool
  /// It's rendered around another component's part, like a button with its own behavior. That part
  /// keeps its role, focus and press, and this one only watches it.
  public var isWrapper: Bool
  /// Runs when it's pressed, like a link's that has a hover card.
  public var onPress: (@MainActor (InputEvent?) -> Void)?

  public init(label: String? = nil, payload: AnyHashable? = nil, isDisabled: Bool = false,
              isFocusableWhenDisabled: Bool = false, isWrapper: Bool = false, onPress: (@MainActor (InputEvent?) -> Void)? = nil) {
    self.label = label
    self.payload = payload
    self.isDisabled = isDisabled
    self.isFocusableWhenDisabled = isFocusableWhenDisabled
    self.isWrapper = isWrapper
    self.onPress = onPress
  }
}

/// Trigger props that hold every trigger's, for `PopupSlots.trigger` to read.
@MainActor public protocol PopupTriggerPropsProviding { var trigger: PopupTriggerProps { get } }
extension PopupTriggerProps: PopupTriggerPropsProviding { public var trigger: PopupTriggerProps { self } }

/// The parts every popup has, one builder each. A primitive takes the ones it renders and changes
/// what differs, since a slot's functions are variables.
@MainActor public enum PopupSlots<State: PopupStateProviding, Api: PopupApi> {
  /// Opens it: with a press, or by resting the pointer or keyboard focus on it, as the popup's kind
  /// says. Several can share one popup, told apart by key.
  public static func trigger<Props: PopupTriggerPropsProviding>(role: Role = .button) -> Slot<State, Api, Props> {
    var slot = Slot<State, Api, Props>("trigger")
    slot.role = { $0.props.trigger.isWrapper ? nil : role }
    slot.focus = { part in
      let props = part.props.trigger
      return props.isWrapper || props.isDisabled && !props.isFocusableWhenDisabled ? .none : .tabStop
    }
    slot.semantics = { part in
      let popup = part.api.popup
      let state = part.state.popup
      guard !part.props.trigger.isWrapper else { return Semantics() }
      return Semantics {
        $0.label = part.props.trigger.label
        $0.isDisabled = part.props.trigger.isDisabled
        guard popup.kind.openers.contains(.press) else { return }
        // What it opens. Content without a role, like a navigation panel, is no popup to name.
        $0.hasPopup = popup.kind.role.map { $0 == .menu || $0 == .listbox ? $0 : .dialog }
        // Nothing reaches the trigger of a modal dialog while that's open, and "collapsed" after says nothing.
        let isDialog = popup.kind.placement == nil
        $0.isExpanded = isDialog && state.modality == .full ? nil : state.isOpen(from: part.key)
        if state.isMounted, state.trigger == nil || state.trigger == part.key { $0.controls = popup.content }
      }
    }
    slot.press = { part, event in
      part.props.trigger.onPress?(event)
      if part.api.popup.kind.openers.contains(.press) { part.api.popup.press(trigger: part.key, event: event) }
    }
    slot.onKey = { part, input in part.api.popup.triggerKey(input) }
    slot.onPointer = { part, input in
      switch input.phase {
      case .enter: part.api.popup.hover.enter(part.key, input)
      case .leave: part.api.popup.hover.leave(part.key, input)
      default: break
      }
      return false
    }
    slot.onFocus = { part, _ in part.api.popup.focusChanged() }
    slot.bind = { part in
      let (host, ref, first) = (part.host, part.ref, part.props.trigger)
      let props = { [unowned host] in (host.part(ref) as? Part<State, Api, Props>)?.props.trigger ?? first }
      return part.api.popup.bindTrigger(ref, key: part.key, payload: { props().payload }, isDisabled: { props().isDisabled })
    }
    return slot
  }

  /// The popup itself, named by its title, else its label, else its trigger. Render it while it's
  /// `present`, at `position(for:)` when its kind is placed, inside the content it's opened from
  /// when that's modal.
  public static func content() -> Slot<State, Api, Void> {
    var slot = Slot<State, Api, Void>("content")
    slot.role = { $0.api.popup.kind.role }
    slot.present = { $0.state.popup.isMounted }
    slot.focus = { $0.api.popup.kind.movesFocus ? .programmatic : .none }
    slot.semantics = { part in
      let popup = part.api.popup
      return Semantics {
        guard let role = popup.kind.role, role != .tooltip else { return }
        if part.host.part(part.ref("title")) != nil {
          $0.labelledBy = part.ref("title")
        } else if let label = popup.options.label {
          $0.label = label
        } else if !popup.rules.opensFromArea {
          $0.labelledBy = popup.triggerRef
        }
        if part.host.part(part.ref("description")) != nil { $0.describedBy = part.ref("description") }
        $0.isModal = (role == .dialog || role == .alertDialog) && part.state.popup.modality == .full
      }
    }
    slot.onKey = { part, input in part.api.popup.contentKey(input) }
    slot.onPointer = { part, input in
      switch input.phase {
      case .enter: part.api.popup.hover.enterContent(input)
      case .leave: part.api.popup.hover.leaveContent(input)
      default: break
      }
      return false
    }
    slot.bind = { $0.api.popup.bindContent() }
    slot.transition = { transition($0) }
    return slot
  }

  /// Names the popup while it's rendered.
  public static func title() -> Slot<State, Api, Void> { Slot("title", role: { _ in .heading }) }
  /// Describes the popup while it's rendered.
  public static func description() -> Slot<State, Api, Void> { Slot("description", role: { _ in .text }) }

  /// A button that closes it.
  public static func close() -> Slot<State, Api, Void> {
    Slot("close", role: { _ in .button }, focus: { _ in .tabStop }, press: { part, event in
      part.api.popup.close(PopupCloseRequest(reason: .closePress, event: event))
    })
  }

  private static func transition(_ part: SlotContext<State, Api, Void>) -> Transition {
    Transition(phase: part.state.popup.phase, durations: part.api.popup.options.animation)
  }

  /// Points at the anchor, where the position's `arrowOffset` says.
  public static func arrow() -> Slot<State, Api, Void> {
    var slot = Slot<State, Api, Void>("arrow", present: { $0.state.popup.isMounted }, semantics: { _ in Semantics { $0.isHidden = true } })
    slot.transition = { transition($0) }
    return slot
  }

  /// Covers what's beneath. A press on it is an outside press.
  public static func backdrop() -> Slot<State, Api, Void> {
    var slot = Slot<State, Api, Void>("backdrop", present: { $0.state.popup.isMounted }, semantics: { _ in Semantics { $0.isHidden = true } })
    slot.transition = { transition($0) }
    return slot
  }
}
