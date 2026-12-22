// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/storage/storage.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with UserDefaults in place of the browser's storages.

import Foundation

/// Where one value is kept between launches.
@MainActor public protocol ValueStorage: AnyObject {
  /// The saved value, or nil when nothing is saved.
  func get() -> String?
  /// Saves a value, or removes it with nil. Returns whether it could.
  @discardableResult func set(_ value: String?) -> Bool
  /// Hears the value change, whoever wrote it.
  func subscribe(_ listener: @escaping @MainActor (String?) -> Void) -> Cleanup
}

/// A value kept in `UserDefaults` under a key. It hears writes from anywhere in the app.
@MainActor public final class DefaultsStorage: ValueStorage {
  public let key: String
  private let defaults: UserDefaults

  public init(_ key: String, defaults: UserDefaults = .standard) {
    self.key = key
    self.defaults = defaults
  }

  public func get() -> String? { defaults.string(forKey: key) }

  @discardableResult public func set(_ value: String?) -> Bool {
    if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
    return true
  }

  public func subscribe(_ listener: @escaping @MainActor (String?) -> Void) -> Cleanup {
    var last = get()
    let check: @MainActor () -> Void = { [weak self] in
      // The notification names no key, so compare.
      guard let self, get() != last else { return }
      last = get()
      listener(last)
    }
    let token = NotificationCenter.default.addObserver(
      forName: UserDefaults.didChangeNotification, object: defaults, queue: .main
    ) { _ in MainActor.assumeIsolated(check) }
    return { NotificationCenter.default.removeObserver(token) }
  }
}
