// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/lists/scroll-picker.ts, foundation/motion/velocity.ts and foundation/motion/projection.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. The list reports its layout and scrolling, and a press that doesn't drag selects through the picker.

import CoreGraphics
import Foundation

/// Makes a scrolling list of options pick by scrolling, like a wheel of hours: the option at the
/// center is the value. Scrolling, a drag or a flick selects the option at the center as it passes,
/// and settles on the nearest enabled one when it stops. An option selected another way, by a
/// press, a key or code, scrolls to the center without selecting the ones it passes.
///
/// Offsets run along the axis from the content's leading edge, which is the right one in a
/// horizontal right-to-left list. Leave Page Up and Page Down to `key` here, not to the list.
@MainActor public final class ScrollPicker {
  @MainActor public struct Configuration {
    public var axis: Axis
    public var isDisabled: @MainActor (Int) -> Bool
    /// Moves the scroller. Animated moves report each step through `scrolled`.
    public var scroll: @MainActor (_ offset: CGFloat, _ animated: Bool) -> Void
    /// Someone brought another enabled option to the center. Select it here.
    public var onSelect: @MainActor (Int, InputEvent?) -> Void
    public init(
      axis: Axis = .vertical, isDisabled: @escaping @MainActor (Int) -> Bool = { _ in false },
      scroll: @escaping @MainActor (_ offset: CGFloat, _ animated: Bool) -> Void,
      onSelect: @escaping @MainActor (Int, InputEvent?) -> Void
    ) {
      self.axis = axis
      self.isDisabled = isDisabled
      self.scroll = scroll
      self.onSelect = onSelect
    }
  }

  /// No scroll for this long, with no finger down, counts as rest.
  static let restDelay = 0.12
  static let dragThreshold: CGFloat = 3

  private unowned let host: any UIHost
  private let config: Configuration
  /// The option selected last, by the picker or its owner.
  public private(set) var selected: Int?
  /// Which option is at the center, fractional between two.
  public private(set) var position: CGFloat = 0
  private var centers: [CGFloat] = []
  private var viewport: CGFloat = 0
  private var content: CGFloat = 0
  private var offset: CGFloat = 0
  /// Where the picker is scrolling to itself, so it doesn't select what it passes.
  private var target: CGFloat?
  private var isScrolling = false
  private var isTouching = false
  private var missedRest = false
  private var lastEvent: InputEvent?
  private var restTimer: Cleanup?
  private var drag: (from: CGFloat, offset: CGFloat, hasMoved: Bool)?
  private var velocity = PointerVelocity()

  public init(host: any UIHost, selected: Int?, _ configuration: Configuration) {
    self.host = host
    self.selected = selected
    config = configuration
  }

  /// How far an option is from the center, in options, for drawing a wheel.
  public func distance(of index: Int) -> CGFloat { CGFloat(index) - position }

  /// The options were laid out: their centers in the content, ascending, and the sizes along the
  /// axis. Leave half a viewport around the options so the first and last reach the center.
  public func laidOut(centers: [CGFloat], viewport: CGFloat, content: CGFloat) {
    guard centers != self.centers || viewport != self.viewport || content != self.content else { return }
    self.centers = centers
    self.viewport = viewport
    self.content = content
    if let selected, !isBusy, target == nil { center(on: selected, animated: false) }
    updatePosition()
  }

  /// The owner's selection. Another one than the picker made scrolls to the center.
  public func select(_ index: Int?) {
    guard index != selected, !isBusy else { return }
    let isFirst = selected == nil
    selected = index
    if let index { center(on: index, animated: !isFirst) }
  }

  /// The scroller moved, by anyone. `event` goes on to `onSelect`.
  public func scrolled(to offset: CGFloat, event: InputEvent? = nil) {
    guard viewport > 0, offset != self.offset else { return self.offset = offset }
    self.offset = offset
    if let target {
      if abs(offset - target) < 1 { self.target = nil } else { waitForRest() }
    } else if drag?.hasMoved != true {
      isScrolling = true
      lastEvent = event
      waitForRest()
    }
    follow()
  }

  /// The scroller came to rest, if it knows. Without this, a pause counts.
  public func rested() {
    if target.map({ abs(offset - $0) < 1 }) ?? true { rest() }
  }

  /// The wheel or trackpad, which the scroller handles itself. Here it takes over from the
  /// picker's own scroll, and holds the rest while fingers are on the trackpad.
  public func wheel(_ input: ScrollInput) {
    if (config.axis == .vertical ? input.delta.dy : input.delta.dx) != 0 { target = nil }
    switch input.phase {
    case .began, .changed:
      isTouching = true
    case .ended, .momentum, .discrete:
      isTouching = false
      if missedRest {
        missedRest = false
        rest()
      }
    }
  }

