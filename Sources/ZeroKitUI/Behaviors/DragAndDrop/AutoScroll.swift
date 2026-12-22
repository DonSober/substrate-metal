// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/drag-and-drop/auto-scroll.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with the scrollers passed in and speed in points per second.

import CoreGraphics
import Foundation

/// Scrolls while something is dragged near an edge, so a drag can reach what's out of view. The closer
/// the pointer is to the edge, the faster it goes. The innermost scroller under the pointer moves
/// first, then the ones around it. Call `update` from every pointer move and `stop` when the drag ends.
@MainActor public final class AutoScroll {
  /// Something that scrolls, as it is now.
  public struct Scroller {
    public var id: String
    /// The part of it on screen, less what other content covers, like a sticky header.
    public var frame: CGRect
    /// Moves its content and returns how far it went, which is zero at an end. Positive is toward the end.
    public var scroll: (CGVector) -> CGVector
    public init(id: String, frame: CGRect, scroll: @escaping (CGVector) -> CGVector) {
      self.id = id
      self.frame = frame
      self.scroll = scroll
    }
  }

  public struct Options {
    /// How far in from an edge scrolling starts.
    public var edge: CGFloat = 48
    /// The fastest it scrolls, with the pointer at the edge, in points per second.
    public var speed: CGFloat = 1080
    /// Every scroller a drag can reach, innermost first.
    public var scrollers: () -> [Scroller]
    public init(scrollers: @escaping () -> [Scroller]) { self.scrollers = scrollers }
  }

  public var options: Options
  /// Runs after each frame that scrolled, and once more when it stops, with how far each scroller has
  /// gone since the drag began. The pointer didn't move, but what's under it did.
  public var onScroll: ([String: CGVector]) -> Void
  /// How far each scroller has gone since the drag began.
  public private(set) var scrolled: [String: CGVector] = [:]
  private unowned let host: any UIHost
  private var point: CGPoint?
  // A drag held past the edge of the scroller it was last over keeps scrolling that one.
  private var last: String?
  private var frames: Cleanup?
  private var didScroll = false

  public init(host: any UIHost, options: Options, onScroll: @escaping ([String: CGVector]) -> Void = { _ in }) {
    self.host = host
    self.options = options
    self.onScroll = onScroll
  }

  /// The pointer moved. Starts scrolling if it's near an edge.
  public func update(_ location: CGPoint) {
    point = location
    guard frames == nil else { return }
    frames = host.onFrame { [weak self] dt in
      guard let self else { return false }
      let goesOn = tick(dt)
      if !goesOn { frames = nil }
      return goesOn
    }
  }

  public func stop() {
    point = nil
    last = nil
    scrolled = [:]
    didScroll = false
    frames?()
    frames = nil
  }

  private func tick(_ dt: Double) -> Bool {
    guard let point else { return false }
    var moved = false
    var isDone = (x: false, y: false)
    for scroller in chain(at: point) {
      let frame = scroller.frame
      var by = CGVector.zero
      // Past a top or bottom edge scrolls only in line with the scroller, not off to its side.
      if !isDone.x, frame.minY...frame.maxY ~= point.y { by.dx = velocity(point.x, frame.minX, frame.maxX) * dt }
      if !isDone.y, frame.minX...frame.maxX ~= point.x { by.dy = velocity(point.y, frame.minY, frame.maxY) * dt }
      guard by != .zero else { continue }
      let went = scroller.scroll(by)
      guard went != .zero else { continue }
      moved = true
      if went.dx != 0 { isDone.x = true }
      if went.dy != 0 { isDone.y = true }
      let before = scrolled[scroller.id] ?? .zero
      scrolled[scroller.id] = CGVector(dx: before.dx + went.dx, dy: before.dy + went.dy)
    }
    // Frames lag a render behind what scrolled, so what's under the pointer is looked at once more after.
    if moved || didScroll { onScroll(scrolled) }
    defer { didScroll = moved }
    return moved || didScroll
  }

  /// The scroller to move first, then the ones around it.
  private func chain(at point: CGPoint) -> [Scroller] {
    let all = options.scrollers()
    let under = all.first { $0.frame.contains(point) }
    var start = under
    if let held = all.first(where: { $0.id == last }), held.id != under?.id, under?.frame.contains(held.frame) ?? true {
      start = held
    } else {
      last = under?.id
    }
    guard let start, let index = all.firstIndex(where: { $0.id == start.id }) else { return [] }
    return [start] + all[(index + 1)...].filter { $0.frame.contains(start.frame) }
  }

  /// Negative toward the start, by how deep into the edge the pointer is.
  private func velocity(_ at: CGFloat, _ start: CGFloat, _ end: CGFloat) -> CGFloat {
    let band = min(options.edge, (end - start) / 3)
    guard band > 0 else { return 0 }
    if at < start + band { return -options.speed * min(1, (start + band - at) / band) }
    if at > end - band { return options.speed * min(1, (at - (end - band)) / band) }
    return 0
  }
}
