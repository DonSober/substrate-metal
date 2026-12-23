// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/dialog/{dialog,dialog-api,dialog-parts,dialog-primitive,alert-dialog}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. No sheet presentation and no shortcuts; `confirm` asks through an alert dialog you render, not an overlay host.

import CoreGraphics
import Foundation

public struct DialogOptions: PopupOptionsProviding {
  /// `modality` is `.full` unless set here. `.none` is a dialog beside the rest, and `.trapsFocus`
  /// keeps Tab inside while the rest stays usable. An alert dialog is always `.full`.
  public var popup: PopupOptions
  /// Whether a press outside closes it. When nil, it does unless `modality` is `.none`. Never for an alert dialog.
  public var closesOnOutsidePress: Bool?
  /// Parts outside it whose presses never close it.
  public var usable: @MainActor () -> [PartRef]
  /// What VoiceOver says once a Close part's action has run for a second. Empty says nothing.
  public var pendingAnnouncement: String
  /// How `drawer` presents it. A dialog ignores it.
  public var sheet = SheetOptions()

  public init(popup: PopupOptions = PopupOptions(), closesOnOutsidePress: Bool? = nil,
              usable: @escaping @MainActor () -> [PartRef] = { [] }, pendingAnnouncement: String = "Loading") {
    self.popup = popup
    self.closesOnOutsidePress = closesOnOutsidePress
    self.usable = usable
    self.pendingAnnouncement = pendingAnnouncement
  }
}

public struct DialogState: PopupStateProviding {
  public var popup: PopupState
  /// Where a `drawer` is. A dialog leaves it alone.
  public internal(set) var sheet = SheetState()
  /// The key of the Close part whose action is running.
  public internal(set) var pending: String?
  /// Why Close parts' actions failed, by key, until pressed again or the dialog opens again.
  public internal(set) var failures: [String: PopupActionFailure] = [:]
}

@MainActor public struct DialogCloseProps {
  /// Names it when its own text doesn't.
  public var label: String?
  /// What `present()` returns as the result's `value`. `DialogApi.confirmed` answers `confirm()` with true.
  public var value: AnyHashable?
  /// Runs before the dialog closes, which stays open and refuses to close until it's done. When it
  /// throws, the dialog stays and `DialogState.failures` says why.
  public var action: PopupAction?
  public init(label: String? = nil, value: AnyHashable? = nil, action: PopupAction? = nil) {
    self.label = label
    self.value = value
    self.action = action
  }
}

@MainActor public final class DialogApi: PopupApi {
  /// The Close part's `value` that agrees.
  public static let confirmed: AnyHashable = "confirm"

  public let popup: Popup
  private let context: PrimitiveContext<DialogOptions, DialogState>
  private let isAlert: Bool
  private let announcer: PopupPendingAnnouncer
  /// Counts closes, so an action that outlives the dialog it started in changes nothing.
  private var session = 0
  private var isAsking = false
  private var waiting: [CheckedContinuation<Void, Never>] = []

  init(_ context: PrimitiveContext<DialogOptions, DialogState>, isAlert: Bool) {
    self.context = context
    self.isAlert = isAlert
    popup = Popup(context, kind: isAlert ? .alertDialog : .dialog)
    announcer = PopupPendingAnnouncer(host: context.host) { context.options.pendingAnnouncement }
    context.onDestroy { [weak self] in
      self?.session += 1
      self?.setPending(nil)
    }

    popup.rules.usable = { context.options.usable() }
    popup.rules.refusal = { [weak self] reason in self?.refusal(of: reason) }
    // Beside the rest, Escape is only its own while focus is inside.
    popup.rules.takesEscape = { [weak popup] in
      guard let popup else { return false }
      return popup.state.modality != .none || popup.host.focused.map(popup.contains) ?? false
    }
    // An alert dialog starts on its least destructive action.
    popup.rules.preferredFocus = {
      isAlert ? context.elements("close").first { $0.focusPolicy == .tabStop }?.ref : nil
    }
    popup.rules.onChange = { [weak self] isOpen in
      guard let self else { return }
      session += 1
      setPending(nil)
      if isOpen { context.store.update { $0.failures = [:] } }
    }
  }

  private func setPending(_ key: String?) {
    context.store.update { $0.pending = key }
    announcer.set(key != nil)
  }

