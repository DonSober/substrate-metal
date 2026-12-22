// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/menu/menu-api.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. The part a press starts on hears the whole drag, so a drag finds the items under the pointer itself.

import CoreGraphics
import Foundation

extension MenuTree {
  // MARK: Keys

  /// A key pressed in a menu, on an item or on the menu itself. Returns false for one it leaves
  /// alone: Escape, which the popup takes, and shortcuts.
  func key(_ input: KeyPress, in menu: String) -> Bool {
    guard let level = level(menu), level.popup.isOpen else { return false }
    if input.key == .tab { return popup.contentKey(input) }
    let current = (host.focused.flatMap { $0 == item($0.key) ? $0.key : nil } ?? highlighted(in: menu)).flatMap(row)
    if let step = Listbox.step(for: input) ?? Self.ends[input.key] {
      move(step, from: current, in: level)
      return true
    }
    guard input.modifiers.isDisjoint(with: [.command, .control, .option]) else { return false }
    let event = InputEvent.key(input)
    switch input.key {
    case .left, .right:
      let isForward = (input.key == .right) != (host.layoutDirection == .rightToLeft)
      if isForward, let current, current.submenu != nil, !current.isDisabled {
        open(current.key, focus: .first, reason: .triggerPress, event: event)
      } else if !isForward, level !== root {
        level.popup.close(PopupCloseRequest(reason: .escapeKey, event: event))
      } else {
        return onSideways(isForward ? 1 : -1, input)
      }
      return true
    case .enter, .space:
      // Space goes on with a search only while that still finds something.
      if input.key == .space, level.typeahead.isActive(at: input.time) {
        if search(" ", from: current, in: level, at: input.time) { return true }
        level.typeahead.reset()
      }
      if let current, !input.isRepeat { activate(current.key, event: event) }
      return true
    default:
      guard Typeahead.takes(input), let character = input.characters.first else { return false }
      _ = search(character, from: current, in: level, at: input.time)
      return true
    }
  }
  private static let ends: [Key: Listbox.Step] = [.home: .first, .end: .last]

  private func move(_ step: Listbox.Step, from current: Row?, in level: Level) {
    let keys = itemKeys(in: level.key)
    guard !keys.isEmpty else { return }
    let last = keys.count - 1
    let to: Int
    switch step {
    case .first: to = 0
    case .last: to = last
    // A page is the whole menu.
    case .by(let distance) where abs(distance) > 1: to = distance > 0 ? last : 0
    case .by(let distance):
      let next = current.map { $0.index + distance } ?? (distance > 0 ? 0 : last)
      to = options.loops ? (next + keys.count) % keys.count : min(max(next, 0), last)
    }
    highlight(keys[to], in: level, scrolls: true)
  }

  private func search(_ character: Character, from current: Row?, in level: Level, at time: Double) -> Bool {
    let keys = itemKeys(in: level.key)
    guard let found = level.typeahead.search(character, in: keys.map { row($0)?.label ?? "" }, from: current?.index, at: time) else {
      return false
    }
    highlight(keys[found], in: level, scrolls: true)
    return true
  }

  // MARK: Hover

  /// The pointer moved on an item.
  func moved(on key: String, _ input: PointerInput) {
    guard input.kind != .touch, let row = row(key), let level = level(row.level), level.popup.isOpen else { return }
    let isStill = level.pointer == input.location
    level.pointer = input.location
    if isStill, state.highlighted[level.key] != nil { return }
    hover(row, in: level, input)
  }

  private func hover(_ row: Row, in level: Level, _ input: PointerInput) {
    guard level.popup.isOpen else { return }
    let event = InputEvent.pointer(input)
    if let open = openSubmenu(of: level), open.key != row.key {
      // On its way to the open submenu. Once it rests, what it rests on counts, though it hasn't
      // moved since.
      if level.safeArea.contains(input.location, onRest: { [weak self, weak level] in
        if let level { self?.hover(row, in: level, input) }
      }) { return }
      level.safeArea.stop()
      closeSubmenu(of: level, .submenuSwitch, event)
    }
    if state.highlighted[level.key] != row.key || host.focused != item(row.key) { highlight(row.key, in: level) }
    level.opening?()
    level.opening = nil
    guard row.submenu != nil, !row.isDisabled else { return }
    level.opening = host.after(options.submenuDelay) { [weak self] in
      self?.open(row.key, focus: .content, reason: .triggerHover, event: event, opener: .hover)
    }
  }

