// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/toast/{toast,toast-api,toast-parts,toast-dom}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. `focus()` stands in for the F6 shortcut, the renderer hands over the toasts' heights, and a swipe can't start on a button.

import CoreGraphics
import Foundation

public enum ToastSide: Sendable, Hashable { case top, bottom }

@MainActor public struct ToastRegionOptions {
  public var toaster: Toaster
  /// The edge it sits on. Swiping toward it dismisses a toast.
  public var side: ToastSide
  /// Where along that edge. Swiping toward `start` and `end` dismisses too.
  public var align: PopupAlign
  /// Older toasts wait, with their time stopped, until there's room.
  public var maxVisible: Int
  /// Whether the stack is always expanded. Otherwise it is while the pointer or keyboard focus is in it.
  public var isExpanded: Bool
  public var pausesOnHover: Bool
  public var pausesOnWindowBlur: Bool
  /// How long a new toast takes to animate in, in seconds.
  public var enter: Double
  /// The longest a toast takes to animate out, in seconds. See `ToastRegionApi.animationFinished(_:)`.
  public var exit: Double
  public var label: String
  /// What VoiceOver says once a toast's action has run for a second. Empty says nothing.
  public var pendingAnnouncement: String

  public init(toaster: Toaster = .shared, side: ToastSide = .bottom, align: PopupAlign = .end, maxVisible: Int = 3,
              isExpanded: Bool = false, pausesOnHover: Bool = true, pausesOnWindowBlur: Bool = true, enter: Double = 0, exit: Double = 0,
              label: String = "Notifications", pendingAnnouncement: String = "Loading") {
    self.toaster = toaster
    self.side = side
    self.align = align
    self.maxVisible = maxVisible
    self.isExpanded = isExpanded
    self.pausesOnHover = pausesOnHover
    self.pausesOnWindowBlur = pausesOnWindowBlur
    self.enter = enter
    self.exit = exit
    self.label = label
    self.pendingAnnouncement = pendingAnnouncement
  }
}

/// A toast as a region shows it.
public struct ToastItem: Identifiable, Equatable {
  public var toast: Toast
  /// 0 for the newest. One that's leaving keeps the place it had.
  public var index: Int
  /// Animating out, closed or pushed past `maxVisible`.
  public var isLeaving: Bool
  public var id: String { toast.id }
}

/// How an action or close button of a toast is doing.
public struct ToastButtonState: Equatable {
  public var isPending = false
  /// Why its action failed, until it's pressed again.
  public var failure: PopupActionFailure?
}

public struct ToastSwipeState: Equatable {
  /// How far the toast shows from its place.
  public var offset: CGVector
  /// The way it was dismissed. Nil while the pointer still holds it.
  public var direction: ToastSwipe.Direction?
}

public struct ToastRegionState: Equatable {
  /// Newest first, with the ones animating out.
  public internal(set) var items: [ToastItem] = []
  public internal(set) var side = ToastSide.bottom
  public internal(set) var align = PopupAlign.end
  public internal(set) var isAlwaysExpanded = false
  public internal(set) var isHovered = false
  /// Keyboard focus is in it.
  public internal(set) var isFocused = false
  public internal(set) var isPaused = true
  /// Toasts a running action holds open.
  public internal(set) var held: Set<String> = []
  /// By toast.
  public internal(set) var swipes: [String: ToastSwipeState] = [:]
  /// By part: a toast's action, cancel or close button.
  public internal(set) var buttons: [PartRef: ToastButtonState] = [:]

  public var isExpanded: Bool { isAlwaysExpanded || isHovered || isFocused }
  public var hasToasts: Bool { items.contains { !$0.isLeaving } }
  public func item(_ id: String) -> ToastItem? { items.first { $0.id == id } }
  /// Whether a toast's time stands still. Never for one that stays until it's dismissed.
  public func isPaused(_ id: String) -> Bool {
    guard let item = item(id), !item.isLeaving, item.toast.duration.isFinite else { return false }
    return isPaused || held.contains(id)
  }
}

