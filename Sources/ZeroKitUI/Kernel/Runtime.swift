// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/kernel.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with a UIHost in place of the DOM.

import CoreGraphics
import Foundation

/// Runs components: holds the tree on screen, sends input to its parts, and keeps focus, pointer
/// capture, hover, layers and time. Knows nothing of drawing or the platform. An adapter calls
/// `commit` after each render, passes input in, and calls `advance` each frame.
@MainActor public final class UIRuntime: UIHost {
  public private(set) var now: Double
  public var layoutDirection: LayoutDirection = .leftToRight
  public var reducesMotion = false
  public var viewport: CGRect
  public let layers = LayerStack()

  public private(set) var tree = ComponentTree()
  public private(set) var focused: PartRef?
  public private(set) var lastInput: ChangeSource = .programmatic
  /// The parts under the pointer, innermost first.
  public private(set) var hovered: [PartRef] = []
  /// The part being pressed, while the pointer or Space is down on it.
  public private(set) var pressed: PartRef?
  public private(set) var captured: PartRef?
  /// Whether focus should show a ring: it does unless a pointer put it there.
  public private(set) var showsFocus = false

  // What the platform does for the runtime.
  public var onInvalidate: @MainActor () -> Void = {}
  public var onAnnounce: @MainActor (String, AnnouncementPriority) -> Void = { _, _ in }
  public var onReveal: @MainActor (PartRef) -> Void = { _ in }
  public var focusIsElsewhere: @MainActor () -> Bool = { false }
  public var onFocusChange: @MainActor (PartRef?) -> Void = { _ in }

  /// Where the pointer last was, for a cancel no pointer event brought.
  private var pointerLocation: CGPoint = .zero
  private var timers: [(id: Int, due: Double, body: Cleanup)] = []
  private var frames: [(id: Int, body: @MainActor (Double) -> Bool)] = []
  private var observers: [(id: Int, observer: HostObserver)] = []
  private var nextID = 0

  public init(viewport: CGRect = CGRect(x: 0, y: 0, width: 800, height: 600), now: Double = 0) {
    self.viewport = viewport
    self.now = now
  }

  // MARK: Rendering

  public private(set) var boundReading: Int?
  private var boundReadings = 0

  /// Starts a render, which `commit` ends. Until then a control whose values are bound reads them once, where it
  /// otherwise reads them each time one of its parts, its state or its api is asked for: a list of 500 rows asks
  /// a thousand times a frame.
  ///
  /// It reads them again after a state changes or the kernel tells an owner of a change. A value the owner changes
  /// itself while it draws, after the control was first asked for, is read at the next render: change it before.
  /// A host that never calls this reads every time.
  public func beginRender() {
    boundReadings += 1
    boundReading = boundReadings
  }

  public func boundValuesChanged() {
    if boundReading != nil { beginRender() }
  }

  /// Takes the parts a render produced. New parts bind and parts that left unbind; a part that had
  /// focus is still `focused` while it unbinds, so focus can be moved on from it.
  public func commit(_ roots: [ComponentNode]) {
    boundReading = nil
    let old = tree
    tree = ComponentTree(roots: roots, expecting: old.ordered.count)
    for (index, node) in tree.ordered.enumerated() {
      node.part.frame = node.frame
      node.part.order = index
    }
    // A drag whose part left ends, or the behavior behind it would wait for an up that never comes.
    if let captured, tree[captured] == nil {
      self.captured = nil
      _ = old[captured]?.part.pointer(PointerInput(.cancel, at: pointerLocation, time: now))
    }
    // Every part on screen was just given its place, so one that isn't at its own has left.
    for node in old.ordered where !tree.ordered.indices.contains(node.part.order) || tree.ordered[node.part.order].part !== node.part {
      node.part.unbind()
    }
    for node in tree.ordered { node.part.bind() }
    if let pressed, tree[pressed] == nil { self.pressed = nil }
    hovered.removeAll { tree[$0] == nil }
    if let focused, tree[focused] == nil {
      self.focused = nil
      focusMoved()
    }
  }

  // MARK: Time

  public var needsFrames: Bool { !frames.isEmpty }
  /// When the next timer is due, so an idle host can sleep until then.
  public var nextTimer: Double? { timers.map(\.due).min() }

