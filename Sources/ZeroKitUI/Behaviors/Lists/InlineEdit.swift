// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/lists/inline-edit.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Holds the text being edited, since a field here has none of its own.

import CoreGraphics
import Foundation

extension ChangeReason {
  public static let editKey: Self = "edit-key"
  public static let typing: Self = "type"
  public static let doubleClick: Self = "double-click"
  public static let enterKey: Self = "enter-key"
  public static let tabKey: Self = "tab-key"
}

/// Editing a value where it's shown: a table's cell, a card's title, a file's name in a list. Enter
/// or F2 starts editing and keeps the text, and typing a character starts over with it. Enter, Tab
/// or leaving saves, and Escape puts the text back. Focus then returns to where editing started.
///
/// Render a text field for `editing`, holding `text`, and call `bind` from its slot.
@MainActor public final class InlineEdit {
  /// Whether the field starts with its text selected, or with the caret after it.
  public enum Start: Sendable { case selectingAll, caretAtEnd }

  private unowned let host: any UIHost
  private let link: StateLink<String?>
  private let value: @MainActor (String) -> String
  private let commit: @MainActor (String, String, ChangeReason, InputEvent?) -> Bool
  private let isDisabled: @MainActor (String) -> Bool
  private let home: @MainActor (String) -> PartRef?
  private var origin: PartRef?
  private var field: PartRef?

  /// The text being edited. The field writes it as someone types.
  public var text = "" { didSet { if text != oldValue { host.invalidate() } } }
  public private(set) var start = Start.selectingAll

  /// - Parameters:
  ///   - editing: Where the key being edited is kept.
  ///   - value: The text a key shows now.
  ///   - commit: Saves the text, and returns false to keep editing, like when it isn't valid.
  ///   - home: The part focus returns to when the one that started editing is gone, like a menu
  ///     item. Usually the row the field is in.
  public init(
    host: any UIHost, editing: StateLink<String?>,
    value: @escaping @MainActor (String) -> String,
    commit: @escaping @MainActor (_ key: String, _ text: String, ChangeReason, InputEvent?) -> Bool,
    isDisabled: @escaping @MainActor (String) -> Bool = { _ in false },
    home: @escaping @MainActor (String) -> PartRef? = { _ in nil }
  ) {
    self.host = host
    link = editing
    self.value = value
    self.commit = commit
    self.isDisabled = isDisabled
    self.home = home
  }

  /// The key being edited.
  public var editing: String? { link.get() }

  /// Starts editing. With `text` the field starts with it and not the value, as typing does.
  @discardableResult public func start(_ key: String, text: String? = nil) -> Bool {
    guard !isDisabled(key), editing != key else { return false }
    origin = host.focused
    self.text = text ?? value(key)
    start = text == nil ? .selectingAll : .caretAtEnd
    link.set(key)
    return true
  }

  /// A key pressed where the value shows. Returns whether it started editing.
  public func key(_ input: KeyPress, on key: String) -> Bool {
    guard editing == nil, input.modifiers.subtracting(.shift).isEmpty else { return false }
    switch input.key {
    case .enter, .function(2): return start(key)
    case .character where input.characters.count == 1: return start(key, text: input.characters)
    default: return false
    }
  }

  /// A press where the value shows: the second of a double click starts editing.
  public func press(_ input: PointerInput, on key: String) -> Bool { input.clickCount == 2 && start(key) }

  /// Focuses the field once it renders. Return its cleanup from the field slot's `bind`.
  public func bind(_ field: PartRef) -> Cleanup {
    self.field = field
    host.focus(field)
    return { [weak self] in if self?.field == field { self?.field = nil } }
  }

  /// A key pressed in the field, before the field sees it. Enter saves, except with Shift in a
  /// multiline field; Escape puts the text back; Tab saves and returns true with focus back where
  /// editing started, so a grid can move on to the next cell.
  public func fieldKey(_ input: KeyPress, isMultiline: Bool = false) -> Bool {
    switch input.key {
    case .enter where !(isMultiline && input.modifiers.contains(.shift)):
      end(.enterKey, event: .key(input))
      return true
    case .tab:
      end(.tabKey, event: .key(input))
      return true
    case .escape:
      cancel()
      return true
    default:
      return false
    }
  }

  /// Saves and stops editing. Call it with `.focusOut` when the field loses focus. Returns false
  /// when the text didn't save, and editing goes on.
  @discardableResult public func end(_ reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    guard let key = editing else { return false }
    guard text == value(key) || commit(key, text, reason, event) else {
      if reason != .focusOut, let field { host.focus(field) }
      return false
    }
    finish(key, returnsFocus: reason != .focusOut)
    return true
  }

  /// Stops editing without saving.
  public func cancel() {
    if let key = editing { finish(key, returnsFocus: true) }
  }

  private func finish(_ key: String, returnsFocus: Bool) {
    let targets = [origin, home(key)]
    // Only from the field: code that moved focus on, as it saved, keeps it there.
    let hadFocus = host.focused == nil || host.focused == field
    origin = nil
    field = nil
    link.set(nil)
    guard returnsFocus, hadFocus else { return }
    for case let target? in targets where host.focus(target) { return }
  }
}
