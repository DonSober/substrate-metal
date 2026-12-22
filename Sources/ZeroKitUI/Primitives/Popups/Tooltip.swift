// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/tooltip/{tooltip,tooltip-parts}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. The text comes with the trigger, since there's no markup to read it from, and a press closes the tooltip as it goes down. No shortcut part.

import CoreGraphics
import Foundation

public struct TooltipOptions: PopupOptionsProviding {
  /// What the text is to its trigger.
  public enum Meaning: Sendable { case label, description }

  public var popup: PopupOptions
  /// Whether a press opens and closes it, for an info button whose only job is the tip.
  public var isToggleable: Bool
  /// Whether pressing the trigger closes it. False for a copy button whose tooltip turns into "Copied".
  public var closesOnPress: Bool
  /// When nil, it names a trigger that has no label, like an icon button, and describes any other.
  public var meaning: Meaning?

  public init(popup: PopupOptions = PopupOptions(), isToggleable: Bool = false, closesOnPress: Bool = true, meaning: Meaning? = nil) {
    self.popup = popup
    self.isToggleable = isToggleable
    self.closesOnPress = closesOnPress
    self.meaning = meaning
  }
}

@MainActor public struct TooltipTriggerProps: PopupTriggerPropsProviding {
  /// What it says. VoiceOver reads it from the trigger, open or not. Around another component's
  /// part, give that part the text too.
  public var text: String
  /// The payload is the text unless this has one. A disabled trigger still shows its tooltip.
  public var trigger: PopupTriggerProps
  public init(_ text: String, trigger: PopupTriggerProps = PopupTriggerProps()) {
    self.text = text
    self.trigger = trigger
    if trigger.payload == nil { self.trigger.payload = text }
  }
}

@MainActor public final class TooltipApi: PopupApi {
  public let popup: Popup
  private let context: PrimitiveContext<TooltipOptions, PopupState>

  init(_ context: PrimitiveContext<TooltipOptions, PopupState>) {
    self.context = context
    popup = Popup(context, kind: .tooltip)
    // Also hears presses on a part the trigger is around.
    popup.rules.onPressWhileHovered = { [weak self] key, event in
      if let self, !self.context.options.isToggleable { closeForPress(key, event) }
    }
  }

  private func props(_ key: String) -> TooltipTriggerProps? { context.props("trigger", key) }

  /// What the tooltip of the trigger it's open from says.
  public var text: String? { popup.triggerRef.flatMap { props($0.key)?.text } }

  func names(_ props: TooltipTriggerProps) -> Bool {
    (context.options.meaning ?? (props.trigger.label == nil ? .label : .description)) == .label
  }

  func press(_ key: String, _ event: InputEvent?) {
    guard context.options.isToggleable else { return closeForPress(key, event) }
    if isOpen, popup.opener != .hover {
      popup.close(PopupCloseRequest(reason: .triggerPress, event: event))
    } else if !popup.options.isDisabled {
      let props = props(key)
      let opened = popup.open(PopupOpenRequest(
        reason: .triggerPress, event: event, trigger: key, payload: props?.trigger.payload))
      // Focus stays on the trigger, so nothing else says what appeared.
      if opened, let text = props?.text { context.host.announce(text) }
    }
  }

  private func closeForPress(_ key: String, _ event: InputEvent?) {
    // A disabled trigger keeps the tooltip that says why it's unavailable.
    guard context.options.closesOnPress, props(key)?.trigger.isDisabled != true else { return }
    // Until the pointer comes back.
    popup.hover.clear()
    popup.close(PopupCloseRequest(reason: .triggerPress, event: event))
  }
}

@MainActor public struct TooltipSlots {
  public typealias Slots = PopupSlots<PopupState, TooltipApi>
  public let trigger: Slot<PopupState, TooltipApi, TooltipTriggerProps> = {
    var slot: Slot<PopupState, TooltipApi, TooltipTriggerProps> = Slots.trigger()
    let semantics = slot.semantics
    slot.semantics = { part in
      var semantics = semantics(part)
      guard !part.props.trigger.isWrapper else { return semantics }
      if part.api.names(part.props) { semantics.label = part.props.text } else { semantics.help = part.props.text }
      return semantics
    }
    slot.press = { part, event in
      part.props.trigger.onPress?(event)
      part.api.press(part.key, event)
    }
    slot.bind = { part in
      let (host, ref, first) = (part.host, part.ref, part.props)
      return part.api.popup.bindTrigger(ref, key: part.key, payload: { [unowned host] in
        ((host.part(ref) as? Part<PopupState, TooltipApi, TooltipTriggerProps>)?.props ?? first).trigger.payload
      })
    }
    return slot
  }()
  public let content: Slot<PopupState, TooltipApi, Void> = {
    var slot = Slots.content()
    slot.semantics = { part in Semantics { $0.label = part.api.text } }
    return slot
  }()
  public let arrow = Slots.arrow()
}

/// A few words about its trigger, while the pointer or keyboard focus rests on it. One shows at a
/// time, and the next opens at once while one is warm. `state.isInstant` says so.
@MainActor public let tooltip = definePrimitive(
  name: "tooltip",
  state: { PopupState($0.popup, kind: .tooltip) },
  sync: { (options: TooltipOptions, state: inout PopupState) in state.sync(options.popup, kind: .tooltip) },
  api: TooltipApi.init, slots: TooltipSlots())
