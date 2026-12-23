// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/scroll-area/{scroll-area,scroll-area-model,scroll-area-view,scroll-area-pointer}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. There's no native scroller, so it keeps the offset itself, scrolls
// for the wheel and the keys, and brings a part that takes focus into view. The page says how big the content is.

import CoreGraphics
import Foundation

/// When the scrollbars show.
public enum ScrollAreaType: Sendable, Hashable {
  /// Whenever the content overflows.
  case auto
  /// Even when it doesn't.
  case always
  /// While scrolling.
  case scroll
  /// While scrolling, and while the pointer is over the scroll area.
  case hover
}

public struct ScrollAreaOptions {
  public var type = ScrollAreaType.hover
  /// How long scrollbars stay after they stop being needed, with `scroll` and `hover`, in seconds.
  public var hideDelay = 0.6
  /// Keeps the end in view while the content grows, like a chat or a log: it starts at the bottom and
  /// stays there. Scrolling up lets go, and scrolling back to the bottom sticks again.
  public var stickToEnd = false
  /// How long a scrollbar takes to fade in and out, as `look.presence`. At 0 it comes and goes.
  public var fade = Presence.Durations()
  /// Names the viewport, which VoiceOver then finds as a region.
  public var label: String?
  /// Names the scroll-to-end button.
  public var endLabel = "Scroll to end"
  public init(_ configure: (inout ScrollAreaOptions) -> Void = { _ in }) { configure(&self) }
}

public struct ScrollAreaState: Equatable {
  /// How far the content has scrolled from its start edges: the top, and the left, or the right when
  /// the layout runs right to left.
  public internal(set) var offset = CGPoint.zero
  public internal(set) var viewport = CGSize.zero
  public internal(set) var content = CGSize.zero
  /// A mouse or pen is over the scroll area.
  public internal(set) var isHovered = false
  public internal(set) var isScrollingX = false
  public internal(set) var isScrollingY = false
  /// The axis whose thumb is being dragged.
  public internal(set) var dragging: Axis?
  /// Whether it follows the end as the content grows.
  public internal(set) var isSticking = false
  var barX = Presence.Phase.hidden
  var barY = Presence.Phase.hidden
  var type = ScrollAreaType.hover
  var stickToEnd = false
  var fade = Presence.Durations()
  var label: String?
  var endLabel = ""
  /// The content holds something Tab reaches, so the viewport needn't be a stop itself.
  var hasTabStops = false

  /// The key of an axis's `scrollbar` and `thumb`.
  public static func key(_ axis: Axis) -> String { axis == .horizontal ? "horizontal" : "vertical" }
  static func axis(_ key: String) -> Axis { key == "horizontal" ? .horizontal : .vertical }

  public func maxOffset(_ axis: Axis) -> CGFloat {
    axis == .horizontal ? max(0, content.width - viewport.width) : max(0, content.height - viewport.height)
  }
  /// Within a point counts, since sizes are often fractions.
  public func overflows(_ axis: Axis) -> Bool { maxOffset(axis) >= 1 }
  /// The axis its start and end refer to: the vertical one, unless only the horizontal one overflows.
  public var mainAxis: Axis { overflows(.horizontal) && !overflows(.vertical) ? .horizontal : .vertical }
  public var isAtStart: Bool { position(mainAxis) < 1 }
  public var isAtEnd: Bool { maxOffset(mainAxis) - position(mainAxis) < 1 }
  public func position(_ axis: Axis) -> CGFloat { axis == .horizontal ? offset.x : offset.y }
  func length(_ axis: Axis) -> CGFloat { axis == .horizontal ? viewport.width : viewport.height }
  func phase(_ axis: Axis) -> Presence.Phase { axis == .horizontal ? barX : barY }
}

/// The sizes and offsets of a thumb along its track, apart from anything on screen.
enum ScrollThumb {
  static let minimum: CGFloat = 16

  static func geometry(position: CGFloat, viewport: CGFloat, content: CGFloat, track: CGFloat)
    -> (size: CGFloat, offset: CGFloat) {
    guard track > 0, content > 0 else { return (0, 0) }
    let size = min(track, max(minimum, track * viewport / content))
    let end = max(0, content - viewport)
    return (size, end > 0 ? (track - size) * min(max(position, 0), end) / end : 0)
  }
}

