// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/separator/separator.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit.

public struct SeparatorOptions {
  public var orientation: Axis
  /// Only for the eye, so VoiceOver skips it.
  public var isDecorative: Bool
  public init(_ orientation: Axis = .horizontal, isDecorative: Bool = false) {
    self.orientation = orientation
    self.isDecorative = isDecorative
  }
}

public struct SeparatorState: Equatable {
  public internal(set) var orientation = Axis.horizontal
  public internal(set) var isDecorative = false
}

@MainActor public struct SeparatorSlots {
  public let root = Slot<SeparatorState, Void, Void>(
    "root", role: { $0.state.isDecorative ? nil : .separator },
    semantics: { part in
      Semantics {
        if part.state.isDecorative { $0.isHidden = true } else { $0.orientation = part.state.orientation }
      }
    })
}

@MainActor public let separator = definePrimitive(
  name: "separator",
  state: { (_: SeparatorOptions) in SeparatorState() },
  sync: { (options: SeparatorOptions, state: inout SeparatorState) in
    state.orientation = options.orientation
    state.isDecorative = options.isDecorative
  },
  api: { _ in () }, slots: SeparatorSlots())
