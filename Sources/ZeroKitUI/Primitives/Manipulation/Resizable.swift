// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/resizable/{resizable,resizable-api,resizable-dom}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Panels come from options rather than being found on the page, and a held key commits once it stops, since there are no key-ups.

import CoreGraphics
import Foundation

/// What `resizable` takes.
public struct ResizableOptions {
  /// In order. The handle after each one is keyed by the panel's `id`.
  public var panels: [ResizablePanel]
  /// Each panel's size in percent. Empty starts at the panels' own defaults. `onChange` runs through a
  /// drag; `onCommit` once it ends.
  public var layout: Control<[Double]>
  /// The way panels are laid out.
  public var orientation: Axis
  public var isDisabled: Bool
  /// How far an arrow moves a handle, in percent, and with Shift.
  public var step: Double
  public var largeStep: Double
  /// Saves the layout under this name when it's committed, and starts from it next time.
  public var autosaveID: String?
  public var storage: ResizableStorage
  @MainActor public init(
    panels: [ResizablePanel], layout: Control<[Double]> = Control(initial: []), orientation: Axis = .horizontal,
    isDisabled: Bool = false, step: Double = 1, largeStep: Double = 10, autosaveID: String? = nil,
    storage: ResizableStorage = .userDefaults
  ) {
    self.panels = panels
    self.layout = layout
    self.orientation = orientation
    self.isDisabled = isDisabled
    self.step = step
    self.largeStep = largeStep
    self.autosaveID = autosaveID
    self.storage = storage
  }
}

public struct ResizableState: Equatable {
  public internal(set) var panels: [ResizablePanel] = []
  /// Each panel's size in percent.
  public internal(set) var layout: [Double] = []
  public internal(set) var orientation = Axis.horizontal
  public internal(set) var isDisabled = false
  /// The panel whose handle the pointer is over, and whose is being dragged.
  public internal(set) var hovering: String?
  public internal(set) var dragging: String?
  /// The points panels share.
  var space = 0.0
  var limits: [ResizableLayout.Limits] = []
  /// The layout this set of panels started with, which a double-click puts back.
  var started: [Double] = []

  func index(_ panel: String) -> Int? {
    panels.firstIndex { $0.id == panel }.flatMap { layout.indices.contains($0) ? $0 : nil }
  }
  /// The handles that can't move on their own, which moves of the others stop at.
  var locked: Set<Int> { Set(panels.indices.filter { panels[$0].isHandleDisabled }) }

  public func size(_ panel: String) -> Double { index(panel).map { layout[$0] } ?? 0 }
  public func isCollapsed(_ panel: String) -> Bool { index(panel).map { limits[$0].isCollapsed(layout[$0]) } ?? false }

  /// A handle's place: the size of the panel before it, and how far it can go. At a limit only one way is left.
  public struct Handle: Equatable, Sendable {
    public var size: Double
    public var range: ClosedRange<Double>
    public var isDisabled: Bool
    public var isAtMin: Bool { size <= range.lowerBound + ResizableLayout.epsilon }
    public var isAtMax: Bool { size >= range.upperBound - ResizableLayout.epsilon }
  }
  /// Nil for the last panel, which has no handle.
  public func handle(_ panel: String) -> Handle? {
    guard let index = index(panel), index < layout.count - 1 else { return nil }
    return Handle(size: layout[index], range: ResizableLayout.bounds(layout, limits, handle: index, locked: locked),
                  isDisabled: isDisabled || panels[index].isHandleDisabled)
  }

  @MainActor mutating func sync(_ options: ResizableOptions) {
    let oldIDs = panels.map(\.id), ids = options.panels.map(\.id)
    panels = options.panels
    orientation = options.orientation
    isDisabled = options.isDisabled
    limits = panels.map { ResizableLayout.Limits($0, space: space) }
    let controlled = options.layout.value.flatMap { $0.count == ids.count ? $0 : nil }
    if ids != oldIDs || layout.count != ids.count {
      layout = controlled ?? start(options, from: oldIDs, to: ids)
      started = layout
    } else if let controlled, !ResizableLayout.same(controlled, layout) {
      layout = controlled
    }
  }