/// Where each toast goes in the expanded stack. Ones that are leaving aren't in it, so the rest
/// close up around them.
public struct ToastStack: Equatable, Sendable {
  /// How far the toasts in front of each reach, by toast.
  public private(set) var offsets: [String: CGFloat] = [:]
  public private(set) var total: CGFloat = 0
  /// The height of the newest, which a collapsed stack takes.
  public private(set) var front: CGFloat = 0

  public init(_ items: [ToastItem], heights: [String: CGFloat]) {
    for item in items where !item.isLeaving {
      let height = heights[item.id] ?? 0
      if offsets.isEmpty { front = height }
      offsets[item.id] = total
      total += height
    }
  }
}

@MainActor public final class ToastRegionApi {
  private let context: PrimitiveContext<ToastRegionOptions, ToastRegionState>
  private let host: any UIHost
  private let region: PartRef
  private let announcer: PopupPendingAnnouncer
  private lazy var timers = ToastTimers(host: host) { [weak self] id in self?.close(id, reason: "timeout") ?? true }
  private var toaster: Toaster
  private var unfollow: Cleanup?
  private var isAttached = false
  private var isWindowAway = false

  /// The update of each toast that was announced, and the toasts waiting to be.
  private var announced: [String: Int] = [:]
  private var unread: Set<String> = []
  private var announcing: Cleanup?
  private var waitingSince: Double?
  /// The exits under way.
  private var exits: [String: Cleanup] = [:]

  /// Where focus was before it came in.
  private var returnTarget: PartRef?
  private var wasBroughtIn = false
  private var press: (id: String, start: CGPoint, axis: Axis?, x: VelocityTracker, y: VelocityTracker)?

  init(_ context: PrimitiveContext<ToastRegionOptions, ToastRegionState>) {
    self.context = context
    host = context.host
    region = context.ref("region")
    toaster = context.options.toaster
    announcer = PopupPendingAnnouncer(host: context.host) { context.options.pendingAnnouncement }
    timers.pause(.detached)
    context.onOptions { [weak self] _ in self?.optionsChanged() }
    context.onDestroy { [weak self] in
      self?.detach()
      self?.timers.destroy()
    }
  }

  var label: String { context.options.label }
  var durations: Presence.Durations { .init(enter: context.options.enter, exit: context.options.exit) }

  // MARK: For callers

  /// Moves focus to the newest toast, or back where it was when it's in the region already. Give it a key, like F6.
  @discardableResult public func focus() -> Bool {
    if holdsFocus {
      returnFocus()
      return true
    }
    let before = host.focused
    guard let first = context.elements("toast").first(where: { context.state.item($0.ref.key)?.isLeaving == false }) else { return false }
    wasBroughtIn = true
    guard host.focus(first.ref) else {
      wasBroughtIn = false
      return false
    }
    returnTarget = before
    return true
  }

  /// Stops every toast's time, until each reason that did is cleared.
  public func pause(_ reason: ToastPause) {
    timers.pause(reason)
    context.store.update { $0.isPaused = timers.isPaused }
  }
  public func resume(_ reason: ToastPause) {
    timers.resume(reason)
    context.store.update { $0.isPaused = timers.isPaused }
  }

  /// Seconds a toast has left, for a bar that runs out.
  public func remaining(_ id: String) -> Double? { timers.remaining(id) }

  /// The renderer finished animating a toast out.
  public func animationFinished(_ id: String) {
    guard let exit = exits.removeValue(forKey: id) else { return }
    exit()
    context.store.update { state in
      state.items.removeAll { $0.isLeaving && $0.id == id }
      state.swipes[id] = nil
      state.held.remove(id)
      state.buttons = state.buttons.filter { $0.key.key != id }
    }
    announcePending()
  }

  @discardableResult func close(_ id: String, reason: ChangeReason, event: InputEvent? = nil) -> Bool {
    toaster.close(id, reason: reason, event: event)
  }

