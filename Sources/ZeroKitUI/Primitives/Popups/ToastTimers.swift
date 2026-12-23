// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/toast/toast-timers.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, on the host's clock.

import CoreGraphics
import Foundation

/// Why a region's toasts don't run out. Each reason is cleared on its own.
public struct ToastPause: Hashable, Sendable, ExpressibleByStringLiteral {
  private let name: String
  public init(stringLiteral value: String) { name = value }
  /// The pointer rests on the region.
  public static let hover: Self = "hover"
  /// Keyboard focus is in it.
  public static let focus: Self = "focus"
  /// The window isn't key.
  public static let window: Self = "window"
  public static let swipe: Self = "swipe"
  /// The region isn't on screen.
  static let detached: Self = "detached"
}

/// The time each shown toast has left. Paused time is kept, never given back.
@MainActor final class ToastTimers {
  struct Entry {
    var id: String
    var version: Int
    var duration: Double
    /// Something holds it open, like a running action.
    var isHeld = false
  }
  private final class Countdown {
    let version: Int
    let duration: Double
    var remaining: Double
    var startedAt: Double?
    var timer: Cleanup?
    init(_ entry: Entry) {
      version = entry.version
      duration = entry.duration
      remaining = entry.duration
    }
  }

  private unowned let host: any UIHost
  /// Returns false when the toast stays.
  private let expire: (String) -> Bool
  private var countdowns: [String: Countdown] = [:]
  private var pauses: Set<ToastPause> = []
  private var shown: [Entry] = []

  init(host: any UIHost, expire: @escaping @MainActor (String) -> Bool) {
    self.host = host
    self.expire = expire
  }

  var isPaused: Bool { !pauses.isEmpty }

  /// The toasts on screen now, and the ones still queued. Those pushed off screen keep their time.
  func update(_ next: [Entry], queued: Set<String>) {
    shown = next
    for (id, countdown) in countdowns where !queued.contains(id) {
      stop(countdown)
      countdowns[id] = nil
    }
    apply()
  }

  func pause(_ reason: ToastPause) { if pauses.insert(reason).inserted { apply() } }
  func resume(_ reason: ToastPause) { if pauses.remove(reason) != nil { apply() } }

  func remaining(_ id: String) -> Double? {
    guard let countdown = countdowns[id] else { return nil }
    return countdown.remaining - (countdown.startedAt.map { host.now - $0 } ?? 0)
  }

  func destroy() {
    countdowns.values.forEach(stop)
    countdowns = [:]
    shown = []
  }

  private func apply() {
    let ids = Set(shown.map(\.id))
    for (id, countdown) in countdowns where !ids.contains(id) { stop(countdown) }
    for entry in shown {
      var countdown = countdowns[entry.id]
      if let old = countdown, old.version != entry.version {
        stop(old)
        countdown = nil
      }
      let current = countdown ?? Countdown(entry)
      countdowns[entry.id] = current
      if isPaused || entry.isHeld { stop(current) } else { start(entry.id, current) }
    }
  }

  private func stop(_ countdown: Countdown) {
    guard let startedAt = countdown.startedAt else { return }
    countdown.timer?()
    countdown.timer = nil
    countdown.remaining -= host.now - startedAt
    countdown.startedAt = nil
  }

  private func start(_ id: String, _ countdown: Countdown) {
    guard countdown.startedAt == nil, countdown.remaining.isFinite else { return }
    countdown.startedAt = host.now
    countdown.timer = host.after(countdown.remaining) { [weak self] in
      countdown.startedAt = nil
      countdown.timer = nil
      countdown.remaining = 0
      guard let self, !expire(id), countdowns[id] === countdown else { return }
      // Its `onDismiss` canceled the close, so it gets another go.
      countdown.remaining = countdown.duration
      apply()
    }
  }
}
