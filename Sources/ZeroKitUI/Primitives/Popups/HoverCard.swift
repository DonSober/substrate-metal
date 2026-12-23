// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/hover-card/hover-card.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit.

import CoreGraphics
import Foundation

@MainActor public final class HoverCardApi: PopupApi {
  public let popup: Popup
  init(_ context: PrimitiveContext<PopupOptions, PopupState>) { popup = Popup(context, kind: .hoverCard) }
}

@MainActor public struct HoverCardSlots {
  public typealias Slots = PopupSlots<PopupState, HoverCardApi>
  /// A link, usually. Pressing it only runs its `onPress`.
  public let trigger: Slot<PopupState, HoverCardApi, PopupTriggerProps> = Slots.trigger(role: .link)
  public let content = Slots.content()
  public let arrow = Slots.arrow()
}

/// A preview of what a link points to, while the pointer or keyboard focus rests on it. The pointer
/// can move into it, and so can Tab.
@MainActor public let hoverCard = definePrimitive(
  name: "hover-card",
  state: { PopupState($0, kind: .hoverCard) },
  sync: { (options: PopupOptions, state: inout PopupState) in state.sync(options, kind: .hoverCard) },
  api: HoverCardApi.init, slots: HoverCardSlots())
