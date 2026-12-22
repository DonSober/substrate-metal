// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/menubar/menubar.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. One popup serves every menu, so switching moves it to the next trigger with that one's items rather than closing one and opening another. Horizontal only, as on macOS.

import CoreGraphics
import Foundation

/// One menu of a menubar.
public struct MenubarMenu {
  public var key: String
  public var label: String
  /// Can't be opened. It still takes focus, so it can be found.
  public var isDisabled: Bool
  public var entries: [MenuEntry]
  public init(_ key: String, label: String? = nil, isDisabled: Bool = false, _ entries: [MenuEntry]) {
    self.key = key
    self.label = label ?? key
    self.isDisabled = isDisabled
    self.entries = entries
  }
}

public struct MenubarOptions: PopupOptionsProviding {
  public var menus: [MenubarMenu]
  /// Its `open` says whether any menu is, and the payload, which `onPayloadChange` reports, is the
  /// open menu's key.
  public var popup: PopupOptions
  public var label: String?
  /// Whether arrows go around the ends, between the menus and in each.
  public var loops = true
  /// Stops every menu from opening.
  public var isDisabled = false
  public var submenuDelay = 0.1
  /// As in `MenuOptions`, for the items of every menu.
  public var onAction: (@MainActor (String, MenuSelection) -> Void)?
  public var onCheckedChange: (@MainActor (_ key: String, Bool, ChangeDetails) -> Void)?
  public var onValueChange: (@MainActor (_ group: String, String, ChangeDetails) -> Void)?
  public var pendingAnnouncement = "Loading"
  public var shortcuts: ShortcutRegistry?

  public init(_ menus: [MenubarMenu], popup: PopupOptions = PopupOptions(), _ configure: (inout MenubarOptions) -> Void = { _ in }) {
    self.menus = menus
    self.popup = popup
    configure(&self)
  }

  fileprivate var menu: MenuOptions {
    MenuOptions([], popup: popup) {
      $0.loops = loops
      $0.submenuDelay = submenuDelay
      $0.onAction = onAction
      $0.onCheckedChange = onCheckedChange
      $0.onValueChange = onValueChange
      $0.pendingAnnouncement = pendingAnnouncement
      $0.shortcuts = shortcuts
    }
  }
}

@MainActor public final class MenubarApi: MenuTreeApi {
  public let tree: MenuTree
  let roving: RovingFocus
  private let context: PrimitiveContext<MenubarOptions, MenuState>
  private let host: any UIHost
  private var typeahead = Typeahead()
  /// Crossing other triggers on the way to the open menu doesn't switch to them.
  private let aim: SafeArea
  private var pointerOn: String?
  /// Pointing at a disabled trigger closed the open menu. While that trigger keeps focus, the next
  /// one pointed at opens.
  private var held: String?

  init(_ context: PrimitiveContext<MenubarOptions, MenuState>) {
    self.context = context
    host = context.host
    aim = SafeArea(host: context.host)
    tree = MenuTree(context, kind: .menu, options: \.menu) { options in
      options.isDisabled ? [] : options.menus.filter { !$0.isDisabled }.map { MenuTree.Source(key: $0.key, entries: $0.entries) }
    }
    roving = RovingFocus(
      host: host, items: { [unowned context] in
        context.options.menus.map { RovingItem($0.key, isDisabled: context.options.isDisabled || $0.isDisabled) }
      },
      ref: { [unowned context] in context.ref("trigger", $0) }, arrows: { .horizontal },
      loops: { [unowned context] in context.options.loops })
    tree.onSideways = { [weak self] distance, input in self?.step(distance, input) ?? false }
    tree.onEnterMenu = { [weak self] in self?.aim.stop() }
    tree.onDrag = { [weak self] in self?.dragged($0) }
    tree.onChange = { [weak self] isOpen in
      self?.aim.stop()
      if isOpen { self?.held = nil }
    }
  }

