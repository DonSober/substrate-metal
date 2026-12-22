// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/focus/focus-recovery.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Parts of one item share its key, which tells whether
// focus was inside it.

import Foundation

/// Sends focus somewhere sensible when the part that holds it leaves the tree, like a deleted row
/// or an item in a branch that collapses, so someone at the keyboard keeps their place.
@MainActor public final class FocusRecovery {
  /// A bound part that left with focus.
  public struct Lost: Hashable, Sendable {
    public var ref: PartRef
    /// The part that had focus: `ref`, or another of the same item, like a button in the row.
    public var focused: PartRef
  }

  private unowned let host: any UIHost
  private let fallback: @MainActor (Lost) -> PartRef?

  /// - Parameter fallback: The part to focus instead, or nil to let focus go.
  public init(host: any UIHost, fallback: @escaping @MainActor (Lost) -> PartRef?) {
    self.host = host
    self.fallback = fallback
  }

  /// Watches a part. Call it from the slot's `bind` and return its cleanup.
  public func bind(_ ref: PartRef) -> Cleanup {
    { [weak self] in self?.left(ref) }
  }

  private func left(_ ref: PartRef) {
    // The host still names the removed part as focused while it unbinds. If something else took
    // focus first, or the part was only drawn again, there's nothing to recover.
    guard let focused = host.focused, host.part(focused) == nil,
          focused == ref || (!ref.key.isEmpty && focused.instance == ref.instance && focused.key == ref.key)
    else { return }
    if let target = fallback(Lost(ref: ref, focused: focused)) { host.focus(target) }
  }
}
