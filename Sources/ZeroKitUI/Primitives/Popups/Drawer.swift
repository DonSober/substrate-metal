// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/drawer/{drawer,drawer-api}.ts and foundation/popups/sheet{,-axis,-pointer}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. A dialog with a sheet that rests on snap points and follows
// the pointer. No `modalAbove`, outlets, pushing back a sheet beneath, or handing a drag on scrolled
// content over to the sheet.

import CoreGraphics
import Foundation

/// The edge a drawer comes from. `start` and `end` follow the writing direction.
public enum SheetSide: Sendable, Hashable {
  case bottom, top, left, right, start, end
  public var isVertical: Bool { self == .bottom || self == .top }
}

/// How a drawer presents. Read by `drawer` alone.
public struct SheetOptions {
  public var side = SheetSide.bottom
  /// Where it can rest. None can be larger than the drawer, whose size `layout` is given.
  public var snapPoints: [SnapPoint] = [.content]
  /// The snap point it rests on.
  public var snapPoint = Control<SnapPoint?>(initial: nil)
  /// The one it opens at, the first of `snapPoints` when nil. It opens there again each time.
  public var defaultSnapPoint: SnapPoint?
  public init(_ configure: (inout SheetOptions) -> Void = { _ in }) { configure(&self) }
}

public struct SheetState: Equatable {
  public internal(set) var snapPoint: SnapPoint?
  /// How many points of the drawer show.
  public internal(set) var extent: CGFloat = 0
  public internal(set) var isDragging = false
  /// The edge it comes from, with `start` and `end` resolved.
  public internal(set) var side = SheetSide.bottom
}

/// A drawer's options are a dialog's, plus `sheet`.
public typealias DrawerOptions = DialogOptions

@MainActor public final class DrawerApi: PopupApi {
  /// Past the largest snap point it gives this far at most, like a system sheet.
  private static let band: CGFloat = 24

  /// The dialog underneath, for `confirm` and Close parts that run actions.
  public let dialog: DialogApi
  public var popup: Popup { dialog.popup }
  private let context: PrimitiveContext<DialogOptions, DialogState>
  private var resolved: [SnapPoint.Resolved] = []
  /// Where it's heading.
  private var goal: CGFloat?
  private var motion: Cleanup?
  private let drag = Drag()
  private var tracker = VelocityTracker()

  init(_ context: PrimitiveContext<DialogOptions, DialogState>) {
    self.context = context
    dialog = DialogApi(context, isAlert: false)
    // It stays mounted until the spring brings it to the edge, which says so.
    dialog.popup.rules.exitDuration = 1
    context.onDestroy(context.store.subscribe { [weak self] in self?.changed($0, $1) })
    context.onOptions { [weak self] _ in self?.follow() }
    context.onDestroy { [weak self] in
      self?.motion?()
      self?.drag.stop()
    }
    if context.state.popup.open { opened() }
  }

  private var state: DialogState { context.state }
  private var options: SheetOptions { context.options.sheet }

  // MARK: For callers

  /// The snap point it rests on or is moving to.
  public var snapPoint: SnapPoint? { state.sheet.snapPoint }
  /// Whether it's at its largest snap point.
  public var isExpanded: Bool { resolved.count > 0 && snapIndex == resolved.count - 1 }
  public var isDragging: Bool { state.sheet.isDragging }
  /// How far it has risen, from 0 to 1 at its smallest snap point, for a backdrop to dim by.
  public var progress: CGFloat {
    guard let smallest = resolved.first?.extent, smallest > 0 else { return 0 }
    return min(1, max(0, state.sheet.extent / smallest))
  }

  /// Moves it to a snap point. While closed, it opens there next.
  @discardableResult public func setSnapPoint(_ point: SnapPoint, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    context.change(\.sheet.snapPoint, \.sheet.snapPoint, to: point, reason: reason, event: event)
  }

  /// Where to draw the content this frame. Give it the drawer's full size and the area it slides into,
  /// each frame it's present. A bottom or top drawer takes the area's width, the others its height.
  public func layout(size: CGSize, in bounds: CGRect) -> CGRect {
    let side = resolvedSide
    let length = side.isVertical ? size.height : size.width
    resolved = SnapPoint.resolve(options.snapPoints, container: side.isVertical ? bounds.height : bounds.width, content: length)
    if state.sheet.side != side { context.store.update { $0.sheet.side = side } }
    follow()
    let extent = state.sheet.extent
    switch side {
    case .top: return CGRect(x: bounds.minX, y: bounds.minY - length + extent, width: bounds.width, height: length)
    case .left: return CGRect(x: bounds.minX - length + extent, y: bounds.minY, width: length, height: bounds.height)
    case .right: return CGRect(x: bounds.maxX - extent, y: bounds.minY, width: length, height: bounds.height)
    default: return CGRect(x: bounds.minX, y: bounds.maxY - extent, width: bounds.width, height: length)
    }
  }