  /// Where a new set of panels starts: the saved layout, the sizes panels that stay had, the option's, or each panel's default.
  @MainActor private func start(_ options: ResizableOptions, from oldIDs: [String], to ids: [String]) -> [Double] {
    if let id = options.autosaveID, let saved = options.storage.layout(id, ids) { return ResizableLayout.fit(saved, limits) }
    if !oldIDs.isEmpty, layout.count == oldIDs.count { return ResizableLayout.carried(layout, oldIDs, to: ids, limits) }
    if options.layout.initial.count == ids.count { return ResizableLayout.fit(options.layout.initial, limits) }
    return ResizableLayout.initial(limits)
  }
}

@MainActor public final class ResizableApi {
  private let context: PrimitiveContext<ResizableOptions, ResizableState>
  private let drag = Drag()
  /// Where the drag started. Each move is measured from here, so a panel that snapped closed reopens on
  /// the way back.
  private var base: (handle: Int, layout: [Double])?
  /// The last layout a change asked for. A controlled group gets it back on its next render, which can be
  /// after the interaction ends.
  private var requested: [Double]?
  private var controlled: [Double]?
  private var limits: [ResizableLayout.Limits]
  /// The size each panel had before it last collapsed.
  private var expanded: [String: Double] = [:]
  private var keys: (start: [Double], event: InputEvent, timer: Cleanup)?
  private var waiting: Cleanup?

  /// How long after the last key a keyboard move commits, so holding one commits once.
  static let keyCommitDelay = 0.5

  init(_ context: PrimitiveContext<ResizableOptions, ResizableState>) {
    self.context = context
    limits = context.state.limits
    controlled = context.options.layout.value
    context.onOptions { [unowned self] in optionsChanged($0) }
    context.onDestroy { [unowned self] in
      drag.stop()
      keys?.timer()
      waiting?()
    }
  }

  // MARK: From outside

  /// Each panel's size in percent.
  public var layout: [Double] { requested ?? state.layout }

  /// Where to draw the panels and handles in `rect`.
  public func frames(in rect: CGRect, handleSize: CGFloat) -> ResizableLayout.Frames {
    ResizableLayout.frames(state.layout, in: rect, state.orientation, handleSize: handleSize, context.host.layoutDirection)
  }

  /// Tells the group how many points its panels share, from `ResizableLayout.space`, when that changes.
  /// Sizes in points need it: they keep theirs, which moves panels with the `.resize` reason. Call it
  /// outside of rendering.
  public func setSpace(_ space: CGFloat) {
    guard space > 0, !ResizableLayout.same(space, state.space) else { return }
    context.store.update { state in
      state.space = space
      state.limits = state.panels.map { ResizableLayout.Limits($0, space: space) }
    }
    refit()
  }

  /// Sets every panel's size at once, fitted to the panels' bounds. Returns whether anything changed, as each of these does.
  @discardableResult public func setLayout(_ layout: [Double], reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    layout.count == state.limits.count && changeNow(ResizableLayout.fit(layout, state.limits), reason, event)
  }

  @discardableResult public func collapse(_ panel: String, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    state.index(panel).map { collapse($0, reason, event) } ?? false
  }

  /// Expands a collapsed panel to the size it had before it collapsed, or its minimum.
  @discardableResult public func expand(_ panel: String, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    state.index(panel).map { expand($0, reason, event) } ?? false
  }

  /// Resizes one panel. Its neighbors give or take the difference.
  @discardableResult public func resize(_ panel: String, to size: ResizableSize, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    guard let index = state.index(panel), let target = size.percent(of: state.space) else { return false }
    return changeNow(ResizableLayout.resize(layout, state.limits, panel: index, to: target), reason, event)
  }

  public func isCollapsed(_ panel: String) -> Bool {
    state.index(panel).map { state.limits[$0].isCollapsed(layout[$0]) } ?? false
  }

  // MARK: Handles

  func hover(_ panel: String, _ isOver: Bool) {
    context.store.update { state in
      if isOver { state.hovering = panel } else if state.hovering == panel { state.hovering = nil }
    }
  }