  func left(_ key: String, _ input: PointerInput) {
    guard input.kind != .touch, let row = row(key), let level = level(row.level), row.submenu != nil else { return }
    if let open = openSubmenu(of: level), open.key == key {
      let content = open.popup.content
      level.safeArea.start(from: input.location, toward: { [host] in host.frame(of: content) })
    } else {
      level.opening?()
      level.opening = nil
    }
  }

  func moved(in menu: String, _ input: PointerInput) { if input.kind != .touch { level(menu)?.pointer = input.location } }
  func entered(_ menu: String) {
    level(menu).flatMap(parent)?.safeArea.stop()
    onEnterMenu()
  }
  func left(menu: String, _ input: PointerInput) {
    // The content can move away from a pointer that's still.
    guard input.kind != .touch, let level = level(menu), level.popup.isOpen, level.pointer != input.location else { return }
    // On its way into a submenu, or in one, the item that opened it stays highlighted.
    guard openSubmenu(of: level) == nil, highlighted(in: menu) != nil else { return }
    highlight(nil, in: level)
  }

  // MARK: Presses

  /// A press held down from a trigger or a context menu's area, which can end on an item.
  struct Press {
    var start: PointerInput
    /// The part that hears the drag.
    var owner: PartRef
    /// The trigger of the menu that's open now. Nil for an area.
    var trigger: PartRef?
    /// Whether it opened the menu, so its release may choose an item or close it again.
    var opens: Bool
    /// What the pointer is over.
    var item: String?
    var menu: String?
    var isOffTrigger = false
  }

  /// The primary button went down on a trigger: the menu opens at once, as macOS menus do.
  func pressed(_ trigger: PartRef, payload: AnyHashable?, _ input: PointerInput) {
    let event = InputEvent.pointer(input)
    let opens = !state.popup.isOpen(from: trigger.key)
    if opens {
      open(PopupOpenRequest(reason: .triggerPress, event: event, trigger: trigger.key, payload: payload), focus: .content)
    } else if openedByHover {
      // The press moved focus to the trigger.
      highlight(highlighted(), in: root)
    } else {
      popup.close(PopupCloseRequest(reason: .triggerPress, event: event))
    }
    openedByHover = false
    press = Press(start: input, owner: trigger, trigger: trigger, opens: opens)
  }

  func dragged(_ input: PointerInput) {
    switch input.phase {
    case .move:
      follow(input)
      onDrag(input)
    case .up:
      let last = press
      press = nil
      if let last, last.opens { released(last, input) }
    case .cancel:
      if press?.opens == true { popup.close(PopupCloseRequest(reason: "trigger-release", event: .pointer(input))) }
      press = nil
    case .down, .enter, .leave: break
    }
  }

  /// Hovers what's under a pointer that's held down, which the parts there don't hear of.
  private func follow(_ input: PointerInput) {
    guard press != nil else { return }
    let hit = hit(input.location)
    if let old = press?.item, old != hit?.item { left(old, input) }
    if let old = press?.menu, old != hit?.menu { left(menu: old, input) }
    if let menu = hit?.menu, menu != press?.menu { entered(menu) }
    press?.item = hit?.item
    press?.menu = hit?.menu
    if let item = hit?.item { moved(on: item, input) } else if let menu = hit?.menu { moved(in: menu, input) }
  }

  /// A quick click never chooses anything, even when the menu opened over the trigger.
  private func released(_ press: Press, _ input: PointerInput) {
    let start = press.start
    let isOnTrigger = press.trigger.flatMap(host.frame(of:))?.contains(input.location) ?? false
    let hasMoved = hypot(input.location.x - start.location.x, input.location.y - start.location.y) > 4
    guard input.time - start.time >= 0.2, hasMoved || press.trigger != nil && !isOnTrigger else { return }
    let hit = hit(input.location)
    if let key = hit?.item {
      if row(key)?.submenu == nil { activate(key, event: .pointer(input)) }
    } else if !isOnTrigger, hit == nil {
      popup.close(PopupCloseRequest(reason: "trigger-release", event: .pointer(input)))
    }
  }

  /// The open menu at a point, and its item there.
  private func hit(_ point: CGPoint) -> (menu: String, item: String?)? {
    let menu = mounted.last { key in
      state.menu(key)?.open == true && host.frame(of: content(key))?.contains(point) == true
    }
    return menu.map { menu in (menu, itemKeys(in: menu).first { host.frame(of: item($0))?.contains(point) == true }) }
  }
}
