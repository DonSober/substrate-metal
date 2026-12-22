// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/direct-manipulation/swipe-actions.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Widths come from data, and a trackpad's sideways scroll swipes too.

import CoreGraphics
import Foundation

/// Actions behind a list's rows, as mail apps have. Swiping a row aside shows the actions under it: a
/// release past half of them leaves it open, a flick opens or closes it the way it went, and a long
/// swipe can run the first action. Left and Right open them from the keyboard and move into them, and
/// Escape closes them.
///
/// Send it the row's `onPointer`, `onScroll` and `onKey`, draw the row's content at `offset`, and leave
/// a side's actions out of the tree unless `isShown`, so Tab skips hidden buttons.
@MainActor public final class SwipeActions {
  /// The side of a row its actions sit on. `start` shows by swiping toward the end, left to right in English.
  public enum Side: Hashable, Sendable { case start, end }

  /// The row whose actions show.
  public struct Open: Equatable, Sendable {
    public var key: String
    public var side: Side
  }

  /// A row being swiped.
  public struct Draft: Equatable, Sendable {
    public var key: String
    /// Positive to the right.
    public var offset: CGFloat
    public var side: Side
    /// Letting go now runs the first action.
    public var isFull: Bool
  }

  public struct Options {
    /// Runs a side's first action after a swipe past `fullSwipe`, and returns whether it did. Without it
    /// a long swipe only opens the row.
    public var onFullSwipe: ((_ key: String, _ side: Side, _ event: InputEvent) -> Bool)?
    /// How far across the row that is, as a share of its width.
    public var fullSwipe: CGFloat = 0.6
    public var isDisabled: (String) -> Bool = { _ in false }
    /// A press on a row that wasn't a swipe and didn't close it.
    public var onTap: ((String, PointerInput) -> Void)?
    public init() {}
  }

  // How far a press moves before it's a swipe, and how fast a release, in points per second, is a flick.
  private static let slop: CGFloat = 8
  private static let flick: CGFloat = 300

  public var options: Options
  public private(set) var open: Open?
  public private(set) var draft: Draft?
  private unowned let host: any UIHost
  private let row: (String) -> PartRef
  private let actions: (String, Side) -> [PartRef]
  private let width: (String, Side) -> CGFloat
  private let drag = Drag()
  private var layer: Cleanup?
  private var focusing: Cleanup?
  private var swipe: (key: String, from: CGFloat, velocity: VelocityTracker)?
  private var scrolling: (key: String, by: CGVector, isSwipe: Bool?)?

  /// - Parameters:
  ///   - row: A row's part.
  ///   - actions: The buttons on one of its sides, in reading order.
  ///   - width: How wide a side's actions are, 0 for none.
  public init(host: any UIHost, row: @escaping (String) -> PartRef, actions: @escaping (String, Side) -> [PartRef],
              width: @escaping (String, Side) -> CGFloat, options: Options = Options()) {
    self.host = host
    self.row = row
    self.actions = actions
    self.width = width
    self.options = options
  }

  // MARK: Reading

  /// How far to draw a row's content from its place, positive to the right.
  public func offset(_ key: String) -> CGFloat { draft?.key == key ? draft!.offset : resting(key) }
  /// The side a row shows now, to draw only that side's actions.
  public func side(_ key: String) -> Side? {
    let offset = offset(key)
    return offset == 0 ? nil : side(toward: offset)
  }
  /// Whether a side's actions can be used.
  public func isShown(_ key: String, _ side: Side) -> Bool { open == Open(key: key, side: side) }

  // MARK: Changing

  /// Opens a row's actions on a side, closing any other row's. With `focus`, its first action takes focus.
  @discardableResult public func show(_ key: String, _ side: Side, focus: Bool = false) -> Bool {
    guard width(key, side) > 0, !options.isDisabled(key) else { return false }
    setOpen(Open(key: key, side: side))
    if focus, let first = actions(key, side).first, !host.focus(first) {
      // The actions join the tree with the next render. Past a few frames they aren't coming.
      var tries = 0
      focusing = host.onFrame { [weak self] _ in
        guard let self else { return false }
        tries += 1
        return !host.focus(first) && tries < 10
      }
    }
    return true
  }

  /// Closes the open row. With `focus`, the row takes focus back, as after Escape.
  @discardableResult public func close(focus: Bool = false) -> Bool {
    guard let open else { return false }
    if focus { host.focus(row(open.key)) }
    setOpen(nil)
    return true
  }

  /// Stops a swipe and closes the open row, like when the list goes away.
  public func stop() {
    drag.stop()
    swipe = nil
    scrolling = nil
    setOpen(nil)
  }

  // MARK: Input

  /// Follows a press on a row, whose width is `rowWidth`. It stays a press until the pointer moves a few
  /// points across. A press on an open row closes it.
  public func pointer(_ input: PointerInput, on key: String, rowWidth: CGFloat) -> Bool {
    drag.pointer(input) {
      guard canSwipe(key) else { return nil }
      let isOpen = open?.key == key
      return DragGesture(
        pick: { sample in
          let by = sample.translation
          guard hypot(by.dx, by.dy) >= Self.slop else { return nil }
          return abs(by.dx) > abs(by.dy)
        },
        onStart: { [unowned self] sample in
          begin(key)
          swipe?.velocity.add(sample.start.x, at: input.time)
          return true
        },
        onMove: { [unowned self] sample in
          swipe?.velocity.add(sample.location.x, at: sample.input.time)
          place(sample.translation.dx, rowWidth)
        },
        onEnd: { [unowned self] sample, isCanceled in finish(sample.event, at: sample.input.time, isCanceled) },
        onTap: { [unowned self] in if isOpen { close() } else { options.onTap?(key, $0) } })
    }
  }

