// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/lists/virtualizer.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. The scroller and row sizes are reported to it, not read; find in page's stand-ins are left out.

import CoreGraphics
import Foundation

/// Renders a long list by rendering only what's in view: which rows, where each starts, and how
/// tall the whole is. Rows can have different sizes; each is measured as it renders and estimated
/// until then, and rows above that turn out bigger or smaller don't move what's in view.
/// ```
/// let rows = Virtualizer(host: host, .init(count: { data.count }, estimate: { _ in 36 }, scroll: { offset, animated in … }))
/// // As the scroller scrolls or resizes: rows.scrolled(to: offset, viewport: height)
/// // To render: for each of rows.items, a row at `start`, in content `rows.contentSize` tall.
/// // After laying out a row whose size isn't fixed: rows.measured(index, size)
/// ```
/// Offsets run along the scroller's axis, from the content's leading edge.
@MainActor public final class Virtualizer {
  @MainActor public struct Configuration {
    /// How many rows there are.
    public var count: @MainActor () -> Int
    /// A row's size before it's measured. A close guess keeps the scrollbar steady.
    public var estimate: @MainActor (Int) -> CGFloat
    /// Names a row, so its size follows it when the list sorts or filters. The index by default.
    public var key: @MainActor (Int) -> String
    /// How many rows to render past each edge, so a fast scroll shows no gap.
    public var overscan: Int
    /// Space in the content before the first row, like a sticky header's, and after the last.
    public var margin: CGFloat
    public var endMargin: CGFloat
    /// Rows rendered wherever the scroller is, like the one with focus.
    public var keep: @MainActor () -> [Int]
    /// Moves the scroller, for `scroll(to:)` and to keep what's in view still. It may report back
    /// through `scrolled` at once.
    public var scroll: @MainActor (_ offset: CGFloat, _ animated: Bool) -> Void
    /// Runs once per `count` when the last row in view comes within `endThreshold` rows of the
    /// end, to load more.
    public var onEnd: (@MainActor () -> Void)?
    public var endThreshold: Int

    public init(
      count: @escaping @MainActor () -> Int, estimate: @escaping @MainActor (Int) -> CGFloat,
      key: @escaping @MainActor (Int) -> String = { String($0) }, overscan: Int = 4,
      margin: CGFloat = 0, endMargin: CGFloat = 0, keep: @escaping @MainActor () -> [Int] = { [] },
      scroll: @escaping @MainActor (_ offset: CGFloat, _ animated: Bool) -> Void,
      onEnd: (@MainActor () -> Void)? = nil, endThreshold: Int = 10
    ) {
      self.count = count
      self.estimate = estimate
      self.key = key
      self.overscan = overscan
      self.margin = margin
      self.endMargin = endMargin
      self.keep = keep
      self.scroll = scroll
      self.onEnd = onEnd
      self.endThreshold = endThreshold
    }
  }

  /// A row to render. `start` is where it begins after the margin.
  public struct Item: Hashable, Sendable, Identifiable {
    public var index: Int
    public var key: String
    public var start: CGFloat
    public var size: CGFloat
    public var id: String { key }
  }

  /// Where `scroll(to:)` puts a row. `auto` scrolls only as far as it takes to show it.
  public enum Alignment: Sendable { case auto, start, center, end }

  private unowned let host: any UIHost
  private let config: Configuration
  public private(set) var offset: CGFloat = 0
  public private(set) var viewport: CGFloat = 0
  private var sizes: [String: CGFloat] = [:]
  /// Where each row starts, rebuilt when the count changes.
  private var starts: [CGFloat] = []
  private var total: CGFloat = 0
  private var isStale = true
  private var snapshot: [Item] = []
  private var endedAt = -1
  /// After a jump, like a dragged scrollbar, no row in view was rendered before, so rows measured
  /// for the first time leave the scroller where it was put.
  private var hasLanded = false
  private var hasScrolled = false
  /// Where an animated `scroll(to:)` is headed. Until it's there, rows measured above keep moving
  /// the scroller, so the row stays aligned.
  private var aim: CGFloat?

  public init(host: any UIHost, _ configuration: Configuration) {
    self.host = host
    config = configuration
  }

  /// The rows to render now, in order.
  public var items: [Item] {
    compute()
    return snapshot
  }
  /// The size of every row together, without the margins.
  public var rowsSize: CGFloat {
    layOut()
    return total
  }
  public var contentSize: CGFloat { config.margin + rowsSize + config.endMargin }
  /// The furthest the scroller goes.
  public var maxOffset: CGFloat { max(0, contentSize - viewport) }

  /// Where a row is in the content, margin included, rendered or not.
  public func frame(of index: Int) -> (start: CGFloat, size: CGFloat)? {
    layOut()
    return starts.indices.contains(index) ? (starts[index] + config.margin, size(of: index)) : nil
  }
  /// The row at an offset in the content, or the nearest one.
  public func index(at offset: CGFloat) -> Int? {
    layOut()
    return starts.isEmpty ? nil : row(at: offset - config.margin)
  }

