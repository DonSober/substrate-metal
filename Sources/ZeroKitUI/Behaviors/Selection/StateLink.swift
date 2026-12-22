// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/selection/selection-model.ts (its `key` option).
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, as a value that any behavior here can take.

import CoreGraphics
import Foundation

/// Where a behavior keeps a value its owner also sees: a key of a primitive's state, any getter
/// and setter, or storage of its own.
@MainActor public struct StateLink<Value> {
  public let get: @MainActor () -> Value
  public let set: @MainActor (Value) -> Void

  public init(get: @escaping @MainActor () -> Value, set: @escaping @MainActor (Value) -> Void) {
    self.get = get
    self.set = set
  }
  /// A key of a primitive's state: `StateLink(context.store, \.highlighted)`.
  public init<State: Equatable>(_ store: Store<State>, _ key: WritableKeyPath<State, Value>) {
    self.init(get: { store.state[keyPath: key] }, set: { value in store.update { $0[keyPath: key] = value } })
  }
  /// Storage of its own, for a behavior used without a primitive.
  public init(_ value: Value) {
    var value = value
    self.init(get: { value }, set: { value = $0 })
  }
}