  // MARK: Following the toaster

  /// It follows its toaster while the region is on screen, so an instance nobody shows runs no timers.
  func attach() -> Cleanup {
    isAttached = true
    follow()
    refresh()
    resume(.detached)
    let center = PopupCenter.of(host)
    let usable = center.keepUsable(region)
    let window = center.onWindow { [weak self] isKey in
      self?.isWindowAway = !isKey
      self?.syncPauses()
    }
    return { [weak self] in
      usable()
      window()
      self?.detach()
    }
  }

  private func detach() {
    guard isAttached else { return }
    isAttached = false
    unfollow?()
    unfollow = nil
    announcing?()
    announcing = nil
    waitingSince = nil
    press = nil
    announcer.set(false)
    for exit in exits.values { exit() }
    exits = [:]
    context.store.update { state in
      state.items = []
      state.swipes = [:]
      state.held = []
      state.buttons = [:]
      state.isHovered = false
      state.isFocused = false
    }
    for reason in [ToastPause.hover, .focus, .window, .swipe] { resume(reason) }
    pause(.detached)
  }

  private func follow() {
    unfollow?()
    toaster = context.options.toaster
    unfollow = toaster.subscribe { [weak self] in self?.refresh() }
  }

  private func optionsChanged() {
    guard isAttached else { return }
    if context.options.toaster !== toaster { follow() }
    refresh()
    syncPauses()
  }

  private func syncPauses() {
    let options = context.options
    options.pausesOnHover && context.state.isHovered ? pause(.hover) : resume(.hover)
    options.pausesOnWindowBlur && isWindowAway ? pause(.window) : resume(.window)
  }

  private func refresh() {
    let visible = Array(toaster.toasts.prefix(max(0, context.options.maxVisible)))
    let shown = Set(visible.map(\.id))
    var items = visible.enumerated().map { ToastItem(toast: $1, index: $0, isLeaving: false) }
    items += context.state.items.filter { !shown.contains($0.id) }.map { ToastItem(toast: $0.toast, index: $0.index, isLeaving: true) }
    items.sort { $0.toast.order > $1.toast.order }
    // Before anything leaves, so focus still finds the toasts around it.
    let leaving = items.filter { $0.isLeaving && exits[$0.id] == nil }
    context.store.update { $0.items = items }
    updateTimers()

    for toast in visible where announced[toast.id] != toast.version {
      announced[toast.id] = toast.version
      unread.insert(toast.id)
    }
    let queued = Set(toaster.toasts.map(\.id))
    announced = announced.filter { queued.contains($0.key) }
    if !unread.isEmpty { scheduleAnnouncement() }

    // One that came back stays.
    for id in shown {
      exits.removeValue(forKey: id)?()
      if context.state.swipes[id]?.direction != nil { context.store.update { $0.swipes[id] = nil } }
    }
    for item in leaving { leave(item.id) }
  }

  private func leave(_ id: String) {
    if press?.id == id { endPress() }
    let ref = context.ref("toast", id)
    if let focused = host.focused, host.isInside(focused, ref) { moveFocus(from: id) }
    let seconds = context.options.exit
    exits[id] = host.after(max(0, seconds)) { [weak self] in self?.animationFinished(id) }
  }

  private func updateTimers() {
    let state = context.state
    timers.update(
      state.items.filter { !$0.isLeaving }.map {
        ToastTimers.Entry(id: $0.id, version: $0.toast.version, duration: $0.toast.duration, isHeld: state.held.contains($0.id))
      },
      queued: Set(toaster.toasts.map(\.id)))
  }

  // MARK: Announcing

  /// Toasts that arrive close together are read together: each waits a little for the next, up to a
  /// limit, so the first is never replaced before it's read.
  private func scheduleAnnouncement() {
    let since = waitingSince ?? host.now
    waitingSince = since
    announcing?()
    announcing = host.after(min(0.1, since + 0.4 - host.now)) { [weak self] in self?.announce() }
  }

