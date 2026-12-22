// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/preferences/color-scheme.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. The host says what the system shows, since it always knows.

import Foundation

/// The app's color scheme: what was chosen, what the system shows, and what that comes to.
///
/// The adapter calls `setSystem` with the system's appearance when it starts and when it changes.
@MainActor public final class ColorScheme {
  public enum Choice: String, Sendable, CaseIterable { case system, light, dark }
  public enum Appearance: String, Sendable { case light, dark }
  public struct State: Hashable, Sendable {
    public var choice: Choice
    public var system: Appearance
    /// What shows.
    public var resolved: Appearance {
      switch choice {
      case .system: system
      case .light: .light
      case .dark: .dark
      }
    }
  }

  private let preference: Preference<Choice>
  private let store: Store<State>
  private var listeners = 0
  private var unfollow: Cleanup?

  /// - Parameter onChange: Runs before the choice changes. `cancel()` keeps the current one.
  public init(
    default choice: Choice = .system, system: Appearance = .light, storage: (any ValueStorage)? = nil,
    onChange: (@MainActor (Choice, ChangeDetails) -> Void)? = nil
  ) {
    preference = Preference(default: choice, storage: storage, onChange: onChange)
    store = Store(State(choice: preference.value, system: system))
  }

  public var state: State { store.state }

  /// Chooses a scheme and saves it. Returns whether it changed.
  @discardableResult public func set(_ choice: Choice, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    guard preference.set(choice, reason: reason, event: event) else { return false }
    store.update { $0.choice = choice }
    return true
  }

  /// The system's appearance, from the adapter.
  public func setSystem(_ appearance: Appearance) { store.update { $0.system = appearance } }

  /// Hears every change, to the choice or the system.
  public func subscribe(_ body: @escaping @MainActor (State) -> Void) -> Cleanup {
    let unsubscribe = store.subscribe { _, next in body(next) }
    listeners += 1
    if listeners == 1 {
      // The choice's first subscriber reads back what was saved meanwhile.
      unfollow = preference.subscribe { [store] choice in store.update { $0.choice = choice } }
      store.update { $0.choice = preference.value }
    }
    var isDone = false
    return { [weak self] in
      guard !isDone else { return }
      isDone = true
      unsubscribe()
      guard let self else { return }
      listeners -= 1
      if listeners == 0 {
        unfollow?()
        unfollow = nil
      }
    }
  }
}