  /// Follows a two finger swipe across a row. A scroll that starts up or down is left to the list.
  public func scroll(_ input: ScrollInput, on key: String, rowWidth: CGFloat) -> Bool {
    switch input.phase {
    case .discrete: return false
    // The swipe settled when the fingers lifted; what's left of it mustn't scroll the list.
    case .momentum: return scrolling?.isSwipe == true
    case .began:
      scrolling = canSwipe(key) ? (key, .zero, nil) : nil
      fallthrough
    case .changed:
      guard var current = scrolling, current.key == key, current.isSwipe != false else { return false }
      current.by.dx -= input.delta.dx
      current.by.dy -= input.delta.dy
      if current.isSwipe == nil, hypot(current.by.dx, current.by.dy) >= Self.slop {
        current.isSwipe = abs(current.by.dx) > abs(current.by.dy)
        if current.isSwipe == true { begin(key) }
      }
      scrolling = current
      guard current.isSwipe == true else { return false }
      swipe?.velocity.add(current.by.dx, at: input.time)
      place(current.by.dx, rowWidth)
      return true
    case .ended:
      guard scrolling?.isSwipe == true else { return false }
      finish(.scroll(input), at: input.time, false)
      return true
    }
  }

  /// Handles a key on a row or its actions. Left and Right open the side the row would swipe toward and
  /// focus its first action, then move between them; toward the row's content, or Escape, closes them
  /// and puts focus back on the row.
  public func key(_ input: KeyPress, on key: String) -> Bool {
    guard input.modifiers.isEmpty else { return false }
    let shown = open?.key == key ? open : nil
    if input.key == .escape { return shown != nil && close(focus: true) }
    guard let arrow = input.arrow, arrow.dx != 0 else { return false }
    guard let shown else { return show(key, side(toward: arrow.dx), focus: true) }
    let list = actions(key, shown.side)
    let isTowardContent = arrow.dx == sign(shown.side)
    guard let index = host.focused.flatMap(list.firstIndex(of:)) else {
      if isTowardContent { close(focus: true) } else if let first = list.first { host.focus(first) }
      return true
    }
    let next = index + Int(host.layoutDirection == .rightToLeft ? -arrow.dx : arrow.dx)
    if list.indices.contains(next) { host.focus(list[next]) } else if isTowardContent { close(focus: true) }
    return true
  }

  // MARK: Private

  /// Which way a side's actions push the row.
  private func sign(_ side: Side) -> CGFloat { (side == .start) != (host.layoutDirection == .rightToLeft) ? 1 : -1 }
  private func side(toward x: CGFloat) -> Side { (x > 0) != (host.layoutDirection == .rightToLeft) ? .start : .end }
  private func resting(_ key: String) -> CGFloat {
    guard let open, open.key == key else { return 0 }
    return sign(open.side) * width(key, open.side)
  }
  private func canSwipe(_ key: String) -> Bool {
    !options.isDisabled(key) && (width(key, .start) > 0 || width(key, .end) > 0)
  }

  private func begin(_ key: String) { swipe = (key, resting(key), VelocityTracker()) }

  private func place(_ dx: CGFloat, _ rowWidth: CGFloat) {
    guard let swipe else { return }
    let raw = swipe.from + dx, side = side(toward: raw), room = width(swipe.key, side)
    let canFill = options.onFullSwipe != nil && room > 0
    // Past its actions a row moves on toward a full swipe, or resists without one.
    let limit = canFill ? rowWidth : room, past = abs(raw) - limit
    let offset = past > 0 ? (raw < 0 ? -1 : 1) * (limit + GestureMath.rubberBand(past, dimension: rowWidth)) : raw
    draft = Draft(key: swipe.key, offset: offset, side: side, isFull: canFill && abs(raw) >= rowWidth * options.fullSwipe)
    host.invalidate()
  }

  private func finish(_ event: InputEvent, at time: Double, _ isCanceled: Bool) {
    guard let swipe, let last = draft else { return }
    self.swipe = nil
    let key = swipe.key
    guard !options.isDisabled(key) else { return setOpen(nil) }
    if !isCanceled, last.isFull, options.onFullSwipe?(key, last.side, event) == true { return setOpen(nil) }
    let room = width(key, last.side), speed = isCanceled ? 0 : swipe.velocity.velocity(at: time)
    let opens = abs(speed) >= Self.flick ? (speed > 0) == (last.offset > 0) : abs(last.offset) >= room / 2
    setOpen(opens && room > 0 && last.offset != 0 ? Open(key: key, side: last.side) : nil)
  }

  private func setOpen(_ next: Open?) {
    open = next
    draft = nil
    focusing?()
    focusing = nil
    layer?()
    layer = nil
    if let next {
      // A press anywhere but the open row closes it, and still does what it was for.
      layer = host.layers.push(LayerStack.Layer(
        content: row(next.key), branches: actions(next.key, next.side),
        onOutsidePress: { [weak self] _ in
          self?.close()
          return false
        }))
    }
    host.invalidate()
  }
}
