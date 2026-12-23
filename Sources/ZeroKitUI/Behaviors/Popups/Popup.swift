// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/popups/{create-popup,popup,popup-steps,popup-payload,dismissal}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. No sheets, scroll locking or top layer; a dialog's outside press counts as it's pressed.

import CoreGraphics
import Foundation

public struct PopupOpenRequest {
  public var reason: ChangeReason
  public var event: InputEvent?
  /// How it opens, which decides where focus goes. Read from the event when nil.
  public var opener: PopupOpener?
  /// The key of the trigger asking. Nil from code.
  public var trigger: String?
  /// Handed to the content, and kept until the next open.
  public var payload: AnyHashable?
  public var anchor: PopupAnchor?
  public init(reason: ChangeReason = .imperative, event: InputEvent? = nil, opener: PopupOpener? = nil,
              trigger: String? = nil, payload: AnyHashable? = nil, anchor: PopupAnchor? = nil) {
    self.reason = reason
    self.event = event
    self.opener = opener
    self.trigger = trigger
    self.payload = payload
    self.anchor = anchor
  }
}

public struct PopupCloseRequest {
  public var reason: ChangeReason
  public var event: InputEvent?
  /// Read from the reason and event when nil.
  public var source: ChangeSource?
  /// What `present()` returns as the result's `value`.
  public var value: AnyHashable?
  /// The kind's when nil.
  public var focus: PopupFocusReturn?
  public init(reason: ChangeReason = .imperative, event: InputEvent? = nil, source: ChangeSource? = nil,
              value: AnyHashable? = nil, focus: PopupFocusReturn? = nil) {
    self.reason = reason
    self.event = event
    self.source = source
    self.value = value
    self.focus = focus
  }
}

/// What one component does beside its kind's behavior.
@MainActor public struct PopupRules {
  /// The longest the content takes to leave, when `PopupOptions.animation` gives no time, for a
  /// component that animates it out itself and calls `animationFinished()`.
  public var exitDuration = 0.0
  public enum Refusal: Sendable {
    /// The app hears of it in `onDismissAttempt` when someone meant it.
    case attempt
    case silent
  }
  /// What it opens from, for placement, nesting and focus, when that isn't a trigger part, like a combobox's field.
  public var trigger: (@MainActor () -> PartRef?)?
  /// Parts outside it that count as inside.
  public var usable: @MainActor () -> [PartRef] = { [] }
  /// Refuses a close, or leaves it to `isDismissible` with nil.
  public var refusal: (@MainActor (ChangeReason) -> Refusal?)?
  /// Whether Escape is its own while it's on top. When not, the one beneath gets it.
  public var takesEscape: @MainActor () -> Bool = { true }
  /// What `PopupInitialFocus.automatic` tries first.
  public var preferredFocus: @MainActor () -> PartRef? = { nil }
  /// Refuses an open with false. Runs before anything changes.
  public var willOpen: @MainActor (PopupOpenRequest) -> Bool = { _ in true }
  /// It started opening or closing.
  public var onChange: @MainActor (Bool) -> Void = { _ in }
  /// The pointer went down on a trigger it rests on, even on a part inside that took the press.
  public var onPressWhileHovered: @MainActor (_ trigger: String, InputEvent) -> Void = { _, _ in }
  /// What it opens from is an area around other parts, like a context menu's. A press there is
  /// outside, and focus goes back to what had it rather than to the area.
  public var opensFromArea = false
  /// Leaves a press outside it alone, like a secondary one that moves an open context menu.
  public var ignoresOutsidePress: @MainActor (InputEvent) -> Bool = { _ in false }
  public init() {}
}

/// Opens and closes content over the rest: which trigger opened it and why, focus moving in and
/// back, Escape and outside presses, popups inside popups, and staying on screen while it animates
/// out. Renders nothing. `position(for:)` says where it goes.
@MainActor public final class Popup {
  /// Why a popup that was open when its instance was destroyed closed.
  public static let unmounted: ChangeReason = "unmount"
  /// A Close part's action succeeded.
  public static let action: ChangeReason = "action"
  /// The dismissals `isDismissible` can refuse.
  public static let dismissals: Set<ChangeReason> = [.escapeKey, .outsidePress, .focusOut, .windowBlur, .swipe]

