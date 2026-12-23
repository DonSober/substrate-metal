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

  public init(_ state: State) { self.state = state }

  @discardableResult public func update(_ body: (inout State) -> Void) -> Bool {
    let old = state
    var next = state
    body(&next)
    guard next != old else { return false }
    state = next
    for listener in listeners { listener.body(old, next) }
    return true
  }

  public func subscribe(_ body: @escaping @MainActor (_ old: State, _ new: State) -> Void) -> Cleanup {
    nextID += 1
    let id = nextID
    listeners.append((id, body))
    return { [weak self] in self?.listeners.removeAll { $0.id == id } }
  }
}
