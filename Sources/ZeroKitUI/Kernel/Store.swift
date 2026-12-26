// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/kernel.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with a UIHost in place of the DOM.

import CoreGraphics
import Foundation

/// A primitive's state. Listeners hear a write only when it changed something.
@MainActor public final class Store<State: Equatable> {
  public private(set) var state: State
  private var listeners: [(id: Int, body: @MainActor (_ old: State, _ new: State) -> Void)] = []
  private var nextID = 0
  /// Writes not yet told to the listeners, oldest first.
  private var unheard: [(old: State, new: State)] = []
  /// The write being told, who hears it, and how many of them have.
  private var telling: (old: State, new: State, ids: [Int], heard: Int)?

  public init(_ state: State) { self.state = state }

  /// Every listener has heard the write when this returns, and each hears writes in the order they were made.
  ///
  /// A listener may write. The listeners after it then hear the write it answered, and all of them its own, before
  /// its next line runs. So a flag it holds up around the write is still up when its own listener hears of it, and
  /// no listener is handed the newer state first and the older one last.
  @discardableResult public func update(_ body: (inout State) -> Void) -> Bool {
    let old = state
    var next = state
    body(&next)
    guard next != old else { return false }
    state = next
    unheard.append((old, next))
    tell()
    return true
  }

  /// Tells every write that hasn't been told. A listener's write calls it while the write it answered is still
  /// being told: it goes on from the listener after that one, and the call that was telling finds nothing left.
  private func tell() {
    while true {
      if telling == nil {
        guard !unheard.isEmpty else { return }
        let change = unheard.removeFirst()
        telling = (change.old, change.new, listeners.map(\.id), 0)
      }
      while let now = telling, now.heard < now.ids.count {
        telling?.heard += 1
        let id = now.ids[now.heard]
        // One that an earlier listener just stopped isn't called.
        if let listener = listeners.first(where: { $0.id == id }) { listener.body(now.old, now.new) }
      }
      telling = nil
    }
  }

  /// `body` hears each write that changed something, with the state before it and after. `state` may be newer than
  /// what it's handed, when a listener before it wrote. See `update` for what a listener that writes can count on.
  public func subscribe(_ body: @escaping @MainActor (_ old: State, _ new: State) -> Void) -> Cleanup {
    nextID += 1
    let id = nextID
    listeners.append((id, body))
    return { [weak self] in self?.listeners.removeAll { $0.id == id } }
  }
}