  struct Trigger {
    var ref: PartRef
    var payload: @MainActor () -> AnyHashable?
    var isDisabled: @MainActor () -> Bool
  }

  public let id: String
  public let kind: PopupKind
  public let content: PartRef
  public unowned let host: any UIHost
  public var rules = PopupRules()
  let center: PopupCenter

  private let readOptions: () -> PopupOptions
  private let readState: () -> PopupState
  private let write: ((inout PopupState) -> Void) -> Void
  private let ask: (Bool, ChangeReason, InputEvent?, ChangeSource) -> Bool

  private(set) lazy var hover = PopupHover(self)
  private lazy var presence = Presence(
    host: host, isPresent: state.open,
    durations: { [weak self] in
      guard let self else { return .init() }
      var durations = options.animation
      if durations.exit == 0 { durations.exit = rules.exitDuration }
      return durations
    },
    onChange: { [weak self] in self?.phaseChanged($0) })
  private(set) var triggers: [String: Trigger] = [:]
  /// How it was opened last.
  public private(set) var opener: PopupOpener
  /// Why it closed last.
  private(set) var closeReason = ChangeReason.imperative
  private var openAnchor: PopupAnchor?
  private var lastAnchor: CGRect?
  private var insideAt: (anchor: CGRect, viewport: CGRect)?

  private var wasOpen: Bool
  private var laidModality: PopupModality
  private var isBound = false
  private var isDestroyed = false
  private var releaseLayer: Cleanup?
  private var unsubscribe: Cleanup?
  private(set) var order = 0
  /// The popup it opened from inside of.
  public private(set) weak var parent: Popup?
  private(set) weak var stacksOn: Popup?
  /// Whether its content is on screen and open.
  private(set) var isShowing = false

  private var requested: (result: PopupResult, focus: PopupFocusReturn, isHandingOn: Bool)?
  private var closeListeners: [@MainActor (PopupResult) -> Void] = []

  private var isFocusPending: Bool
  private var openedByKey = false
  private var openedWithoutTrigger: Bool
  private var hadOneTrigger = true
  private var before: PartRef?
  private weak var cameFrom: Popup?
  private var inherited: [PartRef] = []
  private var neighbours: [PartRef] = []
  private var isResolving = false
  private var lastFocused: PartRef?

  /// A popup for a primitive whose options and state hold a popup's. `content` names its slot.
  public init<Options: PopupOptionsProviding, State: PopupStateProviding>(
    _ context: PrimitiveContext<Options, State>, kind: PopupKind, content: String = "content"
  ) {
    id = context.id
    self.kind = kind
    self.content = context.ref(content)
    host = context.host
    center = PopupCenter.of(context.host)
    readOptions = { context.options.popup }
    readState = { context.state.popup }
    write = { body in context.store.update { body(&$0.popup) } }
    ask = { open, reason, event, source in
      context.change(\.popup.open, \.popup.open, to: open, reason: reason, event: event, source: source)
    }
    let state = context.state.popup
    wasOpen = state.open
    laidModality = state.modality
    opener = state.open ? .initial : .imperative
    isFocusPending = state.open && kind.focusesFromStart
    openedWithoutTrigger = state.open
    context.onDestroy(context.store.subscribe { [weak self] _, _ in self?.stateChanged() })
    context.onDestroy { [weak self] in self?.destroy() }
    // Now, while the state still says how it starts. Made on first use, it would take the first open
    // for the start, and that one wouldn't animate in.
    _ = presence
  }

