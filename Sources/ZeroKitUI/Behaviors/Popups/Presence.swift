// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/motion/presence.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. The renderer animates, and says when it's done or how long that takes.

import CoreGraphics
import Foundation

/// Where a part is between appearing and gone, and the time there is to animate each way. The adapter
/// eases it into a value the part's drawing reads.
public struct Transition: Hashable, Sendable {
  public var phase: Presence.Phase
  public var durations: Presence.Durations
  public init(phase: Presence.Phase, durations: Presence.Durations) {
    self.phase = phase
    self.durations = durations
  }
}

/// Keeps content on screen while it animates out. The renderer owns the look: it draws `entering`
/// and `leaving` as it likes, and calls `finish()` when it's done. A duration ends each at the
/// latest, so content never stays because nobody said it finished.
@MainActor public final class Presence {
  public enum Phase: Sendable, Hashable {
    case hidden, entering, shown, leaving
    public var isMounted: Bool { self != .hidden }
  }

  /// The longest each animation takes, in seconds. At 0 there's none.
  public struct Durations: Hashable, Sendable {
    public var enter: Double
    public var exit: Double
    public init(enter: Double = 0, exit: Double = 0) {
      self.enter = enter
      self.exit = exit
    }
  }

  public private(set) var phase: Phase
  private unowned let host: any UIHost
  private let durations: () -> Durations
  private let onChange: (Phase) -> Void
  private var timer: Cleanup?

  /// - Parameter onChange: Hears each phase as it starts.
  public init(host: any UIHost, isPresent: Bool = false, durations: @escaping @MainActor () -> Durations,
              onChange: @escaping @MainActor (Phase) -> Void) {
    self.host = host
    self.durations = durations
    self.onChange = onChange
    phase = isPresent ? .shown : .hidden
  }

  /// Shows or hides the content. Shown again while it's leaving, it enters from where it is.
  public func set(_ isPresent: Bool) {
    guard isPresent != (phase == .entering || phase == .shown) else { return }
    start(isPresent ? .entering : .leaving, for: isPresent ? durations().enter : durations().exit)
  }

  /// The animation under way ended. Does nothing when there's none.
  public func finish() {
    switch phase {
    case .entering: move(to: .shown)
    case .leaving: move(to: .hidden)
    case .hidden, .shown: break
    }
  }

  /// Stops waiting, for an owner that's gone.
  public func stop() {
    timer?()
    timer = nil
  }

  private func start(_ next: Phase, for seconds: Double) {
    move(to: next)
    guard phase == next else { return }
    if seconds > 0, seconds.isFinite {
      timer = host.after(seconds) { [weak self] in self?.finish() }
    } else {
      finish()
    }
  }

  private func move(to next: Phase) {
    stop()
    phase = next
    onChange(next)
  }
}
