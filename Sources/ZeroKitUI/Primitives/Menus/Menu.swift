// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/menu/menu.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. No sheets, and no shortcuts on triggers.

import Foundation

@MainActor public final class MenuApi: MenuTreeApi {
  public let tree: MenuTree
  init(_ context: PrimitiveContext<MenuOptions, MenuState>) { tree = MenuTree(context, kind: .menu) { $0 } }
}

@MainActor public struct MenuSlots {
  typealias Parts = MenuParts<MenuApi>
  public let trigger = Parts.trigger()
  /// Keyed by submenu, "" being the menu itself.
  public let content = Parts.content()
  /// Keyed like the rest by its entry: every kind of item, submenus' included.
  public let item = Parts.item()
  public let indicator = Parts.indicator()
  public let shortcut = Parts.shortcut()
  public let group = Parts.group()
  public let groupLabel = Parts.groupLabel()
  public let separator = Parts.separator()
}

/// A button that opens a list of commands. It opens as it's pressed, and a drag from there chooses
/// the item it ends on. Arrows, typing and hover move the highlight, and submenus open beside their
/// item, by Right, by a press, or by resting the pointer on it.
@MainActor public let menu = definePrimitive(
  name: "menu",
  state: { (options: MenuOptions) in MenuState(options.popup, kind: .menu) },
  sync: { options, state in state.popup.sync(options.popup, kind: .menu) },
  api: MenuApi.init, slots: MenuSlots())