  /// A popup whose state is one of several a primitive keeps, like a submenu's. Its `open` is
  /// uncontrolled. Call `destroy()` at the end.
  init<State: Equatable>(
    id: String, host: any UIHost, kind: PopupKind, content: PartRef, store: Store<State>, state: StateLink<PopupState>,
    options: @escaping @MainActor () -> PopupOptions
  ) {
    self.id = id
    self.kind = kind
    self.content = content
    self.host = host
    center = PopupCenter.of(host)
    readOptions = options
    readState = state.get
    let write: ((inout PopupState) -> Void) -> Void = { body in
      var next = state.get()
      body(&next)
      state.set(next)
    }
    self.write = write
    ask = { open, _, _, _ in
      write { $0.open = open }
      return true
    }
    let start = state.get()
    wasOpen = start.open
    laidModality = start.modality
    opener = start.open ? .initial : .imperative
    isFocusPending = start.open && kind.focusesFromStart
    openedWithoutTrigger = start.open
    unsubscribe = store.subscribe { [weak self] _, _ in self?.stateChanged() }
    _ = presence
  }

  /// A popup on its own. Call `sync()` when what `options` returns changed, and `destroy()` at the end.
  public convenience init(id: String, host: any UIHost, kind: PopupKind, options: @escaping @MainActor () -> PopupOptions) {
    struct Live: PopupOptionsProviding {
      let read: @MainActor () -> PopupOptions
      var popup: PopupOptions { read() }
    }
    let context = PrimitiveContext(
      id: id, options: Live(read: options), store: Store(PopupState(options(), kind: kind)), host: host)
    self.init(context, kind: kind)
  }

  public var state: PopupState { readState() }
  public var options: PopupOptions { readOptions() }
  public var isOpen: Bool { state.open }

  /// Takes up a controlled `open` and the modality from new options.
  public func sync() {
    let options = options
    write { $0.sync(options, kind: kind) }
  }

  // MARK: Opening and closing

  /// Opens it. On an open one, another trigger takes it over with its payload, and a payload from
  /// code replaces the current one. Returns whether it opened.
  @discardableResult public func open(_ request: PopupOpenRequest = PopupOpenRequest()) -> Bool {
    let by = request.opener ?? PopupOpener(request.event)
    guard !state.open else {
      if opener == .hover { opener = by }
      hover.clear()
      if let trigger = request.trigger {
        if trigger != state.trigger { takeOver(request) }
      } else if let payload = request.payload, change(payload: payload, request), let anchor = request.anchor {
        openAnchor = anchor
      }
      return false
    }
    hover.clear()
    if kind.sharesWarmth {
      center.closeOtherWarm(self, trigger: request.trigger.flatMap { triggers[$0]?.ref }, event: request.event)
    }
    guard !isDestroyed, rules.willOpen(request) else { return false }
    openAnchor = request.anchor
    let previous = state
    // A trigger that's gone by now isn't what it opens from.
    let trigger = request.trigger ?? previous.trigger.flatMap { triggers[$0] == nil ? nil : $0 }
    write { $0.trigger = trigger }
    change(payload: request.payload, request)
    let wasOpener = opener
    opener = by
    if case .key = request.event { openedByKey = true } else { openedByKey = false }
    let opened = ask(true, request.reason, request.event, source(request.reason, request.event))
    if !opened {
      opener = wasOpener
      write { $0.trigger = previous.trigger }
      if !change(payload: previous.payload, request) { write { $0.payload = previous.payload } }
    }
    return opened
  }