  /// The scroller scrolled or resized.
  public func scrolled(to offset: CGFloat, viewport: CGFloat) {
    if offset != self.offset { hasScrolled = true }
    self.offset = offset
    self.viewport = viewport
    update()
  }

  /// Someone took over an animated `scroll(to:)`, by pressing, scrolling or a key, or it came to rest.
  public func endAim() { aim = nil }

  /// A rendered row's size, now and whenever it changes. Rows of a fixed size can skip it.
  public func measured(_ index: Int, _ size: CGFloat) {
    let key = config.key(index)
    guard size > 0, sizes[key] != size else { return }
    layOut()
    guard starts.indices.contains(index) else { return }
    // A row above the top that changes size would move what's in view, so the scroller moves with it.
    let isAbove = starts[index] + config.margin < offset && !(hasLanded && sizes[key] == nil)
    let change = size - self.size(of: index)
    sizes[key] = size
    for later in starts.indices[(index + 1)...] { starts[later] += change }
    total += change
    if isAbove {
      let target = clamp(offset + change)
      // Its own correction isn't a scroll, so a jump stays a jump.
      if target != offset {
        offset = target
        config.scroll(target, false)
      }
      hasScrolled = false
    }
    update()
  }

  /// Scrolls so a row shows, measuring as it goes.
  public func scroll(to index: Int, align: Alignment = .auto, animated: Bool = false) {
    layOut()
    guard starts.indices.contains(index) else { return }
    let target = clamp(self.offset(for: index, align: align))
    guard target != offset else { return }
    let isAnimated = animated && !host.reducesMotion
    // The row stays where this puts it as the rows above it measure.
    hasLanded = false
    aim = isAnimated && abs(offset - target) >= 1 ? target : nil
    if !isAnimated { offset = target }
    config.scroll(target, isAnimated)
    if !isAnimated { hasScrolled = false }
    update()
  }

  /// Reads the list again, after its rows changed without a scroll.
  public func refresh() {
    isStale = true
    update()
  }
  /// Forgets every measured size, like after a change of width.
  public func reset() {
    sizes = [:]
    refresh()
  }

  private func clamp(_ offset: CGFloat) -> CGFloat { max(0, min(offset, maxOffset)) }
  private func size(of index: Int) -> CGFloat { sizes[config.key(index)] ?? config.estimate(index) }

  /// Rows show below the margin, like under a sticky header.
  private func offset(for index: Int, align: Alignment) -> CGFloat {
    let start = starts[index] + config.margin
    let size = size(of: index)
    switch align {
    case .start: return start - config.margin
    case .end: return start + size - viewport
    case .center: return start + size / 2 - (viewport + config.margin) / 2
    case .auto:
      if start < offset + config.margin { return start - config.margin }
      return start + size > offset + viewport ? start + size - viewport : offset
    }
  }

  private func layOut() {
    let count = config.count()
    guard isStale || starts.count != count else { return }
    isStale = false
    // A size is kept by the row's key, so rows that left the list leave theirs behind. Once those are the most of
    // them, only the sizes of the rows there are stay.
    if sizes.count > max(64, count * 2) {
      var kept: [String: CGFloat] = [:]
      for index in 0..<count {
        let key = config.key(index)
        if let size = sizes[key] { kept[key] = size }
      }
      sizes = kept
    }
    total = 0
    starts = (0..<count).map { index in
      defer { total += size(of: index) }
      return total
    }
  }

  /// The first row that ends past `at`.
  private func row(at offset: CGFloat) -> Int {
    var (low, high) = (0, starts.count - 1)
    while low < high {
      let middle = (low + high) / 2
      if starts[middle] + size(of: middle) <= offset { low = middle + 1 } else { high = middle }
    }
    return max(0, low)
  }

  @discardableResult private func compute() -> Bool {
    layOut()
    let count = starts.count
    var indexes: Set<Int> = []
    if count > 0 {
      let from = row(at: max(0, offset - config.margin))
      var to = from
      let end = offset - config.margin + viewport
      while to < count - 1, starts[to] + size(of: to) < end { to += 1 }
      if hasScrolled {
        if let aim {
          hasLanded = false
          if abs(offset - aim) < 1 { self.aim = nil }
        } else {
          hasLanded = (from...to).allSatisfy { sizes[config.key($0)] == nil }
        }
      }
      hasScrolled = false
      indexes.formUnion(max(0, from - config.overscan)...min(count - 1, to + config.overscan))
      indexes.formUnion(config.keep().filter { 0..<count ~= $0 })
      if let onEnd = config.onEnd, to >= count - 1 - config.endThreshold, endedAt != count {
        endedAt = count
        // Not during a render, which is when rows are often read.
        _ = host.after(0, onEnd)
      }
    }
    let next = indexes.sorted().map { Item(index: $0, key: config.key($0), start: starts[$0], size: size(of: $0)) }
    guard next != snapshot else { return false }
    snapshot = next
    return true
  }

  private func update() {
    if compute() { host.invalidate() }
  }
}