  // MARK: Following the state

  private var resolvedSide: SheetSide {
    let isReversed = context.host.layoutDirection == .rightToLeft
    return switch options.side {
    case .start: isReversed ? .right : .left
    case .end: isReversed ? .left : .right
    default: options.side
    }
  }
  private var snapIndex: Int? { state.sheet.snapPoint.flatMap { $0.index(in: resolved) } }
  private var target: CGFloat {
    guard state.popup.open else { return 0 }
    return (snapIndex.map { resolved[$0] } ?? resolved.first)?.extent ?? 0
  }

  private func opened() {
    let start = options.snapPoint.isControlled ? options.snapPoint.value ?? nil : state.sheet.snapPoint
    let point = start ?? options.defaultSnapPoint ?? options.snapPoints.first ?? .content
    context.store.update { $0.sheet.snapPoint = point }
    goal = nil
  }

  private func changed(_ old: DialogState, _ new: DialogState) {
    if old.popup.open != new.popup.open {
      if new.popup.open { opened() } else { drag.stop() }
      follow()
    } else if old.sheet.snapPoint != new.sheet.snapPoint {
      follow()
    }
    if old.popup.isMounted, !new.popup.isMounted {
      motion?()
      motion = nil
      goal = nil
      context.store.update {
        $0.sheet.extent = 0
        $0.sheet.isDragging = false
        if !context.options.sheet.snapPoint.isControlled { $0.sheet.snapPoint = nil }
      }
    }
  }

  private func follow(velocity: CGFloat = 0) {
    guard state.popup.isMounted, !drag.isDragging, !resolved.isEmpty, target != goal else { return }
    let end = target
    goal = end
    settle(to: end, velocity: velocity)
  }

  private func settle(to end: CGFloat, velocity: CGFloat) {
    motion?()
    motion = nil
    let start = state.sheet.extent
    func arrive() {
      context.store.update { $0.sheet.extent = end }
      if !state.popup.open { popup.animationFinished() }
    }
    guard !context.host.reducesMotion, start != end || velocity != 0 else { return arrive() }
    let spring = GestureSpring(response: 0.34, dampingRatio: velocity == 0 ? 1 : 0.88,
                               displacement: start - end, velocity: velocity)
    let duration = spring.settleTime()
    var time = 0.0
    motion = context.host.onFrame { [weak self] dt in
      guard let self else { return false }
      time += dt
      guard time < duration else {
        motion = nil
        arrive()
        return false
      }
      context.store.update { $0.sheet.extent = max(0, end + spring.position(at: time)) }
      return true
    }
  }

  // MARK: Dragging

  /// How far a point is along the way out from the edge.
  private func outward(_ movement: CGVector) -> CGFloat {
    switch state.sheet.side {
    case .top: movement.dy
    case .left: movement.dx
    case .right: -movement.dx
    default: -movement.dy
    }
  }

  func pointer(_ input: PointerInput, tap: (() -> Void)? = nil) -> Bool {
    drag.pointer(input) {
      guard state.popup.open else { return nil }
      var start: CGFloat = 0
      return DragGesture(
        threshold: 4,
        onStart: { [unowned self] _ in
          motion?()
          motion = nil
          start = state.sheet.extent
          tracker.reset()
          context.store.update { $0.sheet.isDragging = true }
          return true
        },
        onMove: { [unowned self] sample in
          let raw = start + outward(sample.translation)
          tracker.add(raw, at: context.host.now)
          context.store.update { $0.sheet.extent = shown(raw) }
        },
        onEnd: { [unowned self] _, isCanceled in release(isCanceled: isCanceled) },
        onTap: { _ in tap?() })
    }
  }