  private func announce() {
    announcing = nil
    waitingSince = nil
    let toasts = context.state.items.filter { !$0.isLeaving && unread.contains($0.id) }.map(\.toast)
    unread = []
    for priority in [AnnouncementPriority.assertive, .polite] {
      let texts = toasts.filter { $0.priority == priority }.flatMap { [$0.title, $0.description].compactMap { $0 } }
      let text = Self.sentences(texts)
      if !text.isEmpty { host.announce(text, priority: priority) }
    }
  }

  /// Reads texts one after another, with a stop after each that has none.
  static func sentences(_ texts: [String]) -> String {
    texts.filter { !$0.isEmpty }.reduce("") { all, text in
      guard let last = all.last else { return text }
      return all + (".!?…。！？".contains(last) ? " " : ". ") + text
    }
  }

  // MARK: Focus and the pointer

  private var holdsFocus: Bool { host.focused.map { host.isInside($0, region) } ?? false }

  /// Focus moved to or from a part in the region.
  func focusChanged(_ input: FocusInput) {
    let isInside = holdsFocus
    if input.isFocused, let from = input.other, !host.isInside(from, region) { returnTarget = from }
    if !isInside { wasBroughtIn = false }
    // A press focuses what it lands on, which would hold the stack open until one somewhere else.
    let isFocused = isInside && (wasBroughtIn || input.source == .keyboard || input.source == .virtual)
    context.store.update { $0.isFocused = isFocused }
    isFocused ? pause(.focus) : resume(.focus)
  }

  private func returnFocus() {
    wasBroughtIn = false
    if let returnTarget, host.part(returnTarget) != nil, host.focus(returnTarget) { return }
    host.focus(nil)
    context.store.update { $0.isFocused = false }
    resume(.focus)
  }

  private func moveFocus(from id: String) {
    let open = context.elements("toast").map(\.ref.key).filter { $0 == id || context.state.item($0)?.isLeaving == false }
    if let next = Self.focusAfterClose(open, closing: id) { host.focus(context.ref("toast", next)) } else { returnFocus() }
  }

  /// The next toast, else the one before. Nil when there's none, and focus goes back where it was.
  static func focusAfterClose(_ toasts: [String], closing: String) -> String? {
    let rest = toasts.filter { $0 != closing }
    guard !rest.isEmpty else { return nil }
    return rest[min(toasts.firstIndex(of: closing) ?? 0, rest.count - 1)]
  }

  /// Tab past the edge goes back where focus was, when `focus()` brought it in.
  func regionKey(_ input: KeyPress) -> Bool {
    guard wasBroughtIn, input.key == .tab, input.modifiers.subtracting(.shift).isEmpty,
          let returnTarget, host.part(returnTarget) != nil else { return false }
    let stops = host.tabStops(in: region)
    guard host.focused == (input.modifiers.contains(.shift) ? stops.first : stops.last) else { return false }
    returnFocus()
    return true
  }

  func toastKey(_ id: String, _ input: KeyPress) -> Bool {
    guard input.key == .escape, let item = context.state.item(id), !item.isLeaving, item.toast.isDismissible else { return false }
    close(id, reason: .escapeKey, event: .key(input))
    // Even when it stayed, what's beneath stays open too.
    return true
  }

  func regionPointer(_ input: PointerInput) {
    guard input.kind != .touch, input.phase == .enter || input.phase == .leave else { return }
    context.store.update { $0.isHovered = input.phase == .enter }
    syncPauses()
  }

  // MARK: Swiping

  func toastPointer(_ id: String, _ input: PointerInput) -> Bool {
    switch input.phase {
    case .down:
      guard input.button == 0, let item = context.state.item(id), !item.isLeaving, item.toast.isDismissible else { return false }
      press = (id, input.location, nil, VelocityTracker(), VelocityTracker())
      track(input)
      return true
    case .move:
      return move(id, input)
    case .up, .cancel:
      guard let press, press.id == id else { return false }
      finishSwipe(press.axis, input)
      return true
    case .enter, .leave: return false
    }
  }