@MainActor public final class ScrollAreaApi {
  private let context: PrimitiveContext<ScrollAreaOptions, ScrollAreaState>
  /// Where the content and the viewport were as last rendered, which part frames are measured against.
  private var rendered: (box: CGRect, content: CGRect)?
  private var bars: [Axis: Presence] = [:]
  private var hiding: [Axis: Cleanup] = [:]
  private var scrollEnds: [Axis: Cleanup] = [:]
  private var easing: Cleanup?
  private var thumbDrag: (axis: Axis, from: CGFloat, start: CGFloat, track: CGFloat)?
  private var paging: (axis: Axis, direction: CGFloat, point: CGFloat, track: CGRect)?
  private var pager: Repeat?

  /// How far an arrow scrolls, and how much of the viewport a page is.
  private static let line: CGFloat = 40
  private static let page: CGFloat = 0.875
  /// Room left around a part brought into view, for its focus ring.
  private static let margin: CGFloat = 4

  init(_ context: PrimitiveContext<ScrollAreaOptions, ScrollAreaState>) {
    self.context = context
    var drawn = (context.state.type, context.state.stickToEnd)
    context.onDestroy(context.store.subscribe { [weak self] _, new in
      guard drawn != (new.type, new.stickToEnd) else { return }
      drawn = (new.type, new.stickToEnd)
      self?.showBars()
    })
    context.onDestroy { [weak self] in self?.stop() }
  }

  private var state: ScrollAreaState { context.state }
  private var isRightToLeft: Bool { context.host.layoutDirection == .rightToLeft }

  // MARK: Layout

  /// Call once a frame, before rendering the viewport: `box` is where the viewport is and `content`
  /// how big what's in it is. Returns the frame to render the content at, scrolled.
  public func layout(in box: CGRect, content: CGSize) -> CGRect {
    var next = state
    next.viewport = box.size
    next.content = content
    if next.stickToEnd, next.isSticking, next.dragging == nil, easing == nil { next.offset.y = next.maxOffset(.vertical) }
    next.offset = clamped(next.offset, in: next)
    let viewport = context.ref("viewport")
    next.hasTabStops = context.host.tabStops(in: viewport).contains { $0 != viewport }
    let resized = next.viewport != state.viewport || next.content != state.content
    context.store.update { $0 = next }
    if resized || bars.isEmpty { showBars() }
    let x = isRightToLeft ? box.maxX - content.width + next.offset.x : box.minX - next.offset.x
    let frame = CGRect(x: x, y: box.minY - next.offset.y, width: content.width, height: content.height)
    rendered = (box, frame)
    return frame
  }

  /// A scrollbar's track along an edge of `box`, stopping short of the corner while both show.
  public func track(_ axis: Axis, in box: CGRect, thickness: CGFloat) -> CGRect {
    let corner = state.overflows(.horizontal) && state.overflows(.vertical) ? thickness : 0
    switch axis {
    case .vertical:
      return CGRect(x: isRightToLeft ? box.minX : box.maxX - thickness, y: box.minY, width: thickness, height: box.height - corner)
    case .horizontal:
      return CGRect(x: isRightToLeft ? box.minX + corner : box.minX, y: box.maxY - thickness,
                    width: box.width - corner, height: thickness)
    }
  }

  /// Where a thumb sits on its track now.
  public func thumb(_ axis: Axis, in track: CGRect) -> CGRect {
    let length = axis == .horizontal ? track.width : track.height
    let thumb = geometry(axis, track: length)
    switch axis {
    case .vertical: return CGRect(x: track.minX, y: track.minY + thumb.offset, width: track.width, height: thumb.size)
    case .horizontal:
      let x = isRightToLeft ? track.maxX - thumb.offset - thumb.size : track.minX + thumb.offset
      return CGRect(x: x, y: track.minY, width: thumb.size, height: track.height)
    }
  }

  private func geometry(_ axis: Axis, track: CGFloat) -> (size: CGFloat, offset: CGFloat) {
    ScrollThumb.geometry(position: state.position(axis), viewport: state.length(axis),
                         content: axis == .horizontal ? state.content.width : state.content.height, track: track)
  }

