// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/toast/toaster.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Text only, times in seconds, and you place the region that shows it.

import CoreGraphics
import Foundation

/// A button in a toast, like Undo.
public struct ToastButton {
  public var label: String
  /// Whether pressing it closes the toast, once `action` is done.
  public var dismisses: Bool
  /// While it runs the toast stays, and when it throws too.
  public var action: PopupAction?
  public init(_ label: String, dismisses: Bool = true, action: PopupAction? = nil) {
    self.label = label
    self.dismisses = dismisses
    self.action = action
  }
}

/// A toast in the queue. Equal to another when it's the same one, not updated since.
public struct Toast: Identifiable, Equatable {
  public enum Kind: Sendable { case standard, success, error, info, warning, loading }

  /// What a toast can say and do. What an update leaves out stays as it was.
  public struct Options {
    /// Reuses a toast: the one with this ID is updated while it still shows.
    public var id: String?
    public var title: String?
    public var description: String?
    public var kind: Kind?
    /// Seconds it shows while nothing pauses it. The toaster's when nil, and infinite for `loading`.
    public var duration: Double?
    /// Assertive for errors when nil.
    public var priority: AnnouncementPriority?
    /// A button that does something, like Undo.
    public var action: ToastButton?
    /// A button that dismisses it, like Cancel.
    public var cancel: ToastButton?
    /// Whether a swipe or Escape can close it. True when nil.
    public var isDismissible: Bool?
    /// Anything else to draw, like an avatar's name.
    public var data: AnyHashable?
    /// Runs when it closes, with why. Canceling keeps it.
    public var onDismiss: (@MainActor (ChangeDetails) -> Void)?

    public init(_ title: String? = nil, description: String? = nil, kind: Kind? = nil, id: String? = nil,
                duration: Double? = nil, priority: AnnouncementPriority? = nil, action: ToastButton? = nil,
                cancel: ToastButton? = nil, isDismissible: Bool? = nil, data: AnyHashable? = nil,
                onDismiss: (@MainActor (ChangeDetails) -> Void)? = nil) {
      self.id = id
      self.title = title
      self.description = description
      self.kind = kind
      self.duration = duration
      self.priority = priority
      self.action = action
      self.cancel = cancel
      self.isDismissible = isDismissible
      self.data = data
      self.onDismiss = onDismiss
    }
  }

  public let id: String
  public let title: String?
  public let description: String?
  public let kind: Kind
  /// Seconds.
  public let duration: Double
  public let priority: AnnouncementPriority
  public let action: ToastButton?
  public let cancel: ToastButton?
  public let isDismissible: Bool
  public let data: AnyHashable?
  let onDismiss: (@MainActor (ChangeDetails) -> Void)?
  /// Goes up with every update, which announces it again and restarts its time.
  public let version: Int
  /// Higher for newer ones.
  public let order: Int

  init(_ options: Options, id: String, order: Int, after previous: Toast?, defaultDuration: Double) {
    let kind = options.kind ?? previous?.kind ?? .standard
    // A loading toast that becomes a result starts a duration of its own.
    let kept = kind == previous?.kind ? previous : nil
    self.id = id
    self.order = order
    self.kind = kind
    title = options.title ?? previous?.title
    description = options.description ?? previous?.description
    duration = options.duration ?? kept?.duration ?? (kind == .loading ? .infinity : defaultDuration)
    priority = options.priority ?? kept?.priority ?? (kind == .error ? .assertive : .polite)
    action = options.action ?? previous?.action
    cancel = options.cancel ?? previous?.cancel
    isDismissible = options.isDismissible ?? previous?.isDismissible ?? true
    data = options.data ?? previous?.data
    onDismiss = options.onDismiss ?? previous?.onDismiss
    version = (previous?.version ?? 0) + 1
  }

  public static func == (a: Toast, b: Toast) -> Bool { a.id == b.id && a.order == b.order && a.version == b.version }
}

/// A queue of toasts. Holds them and knows nothing of time or focus: the region that shows it runs
/// the timers, only for toasts on screen, so none expires unseen.
@MainActor public final class Toaster {
  public static let shared = Toaster()

  /// Newest first.
  public private(set) var toasts: [Toast] = []
  /// Seconds a toast shows unless it says otherwise.
  public let duration: Double
  private var listeners: [(id: Int, body: Cleanup)] = []
  private var nextListener = 0
  private var made = 0

  public init(duration: Double = 5) { self.duration = duration }

  /// Shows a toast, or updates the one with its ID, and returns that.
  @discardableResult public func show(_ options: Toast.Options) -> String {
    if let id = options.id, update(id, options) { return id }
    made += 1
    let id = options.id ?? "toast-\(made)"
    toasts.insert(Toast(options, id: id, order: made, after: nil, defaultDuration: duration), at: 0)
    notify()
    return id
  }

  @discardableResult public func show(_ title: String, description: String? = nil, kind: Toast.Kind = .standard,
                                      action: ToastButton? = nil) -> String {
    show(Toast.Options(title, description: description, kind: kind, action: action))
  }

  /// Changes a toast that still shows, and restarts its time. False when it closed already, so a
  /// late update never brings it back.
  @discardableResult public func update(_ id: String, _ options: Toast.Options) -> Bool {
    guard let index = toasts.firstIndex(where: { $0.id == id }) else { return false }
    let previous = toasts[index]
    toasts[index] = Toast(options, id: id, order: previous.order, after: previous, defaultDuration: duration)
    notify()
    return true
  }

  /// Shows a loading toast while `work` runs, then turns it into a success or an error. Without a
  /// message for how it ended, the toast closes. One dismissed meanwhile stays closed.
  @discardableResult public func track<Value>(
    _ loading: Toast.Options, success: (@MainActor (Value) -> Toast.Options)? = nil,
    failure: (@MainActor (any Error) -> Toast.Options)? = nil, work: @escaping @MainActor () async throws -> Value
  ) -> String {
    var loading = loading
    loading.kind = .loading
    let id = show(loading)
    Task { @MainActor in
      do {
        let value = try await work()
        settle(id, .success, success?(value))
      } catch {
        settle(id, .error, failure?(error))
      }
    }
    return id
  }

  private func settle(_ id: String, _ kind: Toast.Kind, _ options: Toast.Options?) {
    guard var options else { return dismiss(id) }
    options.kind = kind
    update(id, options)
  }

  public func dismiss(_ id: String) { close(id, reason: .imperative) }
  public func dismissAll() { for toast in toasts { dismiss(toast.id) } }

  /// Returns false when it was closed already or its `onDismiss` canceled.
  @discardableResult public func close(_ id: String, reason: ChangeReason, event: InputEvent? = nil) -> Bool {
    guard let toast = toasts.first(where: { $0.id == id }) else { return false }
    let details = ChangeDetails(reason: reason, event: event)
    toast.onDismiss?(details)
    guard !details.isCanceled else { return false }
    toasts.removeAll { $0.id == id }
    notify()
    return true
  }

  /// Runs `body` whenever a toast is added, updated or closed.
  public func subscribe(_ body: @escaping Cleanup) -> Cleanup {
    nextListener += 1
    let id = nextListener
    listeners.append((id, body))
    return { [weak self] in self?.listeners.removeAll { $0.id == id } }
  }

  private func notify() { for listener in listeners { listener.body() } }
}