  func pointer(_ input: PointerInput, on panel: String) -> Bool {
    drag.pointer(input) {
      guard input.button == 0, let handle = movable(panel) else { return nil }
      commitKeys()
      measure()
      let space = state.space
      guard space > 0 else { return nil }
      base = (handle, layout)
      context.store.update { $0.dragging = panel }
      let isVertical = state.orientation == .vertical
      return DragGesture(
        onMove: { [unowned self] sample in
          guard let base else { return }
          let by = isVertical ? sample.translation.dy
            : sample.translation.dx * (context.host.layoutDirection == .rightToLeft ? -1 : 1)
          request(ResizableLayout.move(base.layout, state.limits, handle: base.handle, by: by / space * 100, locked: state.locked),
                  .drag, sample.event)
        },
        onEnd: { [unowned self] sample, isCanceled in
          // Escape puts the layout back. The window taking the pointer keeps it.
          let moved = sample.translation != .zero
          endDrag(sample.event, restores: isCanceled && context.host.lastInput == .keyboard)
          if !isCanceled, !moved, input.clickCount == 2 { toggle(panel, sample.event) }
        })
    }
  }

  func key(_ input: KeyPress, on panel: String) -> Bool {
    guard !input.isShortcut, let handle = movable(panel) else { return false }
    let event = InputEvent.key(input), layout = layout, limits = state.limits, options = context.options
    if input.key == .enter {
      guard !input.isRepeat, let target = ResizableLayout.toggled(limits, handle: handle) else { return true }
      commitKeys()
      toggleCollapse(target, event)
      return true
    }
    let delta: Double
    switch input.key {
    case .home: delta = ResizableLayout.homeDelta(layout, limits, handle)
    case .end: delta = ResizableLayout.endDelta(layout, limits, handle)
    default:
      guard let step = input.step(along: state.orientation, context.host.layoutDirection) else { return false }
      delta = Double(step) * (input.modifiers.contains(.shift) ? options.largeStep : options.step)
    }
    step(handle, by: delta, .stepKey, event)
    return true
  }

  /// A screen reader's increment and decrement move the handle by `step`.
  func action(_ action: AccessibilityAction, on panel: String) -> Bool {
    guard action == .increment || action == .decrement, let handle = movable(panel) else { return false }
    let next = ResizableLayout.move(layout, state.limits, handle: handle, by: context.options.step * (action == .increment ? 1 : -1),
                                    threshold: 1, locked: state.locked)
    changeNow(next, .accessibilityAdjust, .accessibility(action))
    return true
  }

  /// Ends what the keyboard was moving, once keys stop or focus leaves.
  func commitKeys() {
    guard let ended = keys else { return }
    ended.timer()
    keys = nil
    complete(from: ended.start, .stepKey, ended.event)
  }

  func handleLeft(_ panel: String) {
    if state.dragging == panel { stopDrag() }
  }

  // MARK: Private

  private var state: ResizableState { context.state }

  /// The handle after a panel, when it can move.
  private func movable(_ panel: String) -> Int? {
    guard !state.isDisabled, let index = state.index(panel), index < state.layout.count - 1, !state.panels[index].isHandleDisabled
    else { return nil }
    return index
  }

  /// The panels' sizes on screen, for a group nobody has measured.
  private func measure() {
    let total = context.elements("panel").reduce(CGFloat(0)) {
      $0 + (state.orientation == .vertical ? $1.frame.height : $1.frame.width)
    }
    setSpace(total)
  }

  private func optionsChanged(_ options: ResizableOptions) {
    // Once an owner passes a new layout, the one a change asked for is theirs to keep.
    if let value = options.layout.value, value != controlled {
      controlled = value
      requested = nil
    }
    if requested?.count != state.layout.count { requested = nil }
    if let dragging = state.dragging, movable(dragging) == nil || base?.layout.count != state.layout.count { stopDrag() }
    refit()
  }