  /// Pointer input anywhere on the list, its options included. Returns true for a press it takes.
  public func pointer(_ input: PointerInput, list: CGRect) -> Bool {
    let isReversed = config.axis == .horizontal && host.layoutDirection == .rightToLeft
    let at = config.axis == .vertical ? input.location.y : isReversed ? -input.location.x : input.location.x
    switch input.phase {
    case .down:
      target = nil
      guard input.button == 0, viewport > 0 else { return false }
      drag = (at, offset, false)
      velocity = PointerVelocity()
      velocity.add(input.time, at)
      return true
    case .move:
      guard let drag else { return false }
      if !drag.hasMoved {
        guard abs(at - drag.from) >= Self.dragThreshold else { return true }
        self.drag?.hasMoved = true
        isScrolling = true
      }
      velocity.add(input.time, at)
      lastEvent = .pointer(input)
      write(clamp(drag.offset - (at - drag.from)))
      follow()
      return true
    case .up, .cancel:
      guard let drag else { return false }
      self.drag = nil
      isScrolling = false
      if drag.hasMoved {
        let speed = input.phase == .cancel ? 0 : velocity.value(at: input.time)
        let coast = clamp(offset - PointerVelocity.coast(speed))
        settle(at: Self.position(among: centers, at: coast + viewport / 2), .pointer(input))
      } else if input.phase == .up, !centers.isEmpty {
        let edge = config.axis == .vertical ? list.minY : isReversed ? -list.maxX : list.minX
        let index = nearest(Self.position(among: centers, at: offset + at - edge))
        guard !config.isDisabled(index) else { return true }
        if index != selected { choose(index, .pointer(input)) }
        center(on: index, animated: true)
      }
      return true
    case .enter, .leave:
      return false
    }
  }

  /// Page Up and Page Down move by the options that fit in view, less one.
  public func key(_ input: KeyPress) -> Bool {
    guard input.key == .pageDown || input.key == .pageUp, centers.count > 1 else { return false }
    let spacing = (centers[centers.count - 1] - centers[0]) / CGFloat(centers.count - 1)
    let page = spacing > 0 ? max(1, (viewport / spacing).rounded() - 1) : 1
    let from = selected.map { CGFloat($0) } ?? position.rounded()
    let to = from + (input.key == .pageDown ? page : -page)
    settle(at: min(max(to, 0), CGFloat(centers.count - 1)), .key(input))
    return true
  }

  /// Where an offset falls among ascending option centers, as a fractional index: 2.5 is halfway
  /// from the third to the fourth. Past either end it carries on at the spacing there.
  public nonisolated static func position(among centers: [CGFloat], at offset: CGFloat) -> CGFloat {
    guard centers.count > 1 else { return 0 }
    var (low, high) = (0, centers.count - 2)
    while low < high {
      let middle = (low + high + 1) / 2
      if centers[middle] <= offset { low = middle } else { high = middle - 1 }
    }
    let span = centers[low + 1] - centers[low]
    return CGFloat(low) + (span > 0 ? (offset - centers[low]) / span : 0)
  }

  /// The enabled index nearest a fractional one, or nil when every option is disabled.
  public nonisolated static func nearestEnabled(to position: CGFloat, count: Int, isDisabled: (Int) -> Bool) -> Int? {
    guard count > 0 else { return nil }
    let start = Int(min(max(position.rounded(), 0), CGFloat(count - 1)))
    let lean = position >= CGFloat(start) ? 1 : -1
    for distance in 0..<count {
      for index in [start + distance * lean, start - distance * lean] where 0..<count ~= index && !isDisabled(index) {
        return index
      }
    }
    return nil
  }

  private var isBusy: Bool { isScrolling || isTouching || drag?.hasMoved == true }
  private func clamp(_ offset: CGFloat) -> CGFloat { max(0, min(offset, max(0, content - viewport))) }
  private func nearest(_ position: CGFloat) -> Int { Int(min(max(position.rounded(), 0), CGFloat(centers.count - 1))) }

  private func updatePosition() {
    let at = offset + viewport / 2
    var next = Self.position(among: centers, at: at)
    // Scroll positions may round to whole pixels, so an option within a point counts as centered.
    let whole = next.rounded()
    if whole >= 0, Int(whole) < centers.count, abs(centers[Int(whole)] - at) < 1 { next = whole }
    guard next != position else { return }
    position = next
    host.invalidate()
  }

