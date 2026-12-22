// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/kernel/draft.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Read rather than subscribed to: asking for the value is what notices it arrived.

import CoreGraphics
import Foundation

/// Keeps showing what was dropped until the owner's value catches up, so a controlled list never
/// flashes its old order between the drop and its new one. An owner that saves first gets a second; one
/// that kept its old value then shows it again.
@MainActor public final class DraftSettle<Value: Equatable> {
  /// How long an owner's value can take to arrive, in seconds.
  public static var wait: Double { 1 }

  private unowned let host: any UIHost
  private let source: () -> Value
  /// What was dropped, oldest first: a second drop can land before the first's value arrives.
  private var dropped: [Value] = []
  private var before: Value?
  private var timer: Cleanup?

  /// `value` reads the owner's value now.
  public init(host: any UIHost, value: @escaping () -> Value) {
    self.host = host
    source = value
  }

  /// What to show, and what the next change starts from: the last drop while it waits, else the owner's value.
  public var value: Value {
    let now = source()
    guard let last = dropped.last else { return now }
    if now == before { return last }
    // An earlier drop's value came first. The last one's is still to come.
    if let answered = dropped.dropLast().firstIndex(of: now) {
      dropped.removeFirst(answered + 1)
      startWaiting(from: now)
      return last
    }
    stop()
    return now
  }

  /// Shows `value` until the owner's is no longer `before`, the value from before the change was asked
  /// for. An owner that already has it leaves nothing to wait for.
  public func settle(_ value: Value, before: Value) {
    guard source() == before else { return stop() }
    dropped.append(value)
    startWaiting(from: before)
  }

  /// Stops waiting, and shows the owner's value.
  public func stop() {
    timer?()
    timer = nil
    dropped = []
    before = nil
  }

  private func startWaiting(from value: Value) {
    before = value
    timer?()
    timer = host.after(Self.wait) { [weak self] in
      self?.stop()
      self?.host.invalidate()
    }
  }
}
