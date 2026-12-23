// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/menu/menu-parts.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. One part serves every kind of item, since the data says which it is.

import CoreGraphics
import Foundation

/// An api built on a `MenuTree`, which the slots here call.
@MainActor public protocol MenuTreeApi: PopupApi {
  var tree: MenuTree { get }
}

extension MenuTreeApi {
  public var popup: Popup { tree.popup }
  /// The entries to render in a menu, "" being the menu itself.
  public func entries(in menu: String = "") -> [MenuEntry] { tree.entries(in: menu) }
  /// The menus to render, outermost first.
  public var mounted: [String] { tree.mounted }
  public func position(of menu: String, for size: CGSize, inset: CGFloat = 0) -> PopupPosition? {
    tree.position(of: menu, for: size, inset: inset)
  }
  /// The renderer finished animating a submenu in or out.
  public func animationFinished(in menu: String) { tree.level(menu)?.popup.animationFinished() }
  public func isHighlighted(_ item: String) -> Bool { tree.row(item).map { tree.highlighted(in: $0.level) == item } ?? false }
  public func isChecked(_ item: String) -> Bool { tree.isChecked(item) }
  public func isPending(_ item: String) -> Bool { tree.state.pending.contains(item) }
  /// Why an item's last action failed, until it runs again.
  public func failure(_ item: String) -> PopupActionFailure? { tree.state.failures[item] }
  /// Runs an item as a press on it does, whether the menu is open or not.
  public func activate(_ item: String, event: InputEvent? = nil) { tree.activate(item, event: event) }
  /// Opens a submenu of an open menu, with its item highlighted, as Right does there.
  @discardableResult public func openSubmenu(_ key: String) -> Bool {
    guard let level = tree.row(key).flatMap({ tree.level($0.level) }), level.popup.isOpen else { return false }
    tree.highlight(key, in: level)
    return tree.open(key, focus: .first, reason: .imperative, event: nil)
  }
}

/// The parts of every menu, one builder each. Parts in a menu are keyed: `content` and `arrow` by
/// the submenu, "" being the menu itself, the rest by the entry's own key.
@MainActor enum MenuParts<Api: MenuTreeApi> {
  typealias Part = Slot<MenuState, Api, Void>

  /// Opens the menu as it's pressed. Down and Up open it at its first and last item.
  static func trigger(role: Role = .button) -> Slot<MenuState, Api, PopupTriggerProps> {
    var slot: Slot<MenuState, Api, PopupTriggerProps> = PopupSlots.trigger(role: role)
    func open(_ part: SlotContext<MenuState, Api, PopupTriggerProps>, _ focus: MenuTree.Focus, _ event: InputEvent?) {
      part.api.tree.open(
        PopupOpenRequest(reason: .triggerPress, event: event, trigger: part.key, payload: part.props.payload), focus: focus)
    }
    // Keys and screen readers. A pointer's press never gets here, since it opened on the way down.
    slot.press = { part, event in
      part.props.onPress?(event)
      if part.state.popup.isOpen(from: part.key) {
        part.api.popup.close(PopupCloseRequest(reason: .triggerPress, event: event))
      } else {
        open(part, .first, event)
      }
    }
    slot.onKey = { part, input in
      guard !part.props.isDisabled, input.modifiers.isEmpty, input.key == .down || input.key == .up else { return false }
      open(part, input.key == .down ? .first : .last, .key(input))
      return true
    }
    slot.onPointer = { part, input in
      if input.phase == .down {
        guard input.button == 0, !input.modifiers.contains(.control), !part.props.isDisabled, !part.props.isWrapper else { return false }
        part.props.onPress?(.pointer(input))
        part.api.tree.pressed(part.ref, payload: part.props.payload, input)
        return true
      }
      guard part.api.tree.press?.owner == part.ref else { return false }
      part.api.tree.dragged(input)
      return true
    }
    return slot
  }