  private func follow() {
    updatePosition()
    guard target == nil, isScrolling, !centers.isEmpty else { return }
    let index = nearest(position)
    if index != selected, !config.isDisabled(index) { choose(index, lastEvent) }
  }

  private func choose(_ index: Int, _ event: InputEvent?) {
    selected = index
    config.onSelect(index, event)
  }

  private func center(on index: Int, animated: Bool) {
    guard centers.indices.contains(index) else { return }
    let to = clamp(centers[index] - viewport / 2)
    guard abs(to - offset) >= 1 else { return target = nil }
    guard animated, !host.reducesMotion else {
      target = nil
      write(to)
      return updatePosition()
    }
    target = to
    waitForRest()
    config.scroll(to, true)
  }

  private func write(_ offset: CGFloat) {
    guard offset != self.offset else { return }
    self.offset = offset
    config.scroll(offset, false)
  }

  private func settle(at position: CGFloat, _ event: InputEvent?) {
    guard let index = Self.nearestEnabled(to: position, count: centers.count, isDisabled: config.isDisabled) else {
      return target = nil
    }
    if index != selected { choose(index, event) }
    center(on: index, animated: true)
  }

  private func waitForRest() {
    restTimer?()
    restTimer = host.after(Self.restDelay) { [weak self] in self?.rest() }
  }

  private func rest() {
    restTimer?()
    restTimer = nil
    if let target {
      // An animation that was dropped on its way still lands where it was going.
      self.target = nil
      write(target)
      return updatePosition()
    }
    guard isScrolling, drag?.hasMoved != true else { return }
    if isTouching { return missedRest = true }
    isScrolling = false
    updatePosition()
    settle(at: position, lastEvent)
  }
}

/// Release velocity from recent pointer samples, by least squares: degree 2, or 1 with fewer than
/// four samples, since three fit a curve exactly and one dropped frame can flip its end.
private struct PointerVelocity {
  private static let horizon = 0.07
  private static let staleAfter = 0.04
  private static let maxSpeed = 8000.0
  private var samples: [(time: Double, position: Double)] = []

  mutating func add(_ time: Double, _ position: CGFloat) {
    guard samples.last.map({ time > $0.time }) ?? true else { return }
    samples.append((time, position))
    if samples.count > 20 { samples.removeFirst() }
  }

  /// Points per second, or 0 when the pointer stopped before it let go.
  func value(at now: Double) -> CGFloat {
    guard samples.count > 1, let newest = samples.last, now - newest.time <= Self.staleAfter else { return 0 }
    let recent = samples.filter { newest.time - $0.time <= Self.horizon }.map { ($0.time - newest.time, $0.position) }
    return max(-Self.maxSpeed, min(Self.maxSpeed, recent.count < 4 ? slope(recent) : curve(recent) ?? slope(recent)))
  }

  /// How far a flick travels before it stops, slowing as a scroll view does.
  static func coast(_ velocity: CGFloat) -> CGFloat { velocity / 1000 * 0.998 / (1 - 0.998) }

  private func slope(_ samples: [(Double, Double)]) -> Double {
    let count = Double(samples.count)
    let time = samples.reduce(0) { $0 + $1.0 } / count
    let position = samples.reduce(0) { $0 + $1.1 } / count
    let variance = samples.reduce(0) { $0 + ($1.0 - time) * ($1.0 - time) }
    return variance > 0 ? samples.reduce(0) { $0 + ($1.0 - time) * ($1.1 - position) } / variance : 0
  }

  /// The slope at the newest sample, time 0, of `a + bt + ct²`: Cramer's rule for `b`.
  private func curve(_ samples: [(Double, Double)]) -> Double? {
    var s = [0.0, 0, 0, 0, 0], x = [0.0, 0, 0]
    // Milliseconds, which keep the sums of powers well apart from rounding.
    for (time, position) in samples.map({ ($0.0 * 1000, $0.1) }) {
      var power = 1.0
      for degree in 0..<5 {
        s[degree] += power
        if degree < 3 { x[degree] += position * power }
        power *= time
      }
    }
    let a = s[2] * s[4] - s[3] * s[3], b = s[1] * s[4] - s[3] * s[2], c = s[1] * s[3] - s[2] * s[2]
    let determinant = s[0] * a - s[1] * b + s[2] * c
    guard abs(determinant) >= 1e-9 else { return nil }
    let first = s[0] * (x[1] * s[4] - s[3] * x[2]), last = s[2] * (s[1] * x[2] - x[1] * s[2])
    return (first - x[0] * b + last) / determinant * 1000
  }
}