  /// Runs due timers in order, then frame callbacks. Returns whether another frame is wanted.
  @discardableResult public func advance(by dt: Double) -> Bool {
    // A render that never committed doesn't leave input reading old values.
    boundReading = nil
    let end = now + max(0, dt)
    while let index = timers.indices.filter({ timers[$0].due <= end }).min(by: { timers[$0].due < timers[$1].due }) {
      let timer = timers.remove(at: index)
      now = max(now, timer.due)
      timer.body()
    }
    now = end
    // One that a callback before it stopped this time round isn't called: what stopped it may be gone.
    for frame in frames where frames.contains(where: { $0.id == frame.id }) && !frame.body(dt) {
      frames.removeAll { $0.id == frame.id }
    }
    return needsFrames
  }

  public func after(_ seconds: Double, _ body: @escaping Cleanup) -> Cleanup {
    nextID += 1
    let id = nextID
    timers.append((id, now + max(0, seconds), body))
    onInvalidate()
    return { [weak self] in self?.timers.removeAll { $0.id == id } }
  }

  public func onFrame(_ body: @escaping @MainActor (Double) -> Bool) -> Cleanup {
    nextID += 1
    let id = nextID
    frames.append((id, body))
    onInvalidate()
    return { [weak self] in self?.frames.removeAll { $0.id == id } }
  }

  // MARK: Host

  public var hasFocusElsewhere: Bool { focused == nil && focusIsElsewhere() }
  public func part(_ ref: PartRef) -> AnyPart? { tree[ref]?.part }
  public func isInside(_ ref: PartRef, _ ancestor: PartRef) -> Bool { tree.isInside(ref, ancestor) }
  public func reveal(_ ref: PartRef) {
    for entry in observers { entry.observer.reveal(ref) }
    onReveal(ref)
  }
  public func invalidate() {
    // Every primitive's state change comes through here.
    boundValuesChanged()
    onInvalidate()
  }
  public func announce(_ message: String, priority: AnnouncementPriority) { onAnnounce(message, priority) }

  public func tabStops(in container: PartRef?) -> [PartRef] {
    tree.ordered.filter { node in
      node.part.focusPolicy == .tabStop && container.map { tree.isInside(node.ref, $0) } ?? true
    }.map(\.ref)
  }

  /// Whether a modal layer leaves a part, given the path out from it, open to use.
  private func isInScope(_ path: [PartRef]) -> Bool {
    layers.scope.map { $0.contains(where: path.contains) } ?? true
  }

  @discardableResult public func focus(_ ref: PartRef?) -> Bool {
    focus(ref, source: lastInput)
  }

  @discardableResult private func focus(_ ref: PartRef?, source: ChangeSource) -> Bool {
    if let ref {
      guard let part = part(ref), part.focusPolicy != .none else { return false }
      guard isInScope(tree.path(from: ref)) else { return false }
    }
    showsFocus = source != .mouse && source != .touch && source != .pen
    guard focused != ref else { return ref != nil }
    let old = focused
    focused = ref
    if let old { part(old)?.focusChanged(FocusInput(isFocused: false, other: ref, source: source)) }
    // The part losing focus may have sent it elsewhere.
    guard focused == ref else { return false }
    if let ref { part(ref)?.focusChanged(FocusInput(isFocused: true, other: old, source: source)) }
    focusMoved()
    invalidate()
    return true
  }

  private func focusMoved() {
    onFocusChange(focused)
    for entry in observers { entry.observer.focus(focused) }
  }

  public func observe(_ observer: HostObserver) -> Cleanup {
    nextID += 1
    let id = nextID
    observers.append((id, observer))
    return { [weak self] in self?.observers.removeAll { $0.id == id } }
  }

  /// The window became key, or stopped being it.
  public func windowChanged(isKey: Bool) {
    if !isKey { cancelInput() }
    for entry in observers { entry.observer.window(isKey) }
  }

  // MARK: Input

  /// Returns whether a part or layer took the event.
  @discardableResult public func pointer(_ input: PointerInput) -> Bool {
    let taken = route(input)
    for entry in observers { entry.observer.pointer(input) }
    return taken
  }