  private func track(_ input: PointerInput) {
    press?.x.add(input.location.x, at: input.time)
    press?.y.add(input.location.y, at: input.time)
  }

  private var directions: [ToastSwipe.Direction] {
    ToastSwipe.directions(side: context.state.side, align: context.state.align, in: host.layoutDirection)
  }

  private func moved(_ input: PointerInput) -> CGVector {
    let start = press?.start ?? input.location
    return CGVector(dx: input.location.x - start.x, dy: input.location.y - start.y)
  }

  private func move(_ id: String, _ input: PointerInput) -> Bool {
    guard let press, press.id == id else { return false }
    track(input)
    let moved = moved(input)
    if press.axis == nil {
      switch ToastSwipe.start(moved, toward: directions) {
      case .undecided: return true
      case .refused:
        self.press = nil
        return true
      case .swipe(let axis):
        self.press?.axis = axis
        pause(.swipe)
      }
    }
    guard let axis = self.press?.axis else { return true }
    let offset = ToastSwipe.offset(moved, along: axis, toward: directions)
    context.store.update { $0.swipes[id] = ToastSwipeState(offset: offset) }
    return true
  }

  private func finishSwipe(_ axis: Axis?, _ input: PointerInput) {
    guard let press, let axis else { return endPress() }
    var moved = moved(input)
    if axis == .horizontal { moved.dy = 0 } else { moved.dx = 0 }
    let velocity = CGVector(dx: press.x.velocity(at: input.time), dy: press.y.velocity(at: input.time))
    let direction = input.phase == .cancel ? nil : ToastSwipe.outcome(moved, velocity: velocity, toward: directions)
    self.press = nil
    resume(.swipe)
    // Set first, so it leaves the way it was thrown.
    if let direction { context.store.update { $0.swipes[press.id]?.direction = direction } }
    if direction == nil || !close(press.id, reason: .swipe, event: .pointer(input)) {
      context.store.update { $0.swipes[press.id] = nil }
    }
  }

  private func endPress() {
    press = nil
    resume(.swipe)
  }

  // MARK: Buttons

  /// Runs what a button does, then closes the toast. While that runs, the toast stays.
  func pressButton(_ ref: PartRef, _ button: ToastButton, reason: ChangeReason, event: InputEvent?) {
    guard context.state.buttons[ref]?.isPending != true, context.state.item(ref.key)?.isLeaving == false else { return }
    guard let action = button.action else {
      if button.dismisses { close(ref.key, reason: reason, event: event) }
      return
    }
    setButton(ref, ToastButtonState(isPending: true))
    runPopupAction(action) { [weak self] failure in
      guard let self else { return }
      // Nothing to say on a toast that left meanwhile.
      if isAttached, context.state.buttons[ref] != nil { setButton(ref, failure.map { ToastButtonState(failure: $0) }) }
      if failure == nil, button.dismisses { close(ref.key, reason: reason, event: event) }
    }
  }

  private func setButton(_ ref: PartRef, _ button: ToastButtonState?) {
    context.store.update { state in
      state.buttons[ref] = button
      let isHeld = state.buttons.contains { $0.key.key == ref.key && $0.value.isPending }
      if isHeld { state.held.insert(ref.key) } else { state.held.remove(ref.key) }
    }
    updateTimers()
    announcePending()
  }

  private func announcePending() { announcer.set(context.state.buttons.values.contains(where: \.isPending)) }
}

@MainActor public struct ToastRegionSlots {
  public typealias ToastSlot<Props> = Slot<ToastRegionState, ToastRegionApi, Props>