  /// New bounds or new space on the same panels move them. During a drag its own moves fit them.
  private func refit() {
    guard state.limits != limits else { return }
    limits = state.limits
    guard base == nil else { return }
    request(ResizableLayout.fit(layout, limits), .resize, nil)
    // No interaction completes this, so a controlled owner that ignores it leaves nothing asked.
    requested = nil
  }

  private func step(_ handle: Int, by delta: Double, _ reason: ChangeReason, _ event: InputEvent) {
    keys?.timer()
    let timer = context.host.after(Self.keyCommitDelay) { [weak self] in self?.commitKeys() }
    keys = (keys?.start ?? layout, event, timer)
    request(ResizableLayout.move(layout, state.limits, handle: handle, by: delta, threshold: 1, locked: state.locked), reason, event)
  }

  /// Ends a drag some other way than its release, keeping the layout.
  private func stopDrag() {
    drag.stop()
    endDrag(nil, restores: false)
  }

  private func endDrag(_ event: InputEvent?, restores: Bool) {
    guard let ended = base else { return }
    base = nil
    context.store.update { $0.dragging = nil }
    guard ended.layout.count == state.layout.count else { return }
    // Bounds that changed since the last move fit as part of the drag.
    request(ResizableLayout.fit(restores ? ended.layout : layout, state.limits), .drag, event)
    complete(from: ended.layout, .drag, event)
  }

  @discardableResult private func request(_ next: [Double], _ reason: ChangeReason, _ event: InputEvent?) -> Bool {
    let previous = layout
    guard !ResizableLayout.same(next, previous) else { return false }
    // A new change drops a completion still waiting for its owner.
    waiting?()
    // Set first: an owner that passes the layout straight back then finds it already asked for.
    let before = requested
    requested = next
    guard context.change(\.layout, \.layout, to: next, reason: reason, event: event)
      // A controlled layout back where its owner still has it changes nothing, but isn't refused.
      || next == state.layout else {
      requested = before
      return false
    }
    for (index, panel) in state.limits.enumerated() where panel.isCollapsed(next[index]) && !panel.isCollapsed(previous[index]) {
      let start = base.map { $0.layout[index] }.flatMap { panel.isCollapsed($0) ? nil : $0 }
      expanded[state.panels[index].id] = start ?? previous[index]
    }
    return true
  }

  @discardableResult private func changeNow(_ next: [Double], _ reason: ChangeReason, _ event: InputEvent?) -> Bool {
    commitKeys()
    let start = layout
    guard request(next, reason, event) else { return false }
    complete(from: start, reason, event)
    return true
  }

  /// An interaction ended. A controlled group completes with what its owner passed back, which can come
  /// with a later render: it waits for that, or a tenth of a second for an owner that ignored the change.
  private func complete(from start: [Double], _ reason: ChangeReason, _ event: InputEvent?) {
    let asked = requested
    requested = nil
    guard context.options.layout.isControlled, let asked, !ResizableLayout.same(asked, state.layout) else {
      return finish(from: start, reason, event)
    }
    waiting?()
    let bag = CleanupBag()
    waiting = { [weak self] in
      self?.waiting = nil
      bag.run()
    }
    let answer: Cleanup = { [weak self] in
      self?.waiting?()
      self?.finish(from: start, reason, event)
    }
    bag.add(context.store.subscribe { if $0.layout != $1.layout { answer() } })
    bag.add(context.host.after(0.1, answer))
  }

  private func finish(from start: [Double], _ reason: ChangeReason, _ event: InputEvent?) {
    let layout = state.layout
    guard !ResizableLayout.same(start, layout) else { return }
    if let id = context.options.autosaveID { context.options.storage.save(layout, id, state.panels.map(\.id)) }
    context.commit(\.layout, layout, reason: reason, event: event)
  }

  @discardableResult private func collapse(_ index: Int, _ reason: ChangeReason, _ event: InputEvent?, locked: Set<Int> = []) -> Bool {
    let panel = state.limits[index]
    guard panel.isCollapsible, !panel.isCollapsed(layout[index]) else { return false }
    let next = ResizableLayout.resize(layout, state.limits, panel: index, to: panel.collapsed, threshold: 1, locked: locked)
    return panel.isCollapsed(next[index]) && changeNow(next, reason, event)
  }

