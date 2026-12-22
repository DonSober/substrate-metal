// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/popover/popover.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. No sheet presentation and no shortcut part.

import CoreGraphics
import Foundation

@MainActor public final class PopoverApi: PopupApi {
  public let popup: Popup
  init(_ context: PrimitiveContext<PopupOptions, PopupState>) { popup = Popup(context, kind: .popover) }
}

@MainActor public struct PopoverSlots {
  public typealias Slots = PopupSlots<PopupState, PopoverApi>
  public let trigger: Slot<PopupState, PopoverApi, PopupTriggerProps> = Slots.trigger()
  public let content = Slots.content()
  public let title = Slots.title()
  public let description = Slots.description()
  public let close = Slots.close()
  public let arrow = Slots.arrow()
}

/// Rich content beside its trigger, like a form or a menu of settings. The rest stays usable, and
/// Tab goes from the trigger through it and on.
@MainActor public let popover = definePrimitive(
  name: "popover",
  state: { PopupState($0, kind: .popover) },
  sync: { (options: PopupOptions, state: inout PopupState) in state.sync(options, kind: .popover) },
  api: PopoverApi.init, slots: PopoverSlots())