  // MARK: Scrolling

  /// Scrolls to an offset from the start edges.
  public func scroll(to offset: CGPoint, animated: Bool = false) {
    stopEasing()
    guard animated, !context.host.reducesMotion else {
      move(to: offset)
      return
    }
    ease(to: { _ in offset })
  }

  public func scrollToStart(animated: Bool = false) {
    var target = state.offset
    if state.mainAxis == .horizontal { target.x = 0 } else { target.y = 0 }
    scroll(to: target, animated: animated)
  }

  /// Scrolls to the end, and with `stickToEnd` sticks to it again.
  public func scrollToEnd(animated: Bool = false) {
    stopEasing()
    let axis = state.mainAxis
    if state.stickToEnd, axis == .vertical { context.store.update { $0.isSticking = true } }
    // Read as it goes, since the content may still be growing.
    let end: (ScrollAreaState) -> CGPoint = { state in
      axis == .horizontal ? CGPoint(x: state.maxOffset(.horizontal), y: state.offset.y)
        : CGPoint(x: state.offset.x, y: state.maxOffset(.vertical))
    }
    guard animated, !context.host.reducesMotion else {
      move(to: end(state))
      return
    }
    ease(to: end)
  }

  /// Scrolls as little as it takes to show a part inside the content. Returns false for one that
  /// isn't in it. Keyboard focus and `host.reveal` do this by themselves.
  @discardableResult public func reveal(_ ref: PartRef) -> Bool {
    let viewport = context.ref("viewport")
    guard ref != viewport, context.host.isInside(ref, viewport), let frame = context.host.frame(of: ref),
          let rendered else { return false }
    // Measured in the content, so scrolling since that frame doesn't count twice.
    let x = isRightToLeft ? rendered.content.maxX - frame.maxX : frame.minX - rendered.content.minX
    let y = frame.minY - rendered.content.minY
    func shown(_ position: CGFloat, start: CGFloat, size: CGFloat, length: CGFloat) -> CGFloat {
      let low = start - Self.margin, high = start + size + Self.margin
      if low < position { return low }
      if high > position + length { return min(low, high - length) }
      return position
    }
    stopEasing()
    move(to: CGPoint(x: shown(state.offset.x, start: x, size: frame.width, length: state.viewport.width),
                     y: shown(state.offset.y, start: y, size: frame.height, length: state.viewport.height)))
    return true
  }

  private func clamped(_ offset: CGPoint, in state: ScrollAreaState) -> CGPoint {
    CGPoint(x: min(max(offset.x, 0), state.maxOffset(.horizontal)), y: min(max(offset.y, 0), state.maxOffset(.vertical)))
  }

  /// Every scroll but following the growing content goes through here. Returns whether it moved.
  @discardableResult private func move(to offset: CGPoint) -> Bool {
    let old = state.offset
    let next = clamped(offset, in: state)
    guard next != old else { return false }
    context.store.update { state in
      state.offset = next
      guard state.stickToEnd, next.y != old.y else { return }
      // Moving away from the end lets go, and reaching it follows again.
      let isAtEnd = state.maxOffset(.vertical) - next.y <= 1
      state.isSticking = state.isSticking ? isAtEnd || next.y > old.y : isAtEnd && next.y > old.y
    }
    if next.x != old.x { scrolled(.horizontal) }
    if next.y != old.y { scrolled(.vertical) }
    context.host.invalidate()
    return true
  }

  private func scrolled(_ axis: Axis) {
    let set: (Bool) -> Void = { [weak self] value in
      self?.context.store.update { state in
        if axis == .horizontal { state.isScrollingX = value } else { state.isScrollingY = value }
      }
      self?.showBars()
    }
    scrollEnds[axis]?()
    set(true)
    scrollEnds[axis] = context.host.after(0.15) { set(false) }
  }