  /// A menu. Render one for each of the api's `mounted` keys, above the one before it, at
  /// `position(of:for:inset:)`.
  static func content() -> Part {
    let first: Part = PopupSlots.content()
    var slot = first
    slot.present = { $0.state.menu($0.key)?.isMounted ?? false }
    slot.semantics = { part in
      if part.key.isEmpty { return first.semantics(part) }
      return Semantics { $0.labelledBy = part.ref("item", part.key) }
    }
    slot.onKey = { part, input in
      // An item passed on what it had no use for.
      part.host.focused == part.ref && part.api.tree.key(input, in: part.key)
    }
    slot.onPointer = { part, input in
      switch input.phase {
      case .move: part.api.tree.moved(in: part.key, input)
      case .enter: part.api.tree.entered(part.key)
      case .leave: part.api.tree.left(menu: part.key, input)
      default: break
      }
      return false
    }
    slot.bind = { $0.api.tree.level($0.key)?.popup.bindContent() }
    // A submenu has its own phase.
    slot.transition = { part in
      guard let menu = part.state.menu(part.key), let level = part.api.tree.level(part.key) else { return nil }
      return Transition(phase: menu.phase, durations: level.popup.options.animation)
    }
    return slot
  }

  /// Any item: a command, a checkbox, a radio option, by its group's `itemKey`, or what opens a submenu.
  static func item() -> Part {
    Slot("item", role: { part in
      switch part.api.tree.row(part.key)?.kind {
      case .checkbox: .menuItemCheckbox
      case .radio: .menuItemRadio
      default: .menuItem
      }
    }, focus: { _ in .programmatic }, semantics: { part in
      let tree = part.api.tree
      return Semantics {
        guard let row = tree.row(part.key) else { return }
        let isPending = part.state.pending.contains(part.key)
        $0.label = row.label
        $0.isDisabled = row.isDisabled || isPending
        $0.isBusy = isPending
        $0.position = row.index + 1
        $0.setSize = tree.itemKeys(in: row.level).count
        switch row.kind {
        case .item(let item): $0.shortcut = item.shortcut.map(formatShortcut)
        case .checkbox, .radio: $0.checked = tree.isChecked(part.key) ? .on : .off
        case .submenu:
          let submenu = part.state.submenus[part.key]
          $0.hasPopup = .menu
          $0.isExpanded = submenu?.open ?? false
          if submenu?.isMounted == true { $0.controls = part.ref("content", part.key) }
        }
      }
    }, press: { part, event in part.api.tree.activate(part.key, event: event) }, onKey: { part, input in
      part.api.tree.row(part.key).map { part.api.tree.key(input, in: $0.level) } ?? false
    }, onPointer: { part, input in
      if input.phase == .move { part.api.tree.moved(on: part.key, input) }
      if input.phase == .leave { part.api.tree.left(part.key, input) }
      return false
    }, onFocus: { part, input in
      if input.isFocused { part.api.tree.focused(part.key) }
    }, bind: { part in
      part.api.tree.bound(part.key)
      return nil
    })
  }

  /// The check or dot in a checkbox or radio item, while that's on.
  static func indicator() -> Part {
    Slot("indicator", present: { $0.api.tree.isChecked($0.key) }, semantics: { _ in Semantics { $0.isHidden = true } })
  }
  /// The item's shortcut, for the eye only: the item itself says it.
  static func shortcut() -> Part { Slot("shortcut", semantics: { _ in Semantics { $0.isHidden = true } }) }
  /// Around the items of a group or radio group.
  static func group() -> Part {
    Slot("group", role: { _ in .group }, semantics: { part in
      Semantics { $0.label = part.api.tree.label(ofGroup: part.key) }
    })
  }
  /// A group's heading. The group already says it.
  static func groupLabel() -> Part { Slot("groupLabel", semantics: { _ in Semantics { $0.isHidden = true } }) }
  static func separator() -> Part {
    Slot("separator", role: { _ in .separator }, semantics: { _ in Semantics { $0.orientation = .horizontal } })
  }
}