  private func route(_ input: PointerInput) -> Bool {
    let event = InputEvent.pointer(input)
    if input.phase != .cancel { pointerLocation = input.location }
    if let captured {
      switch input.phase {
      case .enter, .leave: return true
      case .up, .cancel: self.captured = nil
      case .down, .move: break
      }
      let taken = part(captured)?.pointer(input) ?? false
      if input.phase == .up { hover(input) }
      invalidate()
      return taken || input.phase != .down
    }
    switch input.phase {
    case .enter, .move, .leave:
      let path = hover(input)
      guard input.phase == .move else { return !path.isEmpty }
      for ref in path where part(ref)?.pointer(input) == true { return true }
      return false
    case .down:
      lastInput = event.source
      let path = hover(input)
      if layers.press(event, target: path.first, host: self) { return true }
      // One that's pressed but takes no focus, like a field's clear button, leaves focus where it is.
      let onto = path.prefix { part($0).map { !$0.hasPress || $0.focusPolicy != .none } ?? true }
        .first { part($0)?.focusPolicy != FocusPolicy.none }
      if let onto { focus(onto, source: event.source) } else if path.isEmpty { focus(nil, source: event.source) }
      for ref in path {
        guard let part = part(ref) else { continue }
        if part.pointer(input) {
          captured = ref
          invalidate()
          return true
        }
        if part.hasPress, input.button == 0 {
          pressed = ref
          invalidate()
          return true
        }
      }
      return onto != nil
    case .up:
      let path = hover(input)
      guard let ref = pressed else {
        for ref in path where part(ref)?.pointer(input) == true { return true }
        return false
      }
      pressed = nil
      invalidate()
      if path.contains(ref) { part(ref)?.press(event) }
      return true
    case .cancel:
      pressed = nil
      invalidate()
      return false
    }
  }

  @discardableResult private func hover(_ input: PointerInput) -> [PartRef] {
    var path: [PartRef] = []
    if input.phase != .leave, let hit = tree.hit(input.location, where: { $0.part.isBound }) {
      path = tree.path(from: hit.ref)
      if !isInScope(path) { path = [] }
    }
    guard path != hovered else { return path }
    let old = hovered
    hovered = path
    var crossing = input
    crossing.phase = .leave
    for ref in old where !path.contains(ref) { _ = part(ref)?.pointer(crossing) }
    crossing.phase = .enter
    for ref in path.reversed() where !old.contains(ref) { _ = part(ref)?.pointer(crossing) }
    invalidate()
    return path
  }

  @discardableResult public func key(_ input: KeyPress) -> Bool {
    lastInput = .keyboard
    let event = InputEvent.key(input)
    if let captured, input.key == .escape {
      self.captured = nil
      _ = part(captured)?.pointer(PointerInput(.cancel, at: pointerLocation, time: input.time))
      invalidate()
      return true
    }
    let path = focused.map(tree.path(from:)) ?? layers.modal.map(tree.path(from:)) ?? []
    for ref in path {
      guard let part = part(ref) else { continue }
      if part.key(input) { return true }
      let isActivation = input.key == .enter || input.key == .space
      if isActivation, input.modifiers.isEmpty, ref == focused, part.hasPress {
        if !input.isRepeat { part.press(event) }
        return true
      }
    }
    if input.key == .escape { return layers.escape(event) }
    if input.key == .tab, input.modifiers.subtracting(.shift).isEmpty {
      return moveTab(backward: input.modifiers.contains(.shift))
    }
    return false
  }

  /// Moves focus to the next Tab stop, staying in the modal layer when there is one. Past the last
  /// stop it wraps.
  @discardableResult public func moveTab(backward: Bool) -> Bool {
    lastInput = .keyboard
    let stops = tabStops(in: nil).filter { isInScope(tree.path(from: $0)) }
    guard !stops.isEmpty else { return false }
    if let focused, let index = stops.firstIndex(of: focused) {
      return focus(stops[(index + (backward ? stops.count - 1 : 1)) % stops.count])
    }
    // From a part that isn't a stop, go on from its place in the tree.
    if let order = focused.flatMap(part)?.order {
      let next = backward ? stops.last { part($0)!.order < order } : stops.first { part($0)!.order > order }
      if let next { return focus(next) }
    }
    return focus(backward ? stops.last : stops.first)
  }

  @discardableResult public func scroll(_ input: ScrollInput) -> Bool {
    guard let hit = tree.hit(input.location) else { return false }
    let path = tree.path(from: hit.ref)
    guard isInScope(path) else { return true }
    for ref in path where part(ref)?.scroll(input) == true { return true }
    return false
  }

  /// What assistive technology asks. A press moves focus to the part first, as a click does. A menu
  /// may belong to a part around the one it's asked of, like a row's, as with a secondary press.
  @discardableResult public func accessibility(_ action: AccessibilityAction, on ref: PartRef) -> Bool {
    guard isInScope(tree.path(from: ref)) else { return false }
    lastInput = .virtual
    if action == .press { focus(ref) }
    let path = action == .showMenu ? tree.path(from: ref) : [ref]
    return path.contains { part($0)?.action(action) == true }
  }

  /// The window lost its key state: ends the drag or press under way.
  public func cancelInput() {
    if let captured {
      self.captured = nil
      _ = part(captured)?.pointer(PointerInput(.cancel, at: pointerLocation, time: now))
    }
    pressed = nil
    invalidate()
  }
}