  /// The key of the open menu.
  public var openMenu: String? { tree.popup.isOpen ? tree.state.popup.trigger : nil }
  /// Focuses the trigger used last, or the first, as Control-F2 does for the system's menu bar.
  public func focus() { roving.focus() }
  /// Opens a menu by its key.
  @discardableResult public func openMenu(_ key: String) -> Bool { open(key, .first, .imperative, nil) }

  func menu(_ key: String) -> MenubarMenu? { context.options.menus.first { $0.key == key } }
  func isDisabled(_ key: String) -> Bool { context.options.isDisabled || menu(key)?.isDisabled ?? true }
  var label: String? { context.options.label }

  @discardableResult func open(_ key: String, _ focus: MenuTree.Focus, _ reason: ChangeReason, _ event: InputEvent?,
                               opener: PopupOpener? = nil) -> Bool {
    guard !isDisabled(key) else { return false }
    aim.stop()
    held = nil
    roving.remember(key)
    return tree.open(PopupOpenRequest(reason: reason, event: event, opener: opener, trigger: key, payload: key), focus: focus)
  }

  // MARK: Keys

  /// Left and Right in an open menu go to the next one, at its first item.
  private func step(_ distance: Int, _ input: KeyPress) -> Bool {
    let keys = context.options.menus.map(\.key)
    guard let open = openMenu, let index = keys.firstIndex(of: open),
          let next = RovingStep.by(distance).index(from: index, count: keys.count, loops: context.options.loops) else { return false }
    if next != index { go(to: keys[next], .key(input), opens: true) }
    return true
  }

  /// Moves to a trigger, along with the open menu. A disabled one takes focus itself, and the menu closes.
  private func go(to key: String, _ event: InputEvent, opens: Bool) {
    if opens, !isDisabled(key) {
      open(key, .first, .triggerPress, event)
      return
    }
    tree.popup.close(PopupCloseRequest(reason: .submenuSwitch, event: event, focus: .never))
    guard !tree.popup.isOpen else { return }
    roving.focus(key)
  }

  func key(_ input: KeyPress, on key: String) -> Bool {
    if input.key == .escape { held = nil }
    let wasOpen = openMenu == key
    if !input.modifiers.contains(.shift), let move = roving.key(input, on: key) {
      if wasOpen, move.didMove { go(to: move.to, .key(input), opens: true) }
      return true
    }
    guard input.modifiers.isDisjoint(with: [.command, .control, .option]) else { return false }
    if input.key != .space, Typeahead.takes(input), let character = input.characters.first {
      let menus = context.options.menus
      guard let found = typeahead.search(
        character, in: menus.map(\.label), from: menus.firstIndex { $0.key == key }, at: input.time) else { return false }
      go(to: menus[found].key, .key(input), opens: wasOpen)
      return true
    }
    guard input.key == .down || input.key == .up else { return false }
    open(key, input.key == .down ? .first : .last, .triggerPress, .key(input))
    return true
  }

  // MARK: Pointer

  /// The pointer is on a trigger. With a menu open, resting there switches to its own.
  func hover(_ key: String, _ input: PointerInput) {
    guard input.kind != .touch, tree.popup.isOpen || held != nil, openMenu != key else { return }
    pointerOn = key
    if aim.contains(input.location, onRest: { [weak self] in
      if let self, pointerOn == key { hover(key, input) }
    }) { return }
    aim.stop()
    let event = InputEvent.pointer(input)
    if isDisabled(key) {
      go(to: key, event, opens: false)
      if !tree.popup.isOpen { held = key }
      return
    }
    open(key, .content, .triggerHover, event, opener: .pointer)
    tree.openedByHover = tree.press == nil
  }
  func moved(on key: String, _ input: PointerInput) { if aim.isActive { hover(key, input) } }
  func left(_ key: String, _ input: PointerInput) {
    if pointerOn == key { pointerOn = nil }
    guard input.kind != .touch, openMenu == key else { return }
    let content = tree.popup.content
    aim.start(from: input.location, toward: { [host] in host.frame(of: content) }, along: .vertical)
  }
  func blurred(_ key: String) { if held == key { held = nil } }

