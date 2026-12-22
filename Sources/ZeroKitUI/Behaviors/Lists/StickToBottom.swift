// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/lists/stick-to-bottom.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. The scroller reports its size and offset, and rows are found through closures.

import CoreGraphics
import Foundation

/// Keeps a growing log scrolled to its end: a chat streaming a reply, a build log. While the reader
/// is at the bottom it follows new content. Once they scroll up it stops, so they can read, and
/// says whether there's more below. Scrolling back down, or `scrollToBottom`, follows again.
///
/// Report the content's size with `laidOut`, each scroll with `scrolled`, and the reader's own
/// input with `key` and `wheel`.
@MainActor public final class StickToBottom {
  public struct Status: Hashable, Sendable {
    /// Whether new content scrolls into view.
    public var isFollowing: Bool
    /// Whether the end is in view now.
    public var isAtBottom = true
    /// Whether content arrived below while not following. Clears at the bottom.
    public var hasUnseen = false
  }

  /// Finds rows, to keep the ones in view still while not following as others come and go above.
  @MainActor public struct Rows {
    /// The first row that ends past an offset in the content.
    public var first: @MainActor (CGFloat) -> String?
    /// Where a row starts in the content now, or nil once it's gone.
    public var top: @MainActor (String) -> CGFloat?
    public init(first: @escaping @MainActor (CGFloat) -> String?, top: @escaping @MainActor (String) -> CGFloat?) {
      self.first = first
      self.top = top
    }
  }

  public private(set) var status: Status
  /// How close to the end still counts as at the bottom.
  private let threshold: CGFloat
  private let rows: Rows?
  private let scroll: @MainActor (CGFloat, Bool) -> Void
  private let onChange: @MainActor (Status) -> Void
  private var content: CGFloat?
  private var viewport: CGFloat = 0
  private var offset: CGFloat = 0
  /// Where it last sent the scroller itself, so its own scrolls don't read as the reader's.
  private var ours: CGFloat?
  /// The distance from the end that `prepend` saved, kept until the content grows.
  private var savedDistance: CGFloat?
  private var pinned: (row: String, top: CGFloat)?

  /// - Parameters:
  ///   - isFollowing: Whether it follows from the start.
  ///   - scroll: Moves the scroller to an offset, animated or at once. It may report back at once.
  ///   - onChange: Runs when `status` changes.
  public init(
    threshold: CGFloat = 24, isFollowing: Bool = true, rows: Rows? = nil,
    scroll: @escaping @MainActor (_ offset: CGFloat, _ animated: Bool) -> Void,
    onChange: @escaping @MainActor (Status) -> Void = { _ in }
  ) {
    status = Status(isFollowing: isFollowing)
    self.threshold = threshold
    self.rows = rows
    self.scroll = scroll
    self.onChange = onChange
  }

  /// The content or the viewport was laid out. Call it before clamping the offset to content that
  /// shrank, so rows in view can stay where they are.
  public func laidOut(content: CGFloat, viewport: CGFloat) {
    guard let old = self.content else {
      self.content = content
      self.viewport = viewport
      if status.isFollowing { goToEnd(animated: false) }
      pin()
      return
    }
    guard content != old || viewport != self.viewport || pinned.map({ rows?.top($0.row) != $0.top }) ?? false else { return }
    self.content = content
    self.viewport = viewport
    var isUnseen = false
    if let distance = savedDistance, content != old {
      savedDistance = nil
      go(to: content - viewport - distance)
    } else if status.isFollowing {
      goToEnd(animated: false)
    } else {
      let moved = pinned.flatMap { pinned in rows?.top(pinned.row).map { $0 - pinned.top } } ?? 0
      if abs(moved) >= 1 || offset > end { go(to: offset + moved) }
      isUnseen = content - moved > old
    }
    pin()
    // One change, so content that pushes the end out of view stays unseen.
    update {
      $0.isAtBottom = isNearEnd
      if isUnseen { $0.hasUnseen = true }
    }
  }

  /// The scroller moved, by anyone.
  public func scrolled(to offset: CGFloat) {
    let last = self.offset
    self.offset = offset
    let isAtBottom = isNearEnd
    update {
      if let ours, abs(offset - ours) <= 1 {
        // Its own scroll.
        if isAtBottom { self.ours = nil }
      } else if offset < last - 1, !isAtBottom {
        $0.isFollowing = false
      } else if isAtBottom {
        $0.isFollowing = true
      }
      $0.isAtBottom = isAtBottom
    }
    pin()
  }

  /// The reader's wheel or trackpad. Going up stops following at once, before the scroll lands.
  public func wheel(_ input: ScrollInput) { if input.delta.dy < 0 { letGo() } }
  /// A key the scroller is about to use. Call it only for keys nothing inside took.
  public func key(_ input: KeyPress) { if [.up, .pageUp, .home].contains(input.key) { letGo() } }

  /// Scrolls to the end and follows again.
  public func scrollToBottom(animated: Bool = false) {
    update { $0.isFollowing = true }
    goToEnd(animated: animated)
  }

  /// Stops following, as if the reader scrolled up.
  public func release() {
    update { $0.isFollowing = false }
    pin()
  }

  /// Keeps the distance from the end through the next growth. Rows added above stay still without
  /// it when `rows` can find them; call it before adding content they can't, like one block that
  /// grows at its top.
  public func prepend() {
    if let content { savedDistance = content - viewport - offset }
  }

  private var end: CGFloat { max(0, (content ?? 0) - viewport) }
  private var isNearEnd: Bool { (content ?? 0) - viewport - offset <= threshold }

  private func letGo() {
    guard end > 0 else { return }
    ours = nil
    release()
  }

  private func goToEnd(animated: Bool) { go(to: end, animated: animated) }
  private func go(to target: CGFloat, animated: Bool = false) {
    let target = max(0, min(target, end))
    ours = target
    guard target != offset else { return }
    if !animated { offset = target }
    scroll(target, animated)
  }

  private func pin() {
    pinned = nil
    guard !status.isFollowing, let rows, let row = rows.first(offset), let top = rows.top(row), top < offset + viewport else { return }
    pinned = (row, top)
  }

  private func update(_ body: (inout Status) -> Void) {
    var next = status
    body(&next)
    if next.isAtBottom { next.hasUnseen = false }
    guard next != status else { return }
    status = next
    onChange(next)
  }
}
