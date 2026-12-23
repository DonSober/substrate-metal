// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/menu/menu.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Menus always come from data, and submenus are part of the menu they're in.

import Foundation

/// A command. Its key names its part and is what `onAction` hears. Keys are unique in the whole
/// menu, submenus included, and in a menubar across all its menus.
public struct MenuItem {
  public var key: String
  /// The text shown, and found by typing.
  public var label: String
  /// Keys like `"mod+c"`, shown beside it. The menu runs them when its options hold a `ShortcutRegistry`.
  public var shortcut: String?
  /// Can't be chosen. The highlight still goes there, as in every macOS or web menu of commands.
  public var isDisabled: Bool
  public var isDestructive: Bool
  public var closesOnSelect: Bool
  /// Runs before the menu's `onAction`.
  public var onSelect: (@MainActor (MenuSelection) -> Void)?
  public init(_ key: String, label: String? = nil, shortcut: String? = nil, isDisabled: Bool = false,
              isDestructive: Bool = false, closesOnSelect: Bool = true, onSelect: (@MainActor (MenuSelection) -> Void)? = nil) {
    self.key = key
    self.label = label ?? key
    self.shortcut = shortcut
    self.isDisabled = isDisabled
    self.isDestructive = isDestructive
    self.closesOnSelect = closesOnSelect
    self.onSelect = onSelect
  }
}

/// An option to turn on or off.
public struct MenuCheckbox {
  public var key: String
  public var label: String
  public var checked: Control<Bool>
  public var isDisabled: Bool
  public var closesOnSelect: Bool
  public init(_ key: String, label: String? = nil, checked: Control<Bool> = Control(initial: false),
              isDisabled: Bool = false, closesOnSelect: Bool = false) {
    self.key = key
    self.label = label ?? key
    self.checked = checked
    self.isDisabled = isDisabled
    self.closesOnSelect = closesOnSelect
  }
}

/// Options of which one is chosen.
public struct MenuRadioGroup {
  public var key: String
  public var label: String?
  public var value: Control<String?>
  /// Their keys are the values. Two groups may share some.
  public var items: [ListItem]
  public var closesOnSelect: Bool
  public init(_ key: String, label: String? = nil, value: Control<String?> = Control(initial: nil),
              closesOnSelect: Bool = false, items: [ListItem]) {
    self.key = key
    self.label = label
    self.value = value
    self.closesOnSelect = closesOnSelect
    self.items = items
  }
  /// The key of an option's part.
  public func itemKey(_ value: String) -> String { "\(key).\(value)" }
}

/// Entries under a heading, which names them.
public struct MenuGroup {
  public var key: String
  public var label: String?
  public var entries: [MenuEntry]
  public init(_ key: String, label: String? = nil, _ entries: [MenuEntry]) {
    self.key = key
    self.label = label
    self.entries = entries
  }
}

/// A menu that opens beside its item. Its key names both.
public struct MenuSubmenu {
  public var key: String
  public var label: String
  public var isDisabled: Bool
  public var entries: [MenuEntry]
  public init(_ key: String, label: String? = nil, isDisabled: Bool = false, _ entries: [MenuEntry]) {
    self.key = key
    self.label = label ?? key
    self.isDisabled = isDisabled
    self.entries = entries
  }
}

/// One entry of a menu's data.
public enum MenuEntry {
  case item(MenuItem)
  case checkbox(MenuCheckbox)
  case radioGroup(MenuRadioGroup)
  case group(MenuGroup)
  case submenu(MenuSubmenu)
  case separator
}

/// What an item's `onSelect` and a menu's `onAction` receive.
@MainActor public final class MenuSelection {
  /// The click or key press that ran the item. Nil when code did.
  public let event: InputEvent?
  public let source: ChangeSource
  public private(set) var isCanceled = false
  private(set) var actions: [PopupAction] = []
  init(event: InputEvent?) {
    self.event = event
    source = event?.source ?? .programmatic
  }
  /// Keeps the menu open. From `onSelect`, it also keeps `onAction` from hearing of the item.
  public func cancel() { isCanceled = true }
  /// Runs something that takes time. The item is pending, and the menu open, until it's done. When
  /// it throws the menu stays open, with the error on the item until its next try.
  public func run(_ action: @escaping PopupAction) { actions.append(action) }
}

/// What every kind of menu takes.
public struct MenuOptions: PopupOptionsProviding {
  /// How it opens and where. `initialFocus` other than `.automatic` replaces the menu's own choice.
  public var popup: PopupOptions
  /// The menu, given the payload it opened with, like the row it's for. Read again when the options
  /// or the payload change.
  public var entries: @MainActor (AnyHashable?) -> [MenuEntry]
  /// Whether arrows go around the ends.
  public var loops = true
  /// Runs when the highlight of the menu itself moves, or goes.
  public var onHighlight: (@MainActor (String?) -> Void)?
  /// Seconds the pointer rests on a submenu's item before that opens.
  public var submenuDelay = 0.1
  /// Runs for every command, submenus' included, after its own `onSelect`.
  public var onAction: (@MainActor (String, MenuSelection) -> Void)?
  /// Runs for every checkbox, after its own `onChange`. Either can cancel.
  public var onCheckedChange: (@MainActor (_ key: String, Bool, ChangeDetails) -> Void)?
  /// Runs for every radio group, the same way.
  public var onValueChange: (@MainActor (_ group: String, String, ChangeDetails) -> Void)?
  /// Spoken once an item has been pending for a second. Empty says nothing.
  public var pendingAnnouncement = "Loading"
  /// Where the items' shortcuts run, whether the menu is open or not. Nil only shows them.
  public var shortcuts: ShortcutRegistry?

  public init(_ entries: [MenuEntry], popup: PopupOptions = PopupOptions(), _ configure: (inout MenuOptions) -> Void = { _ in }) {
    self.init(entries: { _ in entries }, popup: popup, configure)
  }
  public init(entries: @escaping @MainActor (AnyHashable?) -> [MenuEntry], popup: PopupOptions = PopupOptions(),
              _ configure: (inout MenuOptions) -> Void = { _ in }) {
    self.entries = entries
    self.popup = popup
    configure(&self)
  }
}

public struct MenuState: PopupStateProviding {
  /// The menu itself. In a menubar, `popup.trigger` is the menu that's open.
  public var popup: PopupState
  /// Every submenu that has been open, by key.
  public internal(set) var submenus: [String: PopupState] = [:]
  /// The highlighted item of each open menu, by the submenu's key, and "" for the menu itself.
  public internal(set) var highlighted: [String: String] = [:]
  /// What checkboxes and radio groups that aren't controlled were changed to.
  public internal(set) var checked: [String: Bool] = [:]
  public internal(set) var chosen: [String: String] = [:]
  /// Items whose action is still running.
  public internal(set) var pending: Set<String> = []
  /// Why an item's last action failed.
  public internal(set) var failures: [String: PopupActionFailure] = [:]

  @MainActor init(_ options: PopupOptions, kind: PopupKind) { popup = PopupState(options, kind: kind) }
  /// The state of the menu with this key, "" being the menu itself. Nil for a submenu that never opened.
  public func menu(_ key: String) -> PopupState? { key.isEmpty ? popup : submenus[key] }
}