  /// A press held down from one trigger passes over the others without them hearing of it.
  private func dragged(_ input: PointerInput) {
    guard let press = tree.press, let last = press.trigger else { return }
    let trigger = context.elements("trigger").first { $0.frame.contains(input.location) }?.ref
    if !press.isOffTrigger, trigger != last { left(last.key, input) }
    tree.press?.isOffTrigger = trigger != last
    guard let trigger, trigger != last else { return }
    hover(trigger.key, input)
    if openMenu == trigger.key {
      tree.press?.trigger = trigger
      tree.press?.isOffTrigger = false
    }
  }
}

@MainActor public struct MenubarSlots {
  typealias Parts = MenuParts<MenubarApi>
  /// Around the triggers.
  public let root = Slot<MenuState, MenubarApi, Void>(
    "root", role: { _ in .menuBar }, semantics: { part in
      Semantics {
        $0.label = part.api.label
        $0.orientation = .horizontal
      }
    })
  /// A menu's name in the bar, keyed by the menu. All of them share one Tab stop.
  public let trigger = Slot<MenuState, MenubarApi, Void>(
    "trigger", role: { _ in .menuItem }, focus: { $0.api.roving.policy($0.key) }, semantics: { part in
      Semantics {
        $0.label = part.api.menu(part.key)?.label
        $0.isDisabled = part.api.isDisabled(part.key)
        $0.hasPopup = .menu
        $0.isExpanded = part.api.openMenu == part.key
        if part.state.popup.isMounted, part.state.popup.trigger == part.key { $0.controls = part.ref("content") }
      }
    }, press: { part, event in
      if part.api.openMenu == part.key {
        part.api.popup.close(PopupCloseRequest(reason: .triggerPress, event: event))
      } else {
        part.api.open(part.key, .first, .triggerPress, event)
      }
    }, onKey: { part, input in part.api.key(input, on: part.key) }, onPointer: { part, input in
      let api = part.api
      switch input.phase {
      case .down:
        guard input.button == 0, !input.modifiers.contains(.control), !api.isDisabled(part.key) else { return false }
        api.tree.pressed(part.ref, payload: part.key, input)
        return true
      case .move, .up, .cancel:
        if api.tree.press?.owner == part.ref {
          api.tree.dragged(input)
          return true
        }
        if input.phase == .move { api.moved(on: part.key, input) }
      case .enter: api.hover(part.key, input)
      case .leave: api.left(part.key, input)
      }
      return false
    }, onFocus: { part, input in
      part.api.roving.focusChanged(part.key, input)
      if !input.isFocused { part.api.blurred(part.key) }
    }, bind: { part in
      let (api, key) = (part.api, part.key)
      let leave = api.roving.bind(key)
      let unbind = api.popup.bindTrigger(part.ref, key: key, payload: { key }, isDisabled: { [weak api] in api?.isDisabled(key) ?? true })
      return {
        leave()
        unbind()
      }
    })
  public let content = Parts.content()
  public let item = Parts.item()
  public let indicator = Parts.indicator()
  public let shortcut = Parts.shortcut()
  public let group = Parts.group()
  public let groupLabel = Parts.groupLabel()
  public let separator = Parts.separator()
}

/// Menus in a row, like an app's own. Once one is open, pointing at another or Left and Right switch
/// to it, and a drag from a trigger chooses the item it ends on.
@MainActor public let menubar = definePrimitive(
  name: "menubar",
  state: { (options: MenubarOptions) in MenuState(options.popup, kind: .menu) },
  sync: { options, state in state.popup.sync(options.popup, kind: .menu) },
  api: MenubarApi.init, slots: MenubarSlots())