  /// Opens it and returns once it closes, with why. When it can't open, that's at once. Canceling
  /// the task closes it.
  public func present(_ request: PopupOpenRequest = PopupOpenRequest()) async -> PopupResult {
    let wasOpen = isOpen
    guard !Task.isCancelled, !isDestroyed, open(request) || wasOpen else {
      return PopupResult(reason: request.reason, source: source(request.reason, request.event), value: nil)
    }
    var result: PopupResult?
    await withTaskCancellationHandler {
      await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        onNextClose {
          result = $0
          continuation.resume()
        }
      }
    } onCancel: {
      Task { @MainActor [weak self] in self?.close() }
    }
    return result ?? PopupResult(reason: Self.unmounted, source: .programmatic, value: nil)
  }

  /// Runs once, the next time it closes for any reason or is destroyed.
  public func onNextClose(_ body: @escaping @MainActor (PopupResult) -> Void) { closeListeners.append(body) }

  /// Returns false when it was closed already, or the close was refused or canceled.
  @discardableResult public func close(_ request: PopupCloseRequest = PopupCloseRequest()) -> Bool {
    close(request, handingOn: false)
  }

  @discardableResult func close(_ request: PopupCloseRequest, handingOn: Bool) -> Bool {
    guard state.open, allows(request.reason, request.event) else { return false }
    let source = request.source ?? source(request.reason, request.event)
    requested = (
      PopupResult(reason: request.reason, source: source, value: request.value),
      request.focus ?? (kind.returnsFocus ? .now : .never), handingOn)
    let closed = ask(false, request.reason, request.event, source)
    if !closed { requested = nil }
    return closed
  }

  @discardableResult public func toggle(_ request: PopupOpenRequest = PopupOpenRequest()) -> Bool {
    isOpen ? close(PopupCloseRequest(reason: request.reason, event: request.event)) : open(request)
  }

  /// A press on a trigger: opens it, closes it when it's open from there, or takes it over. On one
  /// hover opened, it only keeps it open.
  public func press(trigger key: String, event: InputEvent?) {
    let trigger = triggers[key]
    guard trigger?.isDisabled() != true, !options.isDisabled || isOpen else { return }
    let request = PopupOpenRequest(reason: .triggerPress, event: event, trigger: key, payload: trigger?.payload())
    if isOpen, state.isOpen(from: key), opener != .hover {
      close(PopupCloseRequest(reason: .triggerPress, event: event))
    } else {
      open(request)
    }
  }

  /// Gives the open one another trigger, payload and anchor, wherever those are from.
  func takeOver(_ request: PopupOpenRequest) {
    if rules.opensFromArea, let focused = host.focused, !contains(focused) { rememberFocus() }
    openAnchor = request.anchor
    write { $0.trigger = request.trigger }
    change(payload: request.payload, request)
    center.layAgain(from: self)
  }

  @discardableResult private func change(payload: AnyHashable?, _ request: PopupOpenRequest) -> Bool {
    guard payload != state.payload else { return false }
    let details = ChangeDetails(
      reason: request.reason, event: request.event, source: source(request.reason, request.event))
    options.onPayloadChange?(payload, details)
    guard !details.isCanceled else { return false }
    write { $0.payload = payload }
    return true
  }

  private func source(_ reason: ChangeReason, _ event: InputEvent?) -> ChangeSource {
    reason == .imperative ? .programmatic : event?.source ?? .programmatic
  }

  private func allows(_ reason: ChangeReason, _ event: InputEvent?) -> Bool {
    let isRefused = kind.refusesDismissal && !options.isDismissible && Self.dismissals.contains(reason)
    guard let refusal = rules.refusal?(reason) ?? (isRefused ? .attempt : nil) else { return true }
    // Focus or the window leaving isn't a try to dismiss it.
    if refusal == .attempt, reason != .focusOut, reason != .windowBlur { options.onDismissAttempt?(reason, event) }
    return false
  }

  // MARK: Following the state

  private func stateChanged() {
    let state = state
    if state.modality != laidModality {
      laidModality = state.modality
      center.layAgain(from: self)
    }
    guard state.open != wasOpen else { return }
    wasOpen = state.open
    if state.open { opened() } else { closed() }
  }

  private func opened() {
    requested = nil
    if kind.sharesWarmth {
      let isInstant = center.warmth.isWarm
      center.closeOtherWarm(self, trigger: triggerRef, event: nil)
      center.warmth.opened(self)
      write { $0.isInstant = isInstant }
    }
    center.shown(self)
    center.willShow()
    rules.onChange(true)
    isFocusPending = true
    lastFocused = nil
    hadOneTrigger = triggers.count <= 1
    rememberFocus()
    // A key pressed away from the trigger opened it from where focus was, unless that was a popup
    // that just closed.
    openedWithoutTrigger = opener == .imperative || rules.opensFromArea
      || openedByKey && before != nil && cameFrom == nil && inherited.isEmpty
        && !(returnTrigger.map { host.isInside(before!, $0) } ?? false)
    presence.set(true)
    if isBound { show() }
  }

  private func closed() {
    let closed = requested ?? (PopupResult(reason: .imperative, source: .programmatic), kind.returnsFocus ? .now : .never, false)
    requested = nil
    closeReason = closed.result.reason
    let hadFocus = host.focused.map { host.part($0) == nil || contains($0) } ?? true
    rules.onChange(false)
    // Popups opened from inside close first, so their focus returns in here before it leaves.
    for child in center.open.reversed() where child.parent === self {
      child.close(PopupCloseRequest(reason: .parentClose, source: closed.result.source))
    }
    hover.clear()
    if kind.sharesWarmth { center.warmth.closed(self) }
    if !closed.isHandingOn { center.release(self) }
    let targets = returnTargets()
    let wasShowing = isShowing
    hide(targets)
    if closed.result.reason == .outsidePress, laidModality.consumesOutsidePress, wasShowing, options.animation.exit > 0 {
      releaseLayer = host.layers.push(LayerStack.Layer(content: content, onOutsidePress: { [weak self] event in
        self.map { $0.center.pressWhileLeaving($0, event) } ?? false
      }))
    }
    opener = .imperative
    isFocusPending = false
    if hadFocus, wasShowing, kind.movesFocus {
      switch closed.focus {
      case .never: break
      case .now: returnFocus(to: targets)
      case .afterInput:
        let openings = center.openings
        _ = host.after(0) { [weak self] in
          guard let self, !isOpen, center.openings == openings, !host.hasFocusElsewhere else { return }
          if host.focused.map({ self.host.isInside($0, self.content) || self.host.part($0) == nil }) ?? true {
            returnFocus(to: targets)
          }
        }
      }
    }
    presence.set(false)
    settle(closed.result)
  }

  private func settle(_ result: PopupResult) {
    let listeners = closeListeners
    closeListeners = []
    for listener in listeners { listener(result) }
  }

  private func phaseChanged(_ phase: Presence.Phase) {
    write { $0.phase = phase }
    if phase == .hidden {
      center.left(self)
      if !isShowing {
        releaseLayer?()
        releaseLayer = nil
      }
    }
    if phase == .shown || phase == .hidden { options.onOpenChangeComplete?(phase == .shown) }
  }

  /// The renderer finished animating it in or out.
  public func animationFinished() { presence.finish() }

  /// Stops everything. A primitive does it for its popup.
  public func destroy() {
    isDestroyed = true
    unsubscribe?()
    unsubscribe = nil
    hover.clear()
    presence.stop()
    isShowing = false
    releaseLayer?()
    releaseLayer = nil
    if kind.sharesWarmth { center.warmth.closed(self) }
    center.remove(self)
    settle(PopupResult(reason: Self.unmounted, source: .programmatic, value: nil))
  }

  // MARK: Parts

  /// A trigger entered the tree. Its payload and whether it's disabled are read as they're needed.
  public func bindTrigger(
    _ ref: PartRef, key: String = "", payload: @escaping @MainActor () -> AnyHashable? = { nil },
    isDisabled: @escaping @MainActor () -> Bool = { false }
  ) -> Cleanup {
    triggers[key] = Trigger(ref: ref, payload: payload, isDisabled: isDisabled)
    center.add(triggersOf: self)
    return { [weak self] in
      guard let self, triggers[key]?.ref == ref else { return }
      triggers[key] = nil
      hover.left(key)
      if triggers.isEmpty { center.remove(triggersOf: self) }
      guard isOpen, state.trigger == key, kind.placement != nil, openAnchor == nil, options.anchor == nil else { return }
      _ = host.after(0) { [weak self] in
        guard let self, triggers[key] == nil, state.trigger == key else { return }
        anchorHidden()
      }
    }
  }

  /// The content entered the tree. It shows once it's open, and focus moves in after its own
  /// parts have bound.
  public func bindContent() -> Cleanup {
    isBound = true
    if isOpen { show() }
    return { [weak self] in
      guard let self else { return }
      isBound = false
      guard isShowing else { return }
      // Removed while it's open, like with the view it's in: focus goes back to what opened it.
      let focusLeft = host.focused.map { self.host.part($0) == nil } ?? true
      let targets = returnTargets()
      hide(targets)
      if focusLeft, kind.movesFocus { returnFocus(to: targets) }
    }
  }

  /// Nothing shows its place any more, like a trigger scrolled out of view. It closes, or it would
  /// still take the next Escape. A trigger that leaves the tree does this itself.
  public func anchorHidden() { close(PopupCloseRequest(reason: .anchorHidden, focus: .never)) }

  private func show() {
    guard !isShowing else { return }
    isShowing = true
    if opener == .initial, before == nil { rememberFocus() }
    let trigger = triggerRef
    // Without a trigger, it nests in the popup it's rendered in.
    parent = center.open.last { $0 !== self && host.isInside(trigger ?? content, $0.content) }
    var up = parent
    while let next = up, !next.kind.stacks { up = next.parent }
    stacksOn = kind.stacks ? up : nil
    write { $0.isNested = stacksOn != nil }
    neighbours = nearby(returnTrigger ?? before)
    center.show(self)
    _ = host.after(0) { [weak self] in self?.focusFirst() }
  }

  private func hide(_ targets: [PartRef]) {
    guard isShowing else { return }
    isShowing = false
    releaseLayer?()
    releaseLayer = nil
    parent = nil
    stacksOn = nil
    write { $0.stack = 0 }
    center.hide(self, targets: targets)
    if !isBound || !state.isMounted { center.left(self) }
  }

  func setStack(_ stack: Int) { write { $0.stack = stack } }

  func lay(order: Int, usable: [PartRef]) {
    self.order = order
    var branches = triggers.values.filter { kind.openers.contains(.press) && !$0.isDisabled() }.map(\.ref)
    if let triggerRef, !rules.opensFromArea { branches.append(triggerRef) }
    releaseLayer = host.layers.push(LayerStack.Layer(
      content: content, branches: branches + rules.usable() + usable, isModal: state.modality == .full,
      onEscape: { [weak self] event in
        guard let self, rules.takesEscape() else { return false }
        close(PopupCloseRequest(reason: .escapeKey, event: event))
        return true
      },
      onOutsidePress: { [weak self] event in self.map { $0.center.pressOutside($0, event) } ?? false }))
  }

  func pressedOutside(_ event: InputEvent) {
    // Only the primary button dismisses a dialog.
    if kind.shieldsBeneath, case .pointer(let input) = event, input.button != 0 { return }
    close(PopupCloseRequest(reason: .outsidePress, event: event, focus: .afterInput))
  }

  // MARK: Triggers and placement

  /// The part it opens from: the trigger that opened it last, or the first one.
  public var triggerRef: PartRef? {
    if let trigger = rules.trigger { return trigger() }
    return state.trigger.flatMap { triggers[$0]?.ref } ?? firstTrigger
  }
  private var firstTrigger: PartRef? {
    triggers.values.map(\.ref).min { (host.part($0)?.order ?? .max) < (host.part($1)?.order ?? .max) }
  }
  /// Only the trigger that opened it, so focus never returns to another one once that's gone.
  private var returnTrigger: PartRef? {
    guard rules.trigger == nil, let key = state.trigger else { return triggerRef }
    return triggers[key]?.ref ?? (hadOneTrigger ? firstTrigger : nil)
  }

  /// What it's placed against. Stays where it was once the part is gone.
  public var anchorFrame: CGRect? {
    let frame: CGRect? = switch openAnchor ?? options.anchor {
    case .part(let ref): host.frame(of: ref)
    case .point(let point): CGRect(origin: point, size: .zero)
    case .rect(let read): read()
    case nil: triggerRef.flatMap(host.frame(of:))
    }
    if let frame { lastAnchor = frame }
    return frame ?? lastAnchor
  }

  /// Where the content goes, given what it would take with all the room it wants. Ask on every
  /// layout, so it follows its anchor. Nil for a popup that isn't placed, or has no anchor.
  public func position(for size: CGSize, arrow: CGSize = .zero) -> PopupPosition? {
    guard let preferred = kind.placement, let anchor = anchorFrame else { return nil }
    let viewport = host.viewport
    let position = (options.placement ?? preferred).position(
      size, beside: anchor, in: viewport, direction: host.layoutDirection, arrow: arrow,
      keepsInside: insideAt.map { $0 == (anchor, viewport) } ?? false)
    insideAt = position.isInside ? (anchor, viewport) : nil
    return position
  }

  // MARK: Focus

  /// Whether a part is in the content or in a popup opened from there.
  public func contains(_ ref: PartRef) -> Bool {
    host.isInside(ref, content) || center.open.contains { $0.parent === self && $0.contains(ref) }
  }

  /// Moves focus to the trigger that opened it last, or the first one.
  @discardableResult public func focusTrigger() -> Bool { triggerRef.map { host.focus(focusable($0)) } ?? false }

  /// The part, or the one it's rendered around when it can't take focus itself.
  private func focusable(_ ref: PartRef) -> PartRef {
    host.part(ref)?.focusPolicy == FocusPolicy.none ? host.tabStops(in: ref).last ?? ref : ref
  }

  private func rememberFocus() {
    before = host.focused.flatMap { host.isInside($0, content) ? nil : $0 }
    cameFrom = before.flatMap { center.popup(containing: $0) }
    inherited = cameFrom == nil ? center.justClosed ?? [] : []
  }

  private func focusFirst() {
    // What only hover and focus open takes no focus. A context menu or submenu names no opener, and does.
    let isHoverOnly = !kind.openers.isEmpty && !kind.openers.contains(.press)
    guard isFocusPending, isShowing, isOpen, kind.movesFocus, !isHoverOnly else { return }
    isFocusPending = false
    // Something inside took it already.
    if let focused = host.focused, contains(focused), !(triggerRef.map { host.isInside(focused, $0) } ?? false) { return }
    let target: PartRef?
    switch (opener, options.initialFocus) {
    case (.hover, _), (_, .none): return
    case (.initial, _) where !kind.focusesFromStart: return
    case (.touch, .automatic), (_, .content): target = content
    case (_, .part(let part)): target = part()
    case (_, .automatic): target = rules.preferredFocus() ?? host.tabStops(in: content).first
    }
    // What can't take it would leave focus behind the popup.
    if target.map({ !center.moveFocus($0) }) ?? true { _ = center.moveFocus(content) }
  }

  /// Where focus goes back to, in order. Opened without its trigger, what had focus comes first.
  private func returnTargets() -> [PartRef] {
    guard !isResolving else { return [] }
    isResolving = true
    defer { isResolving = false }
    let trigger = returnTrigger.map { [focusable($0)] } ?? []
    let earlier = (before.map { [$0] } ?? []) + (cameFrom?.returnTargets() ?? inherited)
    return (openedWithoutTrigger ? earlier + trigger : trigger + earlier) + neighbours + (triggerRef.map { [$0] } ?? [])
  }

  private func returnFocus(to targets: [PartRef]) {
    var targets = targets
    switch options.finalFocus {
    case .none: return
    case .trigger: break
    case .part(let part): if let part = part() { targets.insert(part, at: 0) }
    }
    guard let index = targets.firstIndex(where: { !host.isInside($0, content) && center.moveFocus($0) }) else { return }
    // What it went back to can leave with the close, like the row a confirm dialog's action
    // removes. Then the next one gets a turn.
    let rest = Array(targets[(index + 1)...])
    let openings = center.openings
    _ = host.after(0.1) { [weak self] in
      guard let self, host.part(targets[index]) == nil, center.openings == openings,
            host.focused.map({ self.host.part($0) == nil }) ?? true else { return }
      _ = rest.first { self.center.moveFocus($0) }
    }
  }

  /// The Tab stops around a part, nearest first, for when it's gone by the time focus returns:
  /// others of its kind, like the next row, then the rest.
  private func nearby(_ ref: PartRef?) -> [PartRef] {
    guard let ref, let order = host.part(ref)?.order else { return [] }
    let stops = host.tabStops(in: nil).filter { $0 != ref && !host.isInside($0, content) }
    let after = stops.filter { (host.part($0)?.order ?? 0) > order }
    let near = after + stops.dropLast(after.count).reversed()
    let alike = near.filter { $0.instance == ref.instance && $0.slot == ref.slot }
    return alike + near.filter { !alike.contains($0) }
  }

  /// Focus moved, or was lost, somewhere in the host.
  func focusChanged() {
    let focused = host.focused
    hover.focusChanged(to: focused)
    guard isShowing, isOpen else { return }
    guard let focused else {
      // The part that had it can't keep it, so the popup takes it rather than losing the keyboard.
      if let last = lastFocused, kind.movesFocus, (host.part(last)?.focusPolicy ?? FocusPolicy.none) == .none {
        lastFocused = nil
        _ = center.moveFocus(content)
      }
      return
    }
    if contains(focused) {
      lastFocused = focused
      return
    }
    lastFocused = nil
    guard flows, kind.closesOnFocusLoss, !isOnTrigger(focused) else { return }
    close(PopupCloseRequest(reason: .focusOut, event: .focus(FocusInput(isFocused: true, source: host.lastInput)), focus: .never))
  }

  /// The active trigger counts as inside. So does another one being pressed, which takes the popup
  /// over, and a part whose presses never close it.
  private func isOnTrigger(_ ref: PartRef) -> Bool {
    if let triggerRef, host.isInside(ref, triggerRef) { return true }
    guard host.lastInput != .keyboard else { return false }
    if (rules.usable() + host.layers.persistent).contains(where: { host.isInside(ref, $0) }) { return true }
    return kind.openers.contains(.press) && triggers.values.contains { !$0.isDisabled() && host.isInside(ref, $0.ref) }
  }

  private var flows: Bool {
    if case .flows = kind.tab { return !state.modality.trapsFocus }
    return false
  }

  /// Keys the content's own parts didn't take. Handles Tab.
  public func contentKey(_ input: KeyPress) -> Bool {
    guard isShowing, isOpen, input.key == .tab, input.modifiers.subtracting(.shift).isEmpty else { return false }
    let isBackward = input.modifiers.contains(.shift)
    switch kind.tab {
    case .native: return false
    case .closes:
      let next = stop(after: (triggerRef ?? before).map(focusable), isBackward)
      if close(PopupCloseRequest(reason: .focusOut, event: .key(input), focus: .never)), let next { host.focus(next) }
      return true
    case .flows:
      let stops = host.tabStops(in: content)
      if let next = Self.step(from: host.focused, in: stops, isBackward, host) { return host.focus(next) }
      if state.modality.trapsFocus {
        return host.focus((isBackward ? stops.last : stops.first) ?? content)
      }
      guard let origin = (triggerRef ?? before).map(focusable) else { return false }
      if !isBackward || !host.focus(origin), let next = stop(after: origin, isBackward) { host.focus(next) }
      focusChanged()
      return true
    }
  }

  /// Keys on a trigger: Tab goes into the open popup, wherever that's rendered.
  public func triggerKey(_ input: KeyPress) -> Bool {
    guard isShowing, isOpen, flows, input.key == .tab, input.modifiers.isEmpty else { return false }
    let first = host.tabStops(in: content).first
    if first == nil, !kind.openers.contains(.press) { return false }
    return host.focus(first ?? content)
  }

  /// The stop outside the popup that Tab goes to from `origin`, past the last one wrapping.
  private func stop(after origin: PartRef?, _ isBackward: Bool) -> PartRef? {
    let stops = host.tabStops(in: nil).filter { stop in
      !contains(stop) && host.layers.scope?.contains { host.isInside(stop, $0) } ?? true
    }
    return Self.step(from: origin, in: stops, isBackward, host) ?? (isBackward ? stops.last : stops.first)
  }

  private static func step(from ref: PartRef?, in stops: [PartRef], _ isBackward: Bool, _ host: any UIHost) -> PartRef? {
    guard let order = ref.flatMap(host.part)?.order else { return isBackward ? stops.last : stops.first }
    return isBackward ? stops.last { (host.part($0)?.order ?? 0) < order } : stops.first { (host.part($0)?.order ?? 0) > order }
  }
}
