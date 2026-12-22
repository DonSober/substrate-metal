// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/platform/platform.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Command is always `mod`, as on every Apple platform, and hints aren't
// wrapped in direction marks, since they are drawn as runs of their own.

import Foundation

/// The keys of one shortcut.
///
/// Read from text like `"mod+shift+k"`: parts joined with `+` in any order and case, where `mod`,
/// `cmd` and `command` are Command. `parse` also takes several for one action with a space
/// between, like `"delete backspace"`.
public struct Shortcut: Hashable, Sendable {
  public var modifiers: Modifiers
  public var key: Key
  public init(_ modifiers: Modifiers = [], _ key: Key) {
    self.modifiers = modifiers
    self.key = key
  }

  /// Nil when the text names no key.
  public init?(_ text: String) {
    var parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false).map(String.init)
    // "mod++" is Command and the plus key.
    if parts.count > 1, parts.suffix(2) == ["", ""] { parts.replaceSubrange((parts.count - 2)..., with: ["+"]) }
    guard let last = parts.last, let key = Self.key(last) else { return nil }
    var modifiers: Modifiers = []
    for part in parts.dropLast() {
      guard let modifier = Self.modifierNames[part] else { return nil }
      modifiers.insert(modifier)
    }
    self.init(modifiers, key)
  }

  /// Every shortcut in a text, leaving out what can't be read.
  public static func parse(_ text: String) -> [Shortcut] {
    text.split(whereSeparator: \.isWhitespace).compactMap { Shortcut(String($0)) }
  }

  /// Whether a key press is this shortcut. Modifiers must match exactly, except that a symbol
  /// matches however the layout types it, like "?" on Shift and "/".
  public func matches(_ input: KeyPress) -> Bool {
    guard input.modifiers.symmetricDifference(modifiers).subtracting(.shift).isEmpty else { return false }
    let hasSameShift = input.modifiers.contains(.shift) == modifiers.contains(.shift)
    if input.key == key { return hasSameShift }
    guard case .character(let text) = key, input.characters.lowercased() == text else { return false }
    let isSymbol = text.lowercased() == text.uppercased() && text.first?.isNumber == false
    return hasSameShift || (isSymbol && !modifiers.contains(.shift))
  }

  /// Whether it holds Command, Control or Option, so it can't be typing.
  public var hasCommandModifier: Bool { !modifiers.isDisjoint(with: [.command, .control, .option]) }

  /// What to show beside an item, like "⇧⌘K", with modifiers in the order Apple writes them.
  public var hint: String {
    var hint = ""
    if modifiers.contains(.control) { hint += "⌃" }
    if modifiers.contains(.option) { hint += "⌥" }
    if modifiers.contains(.shift) { hint += "⇧" }
    if modifiers.contains(.command) { hint += "⌘" }
    return hint + glyph
  }

  private var glyph: String {
    switch key {
    case .up: "↑"
    case .down: "↓"
    case .left: "←"
    case .right: "→"
    case .home: "↖"
    case .end: "↘"
    case .pageUp: "⇞"
    case .pageDown: "⇟"
    case .enter: "↩"
    case .space: "␣"
    case .escape: "⎋"
    case .tab: "⇥"
    case .backspace: "⌫"
    case .delete: "⌦"
    case .function(let number): "F\(number)"
    case .character(let text): text.uppercased()
    }
  }

  private static let modifierNames: [String: Modifiers] = [
    "mod": .command, "cmd": .command, "command": .command, "meta": .command,
    "ctrl": .control, "control": .control, "alt": .option, "option": .option, "opt": .option, "shift": .shift,
  ]
  private static let keyNames: [String: Key] = [
    "backspace": .backspace, "delete": .delete, "del": .delete, "enter": .enter, "return": .enter,
    "escape": .escape, "esc": .escape, "tab": .tab, "space": .space,
    "up": .up, "down": .down, "left": .left, "right": .right,
    "arrowup": .up, "arrowdown": .down, "arrowleft": .left, "arrowright": .right,
    "home": .home, "end": .end, "pageup": .pageUp, "pagedown": .pageDown,
  ]
  private static func key(_ name: String) -> Key? {
    if let key = keyNames[name] { return key }
    if name.first == "f", name.count > 1, let number = Int(name.dropFirst()) { return .function(number) }
    return name.count == 1 ? .character(name) : nil
  }
}

/// Whether a key press matches any of the shortcuts in a text like `"mod+shift+z mod+y"`.
public func matchesShortcut(_ input: KeyPress, _ shortcut: String) -> Bool {
  Shortcut.parse(shortcut).contains { $0.matches(input) }
}

/// What to show beside an item: "⌘N" for `"mod+n"`. Of several shortcuts it shows the first.
public func formatShortcut(_ shortcut: String) -> String { Shortcut.parse(shortcut).first?.hint ?? "" }
