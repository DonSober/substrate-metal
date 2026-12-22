// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/preferences/preference.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. An enum lists the values, and what was saved is read at once.

import Foundation

/// One value from a fixed list that people choose, like a density, kept in a storage between
/// launches. A saved value that isn't in the list is ignored.
///
/// It follows writes from elsewhere while something subscribes, with the reasons `"restore"` for what
/// it reads back at first and `"storage-sync"` after that.
@MainActor public final class Preference<Value: RawRepresentable & Equatable> where Value.RawValue == String {
  public let defaultValue: Value
  public private(set) var value: Value
  private let storage: (any ValueStorage)?
  private let onChange: (@MainActor (Value, ChangeDetails) -> Void)?
  /// What the storage held when this last read or wrote it.
  private var synced: String?
  private var listeners: [(id: Int, body: @MainActor (Value) -> Void)] = []
  private var nextID = 0
  private var unwatch: Cleanup?

  /// - Parameter onChange: Runs before the value changes. `cancel()` keeps the current one.
  public init(
    default defaultValue: Value, storage: (any ValueStorage)? = nil,
    onChange: (@MainActor (Value, ChangeDetails) -> Void)? = nil
  ) {
    self.defaultValue = defaultValue
    self.storage = storage
    self.onChange = onChange
    synced = storage?.get()
    value = synced.flatMap { Value(rawValue: $0) } ?? defaultValue
  }

  /// Changes the value and saves it. Returns whether it changed.
  @discardableResult public func set(_ next: Value, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    guard next != value else { return false }
    let details = ChangeDetails(reason: reason, event: event)
    onChange?(next, details)
    guard !details.isCanceled else { return false }
    value = next
    // A value read from the storage is already there.
    if reason != "restore", reason != "storage-sync", storage?.set(next.rawValue) == true { synced = next.rawValue }
    for listener in listeners { listener.body(next) }
    return true
  }

  /// Hears every change.
  public func subscribe(_ body: @escaping @MainActor (Value) -> Void) -> Cleanup {
    nextID += 1
    let id = nextID
    listeners.append((id, body))
    if listeners.count == 1, let storage {
      // Catches up with what changed while nothing subscribed.
      sync(storage.get(), reason: "restore")
      unwatch = storage.subscribe { [weak self] in self?.sync($0, reason: "storage-sync") }
    }
    return { [weak self] in
      guard let self else { return }
      listeners.removeAll { $0.id == id }
      if listeners.isEmpty {
        unwatch?()
        unwatch = nil
      }
    }
  }

  private func sync(_ saved: String?, reason: ChangeReason) {
    guard saved != synced else { return }
    synced = saved
    set(saved.flatMap { Value(rawValue: $0) } ?? defaultValue, reason: reason)
  }
}
