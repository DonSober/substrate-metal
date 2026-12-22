// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/kernel/action.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with async functions in place of Promises, so an action is always pending for a moment.

import Foundation

/// What a button in a dialog or toast runs before it closes that. While it runs the button is
/// pending, and when it throws the dialog or toast stays.
public typealias PopupAction = @MainActor () async throws -> Void

/// Why a button's action failed. Equal only to itself, since errors can't be compared.
public struct PopupActionFailure: Equatable {
  public let error: any Error
  private let id = UUID()
  init(_ error: any Error) { self.error = error }
  public static func == (a: Self, b: Self) -> Bool { a.id == b.id }
}

/// Runs an action after the press that asked for it. `finished` hears why it failed, or nil.
@MainActor func runPopupAction(_ action: @escaping PopupAction, finished: @escaping @MainActor (PopupActionFailure?) -> Void) {
  Task { @MainActor in
    do {
      try await action()
      finished(nil)
    } catch {
      finished(PopupActionFailure(error))
    }
  }
}

/// Says an action is still running once it has for a second, since nothing else tells someone who
/// can't see it. What it did says the rest.
@MainActor final class PopupPendingAnnouncer {
  private unowned let host: any UIHost
  private let message: () -> String
  private var timer: Cleanup?
  private var isPending = false

  init(host: any UIHost, message: @escaping @MainActor () -> String) {
    self.host = host
    self.message = message
  }

  func set(_ pending: Bool) {
    guard pending != isPending else { return }
    isPending = pending
    timer?()
    timer = pending ? host.after(1) { [weak self] in
      guard let self, !message().isEmpty else { return }
      host.announce(message())
    } : nil
  }
}