  @discardableResult private func expand(_ index: Int, _ reason: ChangeReason, _ event: InputEvent?, locked: Set<Int> = []) -> Bool {
    let panel = state.limits[index]
    guard panel.isCollapsed(layout[index]) else { return false }
    let target = max(panel.min, expanded[state.panels[index].id] ?? panel.initial ?? panel.min)
    let next = ResizableLayout.resize(layout, state.limits, panel: index, to: target, threshold: 1, locked: locked)
    return !panel.isCollapsed(next[index]) && changeNow(next, reason, event)
  }

  private func toggleCollapse(_ index: Int, _ event: InputEvent) {
    if state.limits[index].isCollapsed(layout[index]) { expand(index, .collapse, event, locked: state.locked) }
    else { collapse(index, .collapse, event, locked: state.locked) }
  }

  /// A double-click collapses or expands a panel next to the handle. When neither can, it puts the handle
  /// back where the layout started.
  private func toggle(_ panel: String, _ event: InputEvent) {
    guard let handle = movable(panel) else { return }
    if let target = ResizableLayout.toggled(state.limits, handle: handle) { return toggleCollapse(target, event) }
    let start = ResizableLayout.fit(state.started, state.limits)
    // Where a handle sits is the sum of the panels before it, so an earlier handle's move doesn't count.
    let delta = start[...handle].reduce(0, +) - layout[...handle].reduce(0, +)
    changeNow(ResizableLayout.move(layout, state.limits, handle: handle, by: delta, threshold: 1, locked: state.locked), .handleReset, event)
  }
}

@MainActor public struct ResizableSlots {
  public typealias Item = Slot<ResizableState, ResizableApi, Void>
  public let root = Item("root", role: { _ in .group }, semantics: { part in Semantics { $0.isDisabled = part.state.isDisabled } })
  /// Keyed by the panel's id. A panel collapsed to nothing isn't present, so nothing in it takes focus.
  public let panel = Item("panel", present: { part in
    !(part.state.isCollapsed(part.key) && ResizableLayout.same(part.state.size(part.key), 0))
  })
  /// Keyed by the id of the panel before it. Runs across the group, so a horizontal group's is vertical.
  public let handle = Item(
    "handle", role: { _ in .separator }, present: { $0.state.handle($0.key) != nil },
    focus: { part in part.state.handle(part.key)?.isDisabled == false ? .tabStop : .none },
    semantics: { part in
      Semantics {
        $0.orientation = part.state.orientation == .horizontal ? .vertical : .horizontal
        $0.controls = part.ref("panel", part.key)
        $0.label = part.state.panels.first { $0.id == part.key }?.handleLabel
        guard let handle = part.state.handle(part.key) else { return }
        $0.numericValue = handle.size.rounded()
        $0.range = handle.range.lowerBound.rounded()...handle.range.upperBound.rounded()
        $0.value = "\(Int(handle.size.rounded()))%"
        $0.isDisabled = handle.isDisabled
      }
    },
    onKey: { part, input in part.api.key(input, on: part.key) },
    onPointer: { part, input in
      if input.phase == .enter || input.phase == .leave { part.api.hover(part.key, input.phase == .enter) }
      return part.api.pointer(input, on: part.key)
    },
    onFocus: { part, input in if !input.isFocused { part.api.commitKeys() } },
    onAction: { part, action in part.api.action(action, on: part.key) },
    bind: { part in { part.api.handleLeft(part.key) } })
  init() {}
}

/// Panels that split a group, with handles between them: drag one, move it with the arrows, Home and End,
/// or collapse a panel with Enter or a double-click. Lay the parts out with `api.frames`, and tell it the
/// space panels share with `api.setSpace`.
@MainActor public let resizable = definePrimitive(
  name: "resizable",
  state: { (_: ResizableOptions) in ResizableState() },
  sync: { (options: ResizableOptions, state: inout ResizableState) in state.sync(options) },
  api: ResizableApi.init, slots: ResizableSlots())

extension ChangeReason { public static let handleReset: Self = "handle-reset" }