  private func refusal(of reason: ChangeReason) -> PopupRules.Refusal? {
    let state = context.state
    return Self.refusal(
      of: reason, isDismissible: popup.options.isDismissible,
      closesOnOutsidePress: !isAlert && (context.options.closesOnOutsidePress ?? (state.popup.modality != .none)),
      isPending: state.pending != nil, isBeside: state.popup.modality != .full)
  }

  /// How a dialog refuses a close. A running action refuses all but the ones from code, from itself
  /// and from the popup around it. A refused dismissal is an attempt the app hears of, except a
  /// press beside a dialog that isn't modal, which is about something else.
  static func refusal(of reason: ChangeReason, isDismissible: Bool, closesOnOutsidePress: Bool,
                      isPending: Bool, isBeside: Bool) -> PopupRules.Refusal? {
    let isDismissal = Popup.dismissals.contains(reason)
    let isRefused = isPending && ![.imperative, Popup.action, .parentClose].contains(reason)
      || isDismissal && (!isDismissible || reason == .outsidePress && !closesOnOutsidePress)
    guard isRefused else { return nil }
    return isDismissal && !(reason == .outsidePress && isBeside) ? .attempt : .silent
  }

  func pressClose(_ key: String, _ props: DialogCloseProps, _ event: InputEvent?) {
    guard isOpen, context.state.pending == nil else { return }
    guard let action = props.action else {
      popup.close(PopupCloseRequest(reason: .closePress, event: event, value: props.value))
      return
    }
    context.store.update { $0.failures[key] = nil }
    setPending(key)
    let started = session
    runPopupAction(action) { [weak self] failure in
      guard let self, started == session else { return }
      setPending(nil)
      if let failure {
        context.store.update { $0.failures[key] = failure }
      } else {
        popup.close(PopupCloseRequest(reason: Popup.action, event: event, value: props.value))
      }
    }
  }

  /// Asks a question and returns the answer: true from the Close part whose value is `confirmed`,
  /// false from any other close. Each question waits for the one before. Canceling the task answers no.
  public func confirm(_ payload: AnyHashable? = nil) async -> Bool {
    if isAsking { await withCheckedContinuation { waiting.append($0) } }
    isAsking = true
    defer {
      isAsking = !waiting.isEmpty
      if isAsking { waiting.removeFirst().resume() }
    }
    return await popup.present(PopupOpenRequest(payload: payload)).value == Self.confirmed
  }
}

@MainActor public struct DialogSlots {
  public typealias Slots = PopupSlots<DialogState, DialogApi>
  public let trigger: Slot<DialogState, DialogApi, PopupTriggerProps> = Slots.trigger()
  public let backdrop = Slots.backdrop()
  public let content = Slots.content()
  public let title = Slots.title()
  public let description = Slots.description()
  /// Several can close it, told apart by key. None answers while one's action runs.
  public let close = Slot<DialogState, DialogApi, DialogCloseProps>(
    "close", role: { _ in .button }, focus: { _ in .tabStop },
    semantics: { part in
      Semantics {
        $0.label = part.props.label
        $0.isDisabled = part.state.pending != nil
        $0.isBusy = part.state.pending == part.key
      }
    },
    press: { part, event in part.api.pressClose(part.key, part.props, event) })
}

/// A window over the rest, which waits until it's closed. Focus stays inside and an outside press
/// closes it, unless its options say otherwise.
@MainActor public let dialog = definePrimitive(
  name: "dialog",
  state: { DialogState(popup: PopupState($0.popup, kind: .dialog)) },
  sync: { (options: DialogOptions, state: inout DialogState) in state.popup.sync(options.popup, kind: .dialog) },
  api: { DialogApi($0, isAlert: false) }, slots: DialogSlots())

/// A dialog that needs an answer: always modal, and an outside press never closes it.
@MainActor public let alertDialog = definePrimitive(
  name: "alert-dialog",
  state: { DialogState(popup: PopupState($0.popup, kind: .alertDialog)) },
  sync: { (options: DialogOptions, state: inout DialogState) in
    state.popup.sync(options.popup, kind: .alertDialog)
    state.popup.modality = .full
  },
  api: { DialogApi($0, isAlert: true) }, slots: DialogSlots())