  private func ease(to target: @escaping (ScrollAreaState) -> CGPoint) {
    easing = context.host.onFrame { [weak self] dt in
      guard let self else { return false }
      let to = clamped(target(state), in: state), from = state.offset
      let part = CGFloat(1 - pow(0.8, dt * 60))
      func step(_ from: CGFloat, _ to: CGFloat) -> CGFloat {
        abs(to - from) <= 1 ? to : from + (to - from) * part
      }
      let next = CGPoint(x: step(from.x, to.x), y: step(from.y, to.y))
      move(to: next)
      if next == to { easing = nil }
      return next != to
    }
  }

  private func stopEasing() {
    easing?()
    easing = nil
  }

  // MARK: Scrollbars

  private func bar(_ axis: Axis) -> Presence {
    if let bar = bars[axis] { return bar }
    let bar = Presence(host: context.host, durations: { [weak self] in self?.state.fade ?? .init() }) { [weak self] phase in
      self?.context.store.update { state in
        if axis == .horizontal { state.barX = phase } else { state.barY = phase }
      }
    }
    bars[axis] = bar
    return bar
  }

  /// Shows a scrollbar at once, and hides it after the delay once nothing asks for it.
  private func showBars() {
    for axis in [Axis.horizontal, .vertical] {
      let isScrolling = axis == .horizontal ? state.isScrollingX : state.isScrollingY
      let isWanted = state.type == .always || state.overflows(axis)
        && (state.type == .auto || state.dragging == axis || isScrolling || (state.type == .hover && state.isHovered))
      let bar = bar(axis)
      if isWanted {
        hiding[axis]?()
        hiding[axis] = nil
        bar.set(true)
      } else if bar.phase == .entering || bar.phase == .shown, hiding[axis] == nil {
        let delay = state.type == .scroll || state.type == .hover ? context.options.hideDelay : 0
        if delay > 0 {
          hiding[axis] = context.host.after(delay) { [weak self] in
            self?.hiding[axis] = nil
            self?.bars[axis]?.set(false)
          }
        } else {
          bar.set(false)
        }
      }
    }
  }

  // MARK: Input

  func hover(_ input: PointerInput) {
    guard input.kind != .touch, input.phase == .enter || input.phase == .leave else { return }
    context.store.update { $0.isHovered = input.phase == .enter }
    showBars()
  }

  /// A wheel or trackpad. Not taken at an edge, so what's around can scroll on.
  func wheel(_ input: ScrollInput) -> Bool {
    guard !input.modifiers.contains(.command), !input.modifiers.contains(.control) else { return false }
    let dx = isRightToLeft ? -input.delta.dx : input.delta.dx
    let target = CGPoint(x: state.offset.x + dx, y: state.offset.y + input.delta.dy)
    // Going up lets go at once, even where there's nowhere to go this frame.
    if input.delta.dy < 0, state.offset.y > 0 { context.store.update { $0.isSticking = false } }
    guard clamped(target, in: state) != state.offset else { return false }
    stopEasing()
    move(to: target)
    return true
  }

  func key(_ input: KeyPress) -> Bool {
    // A field inside keeps its caret keys.
    if let role = context.host.focused.flatMap(context.host.part)?.role,
       role == .textField || role == .searchField || role == .textArea { return false }
    let shift = input.modifiers == .shift
    guard input.modifiers.isEmpty || (shift && input.key == .space) else { return false }
    var target = state.offset
    let page = state.viewport.height * Self.page
    let left = isRightToLeft ? Self.line : -Self.line
    switch input.key {
    case .up: target.y -= Self.line
    case .down: target.y += Self.line
    case .left: target.x += left
    case .right: target.x -= left
    case .pageUp: target.y -= page
    case .pageDown: target.y += page
    case .space: target.y += shift ? -page : page
    case .home: if state.mainAxis == .horizontal { target.x = 0 } else { target.y = 0 }
    case .end:
      if state.mainAxis == .horizontal { target.x = state.maxOffset(.horizontal) } else { target.y = state.maxOffset(.vertical) }
    default: return false
    }
    guard clamped(target, in: state) != state.offset else { return false }
    stopEasing()
    move(to: target)
    return true
  }

  /// How far along a track a point is, from its start.
  private func along(_ axis: Axis, _ point: CGPoint, _ track: CGRect) -> CGFloat {
    axis == .vertical ? point.y - track.minY : isRightToLeft ? track.maxX - point.x : point.x - track.minX
  }