  /// Around the toasts. Render it even without any, above everything else.
  public let region = ToastSlot<Void>(
    "region", role: { $0.state.hasToasts ? .region : nil },
    semantics: { part in Semantics { $0.label = part.state.hasToasts ? part.api.label : nil } },
    onKey: { part, input in part.api.regionKey(input) },
    onPointer: { part, input in
      part.api.regionPointer(input)
      return false
    },
    bind: { $0.api.attach() })

  /// One toast. Its key is the toast's ID, like that of each part in it.
  public let toast: ToastSlot<Void> = {
    var slot = ToastSlot<Void>(
      "toast", role: { _ in .group }, present: { $0.state.item($0.key) != nil }, focus: { _ in .tabStop },
      semantics: { part in
        Semantics {
          let toast = part.state.item(part.key)?.toast
          $0.label = toast?.title ?? toast?.description
          if toast?.title != nil, part.host.part(part.ref("description", part.key)) != nil {
            $0.describedBy = part.ref("description", part.key)
          }
        }
      },
      onKey: { part, input in part.api.toastKey(part.key, input) },
      onPointer: { part, input in part.api.toastPointer(part.key, input) },
      onFocus: { part, input in part.api.focusChanged(input) })
    slot.transition = { part in
      part.state.item(part.key).map { Transition(phase: $0.isLeaving ? .leaving : .entering, durations: part.api.durations) }
    }
    return slot
  }()

  public let title = ToastSlot<Void>("title", role: { _ in .text })
  public let description = ToastSlot<Void>("description", role: { _ in .text })
  /// A bar that runs out with the toast's time, from `ToastRegionApi.remaining(_:)`.
  public let progress = ToastSlot<Void>(
    "progress", present: { $0.state.item($0.key)?.toast.duration.isFinite ?? false },
    semantics: { _ in Semantics { $0.isHidden = true } })

  /// The toast's `action`.
  public let action = button("action", reason: Popup.action) { $0?.action }
  /// The toast's `cancel`.
  public let cancel = button("cancel", reason: .closePress) { $0?.cancel }
  /// Closes the toast. Its props name it and say what runs first.
  public let close: ToastSlot<ToastButton> = {
    var slot = ToastSlot<ToastButton>("close", role: { _ in .button }, focus: { _ in .tabStop })
    slot.semantics = { buttonSemantics($0.state.buttons[$0.ref], $0.props.label) }
    slot.press = { part, event in part.api.pressButton(part.ref, part.props, reason: .closePress, event: event) }
    slot.onFocus = { part, input in part.api.focusChanged(input) }
    return slot
  }()

  private static func button(_ name: String, reason: ChangeReason, _ find: @escaping @MainActor (Toast?) -> ToastButton?) -> ToastSlot<Void> {
    var slot = ToastSlot<Void>(name, role: { _ in .button }, focus: { _ in .tabStop })
    slot.present = { find($0.state.item($0.key)?.toast) != nil }
    slot.semantics = { buttonSemantics($0.state.buttons[$0.ref], find($0.state.item($0.key)?.toast)?.label) }
    slot.press = { part, event in
      guard let button = find(part.state.item(part.key)?.toast) else { return }
      part.api.pressButton(part.ref, button, reason: reason, event: event)
    }
    slot.onFocus = { part, input in part.api.focusChanged(input) }
    return slot
  }

  private static func buttonSemantics(_ state: ToastButtonState?, _ label: String?) -> Semantics {
    Semantics {
      $0.label = label
      $0.isDisabled = state?.isPending ?? false
      $0.isBusy = state?.isPending ?? false
    }
  }
}

/// Shows a toaster's toasts: how many at once, for how long, how they're announced and swiped away,
/// and where focus goes when one closes. Place one per toaster.
@MainActor public let toastRegion = definePrimitive(
  name: "toast",
  state: { (_: ToastRegionOptions) in ToastRegionState() },
  sync: { (options: ToastRegionOptions, state: inout ToastRegionState) in
    state.side = options.side
    state.align = options.align
    state.isAlwaysExpanded = options.isExpanded
  },
  api: ToastRegionApi.init, slots: ToastRegionSlots())
