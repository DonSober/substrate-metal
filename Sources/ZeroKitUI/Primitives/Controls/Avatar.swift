// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/avatar/{avatar,image-status}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. There's no image element to watch, so the app's `load` fetches
// the picture, and drawing it is the app's too.

/// Where an avatar's picture is.
public enum AvatarStatus: Sendable, Hashable {
  /// There's no picture to load.
  case idle
  case loading, loaded, failed
}

public struct AvatarOptions {
  /// Names the picture, like its URL. A new one loads again. Nil shows the fallback.
  public var source: String?
  /// Fetches and keeps the picture for a source, and throws when it can't.
  public var load: @MainActor (String) async throws -> Void
  /// Whose it is, which VoiceOver says.
  public var label: String?
  /// How long to wait before the fallback shows, in seconds, so a fast picture doesn't flash it.
  public var fallbackDelay = 0.0
  public var onStatusChange: (@MainActor (AvatarStatus) -> Void)?
  public init(source: String? = nil, load: @escaping @MainActor (String) async throws -> Void = { _ in },
              _ configure: (inout AvatarOptions) -> Void = { _ in }) {
    self.source = source
    self.load = load
    configure(&self)
  }
}

public struct AvatarState: Equatable {
  public internal(set) var status = AvatarStatus.idle
  var isWaiting = false
  var label: String?
}

@MainActor public final class AvatarApi {
  private let context: PrimitiveContext<AvatarOptions, AvatarState>
  private var source: String?
  /// Counts loads, so one that finishes late says nothing.
  private var generation = 0
  private var delay: Cleanup?

  init(_ context: PrimitiveContext<AvatarOptions, AvatarState>) {
    self.context = context
    context.onOptions { [weak self] _ in self?.follow() }
    context.onDestroy { [weak self] in
      self?.generation += 1
      self?.delay?()
    }
    follow()
  }

  public var status: AvatarStatus { context.state.status }

  private func follow() {
    let next = context.options.source
    guard next != source || (next != nil && status == .idle) else { return }
    source = next
    generation += 1
    delay?()
    delay = nil
    let seconds = context.options.fallbackDelay
    context.store.update { $0.isWaiting = seconds > 0 && next != nil }
    if seconds > 0, next != nil {
      delay = context.host.after(seconds) { [weak self] in self?.context.store.update { $0.isWaiting = false } }
    }
    guard let next else { return report(.idle) }
    report(.loading)
    let started = generation, load = context.options.load
    Task { [weak self] in
      let result: AvatarStatus
      do {
        try await load(next)
        result = .loaded
      } catch {
        result = .failed
      }
      guard let self, generation == started else { return }
      report(result)
      context.host.invalidate()
    }
  }

  private func report(_ status: AvatarStatus) {
    guard status != self.status else { return }
    context.store.update { $0.status = status }
    context.options.onStatusChange?(status)
  }
}

@MainActor public struct AvatarSlots {
  public typealias AvatarSlot = Slot<AvatarState, AvatarApi, Void>
  public let root = AvatarSlot(
    "root", role: { $0.state.label == nil ? nil : .image },
    semantics: { part in Semantics { $0.label = part.state.label } })
  /// The picture, once it has loaded.
  public let image = AvatarSlot("image", present: { $0.state.status == .loaded },
                                semantics: { _ in Semantics { $0.isHidden = true } })
  /// What stands in for it, like initials.
  public let fallback = AvatarSlot("fallback", present: { $0.state.status != .loaded && !$0.state.isWaiting },
                                   semantics: { _ in Semantics { $0.isHidden = true } })
}

@MainActor public let avatar = definePrimitive(
  name: "avatar",
  state: { (_: AvatarOptions) in AvatarState() },
  sync: { (options: AvatarOptions, state: inout AvatarState) in state.label = options.label },
  api: AvatarApi.init, slots: AvatarSlots())