  private func scroll(_ axis: Axis, to position: CGFloat) {
    var target = state.offset
    if axis == .horizontal { target.x = position } else { target.y = position }
    move(to: target)
  }

  /// The thumb moves as far as the pointer does. Escape puts the content back.
  func thumbPointer(_ axis: Axis, _ input: PointerInput) -> Bool {
    switch input.phase {
    case .down:
      guard input.button == 0, let track = context.element("scrollbar", ScrollAreaState.key(axis))?.frame else { return false }
      drag(axis, from: along(axis, input.location, track), in: track)
    case .move:
      guard let drag = thumbDrag, drag.axis == axis,
            let track = context.element("scrollbar", ScrollAreaState.key(axis))?.frame else { return false }
      let travel = drag.track - geometry(axis, track: drag.track).size
      if travel > 0 { scroll(axis, to: drag.start + (along(axis, input.location, track) - drag.from) / travel * state.maxOffset(axis)) }
    case .up, .cancel:
      guard let drag = thumbDrag, drag.axis == axis else { return false }
      thumbDrag = nil
      if input.phase == .cancel { scroll(axis, to: drag.start) }
      context.store.update { $0.dragging = nil }
      showBars()
    case .enter, .leave: return false
    }
    return true
  }

  private func drag(_ axis: Axis, from: CGFloat, in track: CGRect) {
    stopEasing()
    thumbDrag = (axis, from, state.position(axis), axis == .horizontal ? track.width : track.height)
    context.store.update { $0.dragging = axis }
    showBars()
  }

  /// A press on the track pages toward the pointer, and keeps paging while it's held until the thumb
  /// gets there. With Option it jumps there and drags.
  func trackPointer(_ axis: Axis, _ input: PointerInput) -> Bool {
    // The thumb is inside its track, and has its own drag.
    if thumbDrag?.axis == axis { return thumbPointer(axis, input) }
    guard let track = context.element("scrollbar", ScrollAreaState.key(axis))?.frame else { return false }
    let point = along(axis, input.location, track)
    let length = axis == .horizontal ? track.width : track.height
    if input.phase == .down {
      guard input.button == 0, state.overflows(axis) else { return false }
      let thumb = geometry(axis, track: length)
      stopEasing()
      if input.modifiers.contains(.option) {
        let travel = length - thumb.size
        if travel > 0 { scroll(axis, to: (point - thumb.size / 2) / travel * state.maxOffset(axis)) }
        drag(axis, from: point, in: track)
        return true
      }
      let direction: CGFloat = point < thumb.offset ? -1 : point > thumb.offset + thumb.size ? 1 : 0
      guard direction != 0 else { return true }
      paging = (axis, direction, point, track)
      var options = Repeat.Options(onStep: { [weak self] _ in self?.turnPage() ?? false })
      options.onEnd = { [weak self] _ in self?.paging = nil }
      pager?.stop()
      pager = Repeat(host: context.host, options: options)
    } else if input.phase == .move {
      paging?.point = point
    }
    return pager?.pointer(input, in: track) ?? false
  }

  private func turnPage() -> Bool {
    guard let paging else { return false }
    let length = paging.axis == .horizontal ? paging.track.width : paging.track.height
    let thumb = geometry(paging.axis, track: length)
    let isShort = paging.direction < 0 ? paging.point < thumb.offset : paging.point > thumb.offset + thumb.size
    guard isShort else { return false }
    let page = max(1, (state.length(paging.axis) * Self.page).rounded())
    scroll(paging.axis, to: state.position(paging.axis) + paging.direction * page)
    return true
  }

  /// Focus moved. A part reached without the pointer is brought into view.
  func focusMoved(to ref: PartRef?, source: ChangeSource) {
    guard source != .mouse, source != .touch, source != .pen, let ref else { return }
    reveal(ref)
  }

  private func stop() {
    stopEasing()
    pager?.stop()
    for bar in bars.values { bar.stop() }
    for cancel in hiding.values { cancel() }
    for cancel in scrollEnds.values { cancel() }
  }
}

@MainActor public struct ScrollAreaSlots {
  public typealias AreaSlot = Slot<ScrollAreaState, ScrollAreaApi, Void>