  /// Where a drag to `raw` shows: it resists past the largest snap point, and past the smallest when
  /// it can't be dismissed.
  private func shown(_ raw: CGFloat) -> CGFloat {
    guard let smallest = resolved.first?.extent, let largest = resolved.last?.extent else { return max(0, raw) }
    if raw > largest { return largest + GestureMath.rubberBand(raw - largest, dimension: Self.band, coefficient: 1.9) }
    if raw < smallest, !popup.options.isDismissible {
      return smallest - GestureMath.rubberBand(smallest - raw, dimension: Self.band, coefficient: 1.9)
    }
    return max(0, raw)
  }

  private func release(isCanceled: Bool) {
    let velocity = isCanceled ? 0 : tracker.velocity(at: context.host.now)
    context.store.update { $0.sheet.isDragging = false }
    goal = nil
    if !isCanceled {
      let extent = state.sheet.extent
      let candidates = [0] + resolved.map(\.extent)
      // Held back by the band, a drag past the smallest still counts as far as the pointer went.
      let index = GestureMath.snapTarget(extent: extent, velocity: velocity, candidates: candidates)
      if index == 0 {
        // Refused, like a drawer that isn't dismissible, it springs back.
        popup.close(PopupCloseRequest(reason: .swipe))
      } else if let index, index - 1 != snapIndex {
        setSnapPoint(resolved[index - 1].point, reason: .swipe)
      }
    }
    follow(velocity: velocity)
  }

  // MARK: The handle

  /// A press goes to the next larger snap point, then round to the smallest.
  func cycle(_ event: InputEvent?) {
    guard !resolved.isEmpty else { return }
    setSnapPoint(resolved[((snapIndex ?? -1) + 1) % resolved.count].point, reason: .triggerPress, event: event)
  }

  func handleKey(_ input: KeyPress) -> Bool {
    let grows: Key, shrinks: Key
    switch state.sheet.side {
    case .top: (grows, shrinks) = (.down, .up)
    case .left: (grows, shrinks) = (.right, .left)
    case .right: (grows, shrinks) = (.left, .right)
    default: (grows, shrinks) = (.up, .down)
    }
    let index = snapIndex ?? 0
    let next: Int
    switch input.key {
    case grows: next = index + 1
    case shrinks: next = index - 1
    case .home: next = 0
    case .end: next = resolved.count - 1
    default: return false
    }
    if resolved.indices.contains(next) { setSnapPoint(resolved[next].point, reason: .listNavigation, event: .key(input)) }
    return true
  }
}

@MainActor public struct DrawerSlots {
  public typealias Slots = PopupSlots<DialogState, DrawerApi>
  public let trigger: Slot<DialogState, DrawerApi, PopupTriggerProps> = Slots.trigger()
  public let backdrop = Slots.backdrop()
  /// Draw it at `api.layout(size:in:)`. A drag on it, outside its controls, moves the drawer.
  public let content: Slot<DialogState, DrawerApi, Void> = {
    var slot = Slots.content()
    let pointer = slot.onPointer
    slot.onPointer = { part, input in
      _ = pointer?(part, input)
      return part.api.pointer(input)
    }
    // The spring is its motion.
    slot.transition = nil
    return slot
  }()
  /// The grabber. A press cycles the snap points, and arrows along the drawer step through them.
  public let handle = Slot<DialogState, DrawerApi, Void>(
    "handle", role: { _ in .button }, focus: { _ in .tabStop },
    semantics: { part in Semantics { $0.label = "Resize drawer" } },
    press: { part, event in part.api.cycle(event) },
    onKey: { $0.api.handleKey($1) },
    onPointer: { part, input in
      let api = part.api
      return api.pointer(input) { api.cycle(.pointer(input)) }
    })
  public let title = Slots.title()
  public let description = Slots.description()
  /// Several can close it, told apart by key.
  public let close = Slot<DialogState, DrawerApi, DialogCloseProps>(
    "close", role: { _ in .button }, focus: { _ in .tabStop },
    semantics: { part in
      Semantics {
        $0.label = part.props.label
        $0.isDisabled = part.state.pending != nil
        $0.isBusy = part.state.pending == part.key
      }
    },
    press: { part, event in part.api.dialog.pressClose(part.key, part.props, event) })
}

/// A dialog that slides in from an edge, rests on snap points and can be swiped away.
@MainActor public let drawer = definePrimitive(
  name: "drawer",
  state: { DialogState(popup: PopupState($0.popup, kind: .dialog)) },
  sync: { (options: DrawerOptions, state: inout DialogState) in
    state.popup.sync(options.popup, kind: .dialog)
    options.sheet.snapPoint.sync(&state.sheet.snapPoint)
  },
  api: DrawerApi.init, slots: DrawerSlots())