  /// Around the viewport and the scrollbars.
  public let root: AreaSlot = {
    var slot = AreaSlot("root", onPointer: { part, input in
      part.api.hover(input)
      return false
    })
    slot.bind = { part in
      let (host, api) = (part.host, part.api)
      return host.observe(HostObserver(focus: { [weak api] ref in
        api?.focusMoved(to: ref, source: (host as? UIRuntime)?.lastInput ?? .programmatic)
      }, reveal: { [weak api] ref in api?.reveal(ref) }))
    }
    return slot
  }()

  /// What's seen of the content. Clip it to its frame, and render the content inside at the frame
  /// `api.layout` returns. It's a Tab stop while it scrolls and holds nothing else Tab reaches.
  public let viewport = AreaSlot(
    "viewport", role: { $0.state.label == nil ? nil : .region },
    focus: { part in
      guard part.state.overflows(.horizontal) || part.state.overflows(.vertical) else { return .none }
      return part.state.hasTabStops ? .programmatic : .tabStop
    },
    semantics: { part in
      Semantics {
        $0.label = part.state.label
        // What lets the canvas send sideways scrolling here.
        if part.state.overflows(.horizontal) { $0.orientation = .horizontal }
      }
    },
    onKey: { part, input in part.api.key(input) },
    onScroll: { part, input in part.api.wheel(input) })

  public let content = AreaSlot("content")

  /// A scrollbar's track, keyed by `ScrollAreaState.key`, at `api.track`.
  public let scrollbar: AreaSlot = {
    var slot = AreaSlot(
      "scrollbar", present: { $0.state.phase(ScrollAreaState.axis($0.key)).isMounted },
      semantics: { _ in Semantics { $0.isHidden = true } },
      // With no focus of its own, this keeps a press from moving it.
      press: { _, _ in },
      onPointer: { part, input in part.api.trackPointer(ScrollAreaState.axis(part.key), input) },
      onScroll: { part, input in part.api.wheel(input) })
    slot.transition = { Transition(phase: $0.state.phase(ScrollAreaState.axis($0.key)), durations: $0.state.fade) }
    return slot
  }()

  /// Inside its scrollbar, keyed like it, at `api.thumb`.
  public let thumb = AreaSlot(
    "thumb", present: { $0.state.overflows(ScrollAreaState.axis($0.key)) },
    semantics: { _ in Semantics { $0.isHidden = true } },
    press: { _, _ in },
    onPointer: { part, input in part.api.thumbPointer(ScrollAreaState.axis(part.key), input) })

  /// Where the two scrollbars meet, while both show.
  public let corner = AreaSlot(
    "corner",
    present: { $0.state.overflows(.horizontal) && $0.state.overflows(.vertical) && $0.state.barX.isMounted && $0.state.barY.isMounted },
    semantics: { _ in Semantics { $0.isHidden = true } })

  /// A button that scrolls to the end, like "Jump to latest" in a chat. It's there while the view is
  /// away from the end and isn't following it.
  public let scrollToEnd = AreaSlot(
    "scrollToEnd", role: { _ in .button },
    present: { !$0.state.isAtEnd && !($0.state.stickToEnd && $0.state.isSticking) },
    focus: { _ in .tabStop },
    semantics: { part in Semantics { $0.label = part.state.endLabel } },
    press: { part, _ in
      // The button leaves at the end, which would drop focus.
      if part.host.focused == part.ref { part.host.focus(part.ref("viewport")) }
      part.api.scrollToEnd(animated: true)
    })
}

@MainActor public let scrollArea = definePrimitive(
  name: "scroll-area",
  state: { (options: ScrollAreaOptions) in
    var state = ScrollAreaState()
    state.isSticking = options.stickToEnd
    return state
  },
  sync: { (options: ScrollAreaOptions, state: inout ScrollAreaState) in
    // Turned on later it sticks at once, as from the start.
    if options.stickToEnd != state.stickToEnd { state.isSticking = options.stickToEnd }
    state.stickToEnd = options.stickToEnd
    state.type = options.type
    state.fade = options.fade
    state.label = options.label
    state.endLabel = options.endLabel
  },
  api: ScrollAreaApi.init, slots: ScrollAreaSlots())
