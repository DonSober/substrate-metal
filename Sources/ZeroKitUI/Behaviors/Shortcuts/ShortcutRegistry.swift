// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/shortcuts/{create-shortcuts,shortcut-order,shortcuts}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, asked about each key press rather than
// listening for them.

import Foundation

/// An app's keyboard shortcuts, scoped to the layers that are open: a modal pauses the page's and
/// keeps its own.
///
/// Give it what no part or layer took, so Escape closes a popup before it runs a shortcut:
///
///     runtime.key(input) || shortcuts.key(input)
@MainActor public final class ShortcutRegistry {
  /// Whether a shortcut runs while focus is in a text field.
  public enum TextFieldRule: Sendable {
    case always, never
    /// Only when the keys hold Command, Control or Option. Other keys are text.
    case withModifier
  }

  public struct Options {
    /// Runs only while this named scope is on.
    public var scope: String?
    /// A part inside a popup. The shortcut then belongs to that popup and runs only while it's
    /// open. For a part of the page, or none, it's the page's, and a modal pauses it.
    public var layer: PartRef?
    /// Runs over every modal, like one that belongs to a toast.
    public var ignoresModals: Bool
    public var inTextFields: TextFieldRule
    /// Runs again while the keys are held, like J moving through a list.
    public var repeats: Bool
    /// Asked at each press, and by `list`.
    public var isEnabled: @MainActor () -> Bool
    /// What it does, for a help screen.
    public var summary: String?
    public init(
      scope: String? = nil, layer: PartRef? = nil, ignoresModals: Bool = false,
      inTextFields: TextFieldRule = .withModifier, repeats: Bool = false,
      isEnabled: @escaping @MainActor () -> Bool = { true }, summary: String? = nil
    ) {
      self.scope = scope
      self.layer = layer
      self.ignoresModals = ignoresModals
      self.inTextFields = inTextFields
      self.repeats = repeats
      self.isEnabled = isEnabled
      self.summary = summary
    }
  }

  /// A registered shortcut, for a help screen.
  public struct Info: Hashable, Sendable {
    public var shortcuts: [Shortcut]
    public var summary: String?
    public var scope: String?
    public var hint: String { shortcuts.first?.hint ?? "" }
  }

  private struct Entry {
    var id: Int
    var keys: @MainActor () -> [Shortcut]
    var options: Options
    var action: @MainActor (KeyPress) -> Void
  }

  private unowned let host: any UIHost
  private var entries: [Entry] = []
  private var scopes: Set<String> = []
  private var nextID = 0

  public init(host: any UIHost) { self.host = host }

  /// Registers keys like `"mod+k"`, or several for one action, like `"delete backspace"`. Of two
  /// with the same keys, the topmost layer's runs, then the newest. Returns what unregisters it.
  @discardableResult public func register(
    _ keys: String, options: Options = Options(), _ action: @escaping @MainActor (KeyPress) -> Void
  ) -> Cleanup {
    let shortcuts = Shortcut.parse(keys)
    return register({ shortcuts }, options: options, action)
  }

  /// Registers keys read at each press, for ones people can change. An empty list turns it off.
  @discardableResult public func register(
    _ keys: @escaping @MainActor () -> [Shortcut], options: Options = Options(),
    _ action: @escaping @MainActor (KeyPress) -> Void
  ) -> Cleanup {
    nextID += 1
    let id = nextID
    entries.append(Entry(id: id, keys: keys, options: options, action: action))
    return { [weak self] in self?.entries.removeAll { $0.id == id } }
  }

  /// Runs the shortcut a key press matches, and returns whether there was one.
  @discardableResult public func key(_ input: KeyPress) -> Bool {
    guard let entry = entry(for: input) else { return false }
    entry.action(input)
    return true
  }

  /// Whether a key press would run a shortcut.
  public func matches(_ input: KeyPress) -> Bool { entry(for: input) != nil }

  /// The shortcuts that would run now, oldest first.
  public func list() -> [Info] {
    entries.compactMap { entry in
      let shortcuts = entry.keys()
      guard !shortcuts.isEmpty, order(of: entry) != nil else { return nil }
      return Info(shortcuts: shortcuts, summary: entry.options.summary, scope: entry.options.scope)
    }
  }

  /// Turns a named scope on or off.
  public func setScope(_ name: String, isActive: Bool) {
    if isActive { scopes.insert(name) } else { scopes.remove(name) }
  }
  public func isScopeActive(_ name: String) -> Bool { scopes.contains(name) }

  private func entry(for input: KeyPress) -> Entry? {
    var best: (entry: Entry, order: Int)?
    for entry in entries {
      guard let shortcut = entry.keys().first(where: { $0.matches(input) }) else { continue }
      if !shortcut.hasCommandModifier, activatesFocused(input) { continue }
      switch entry.options.inTextFields {
      case .always: break
      case .never: if isTyping { continue }
      case .withModifier: if isTyping, !shortcut.hasCommandModifier { continue }
      }
      // Entries run oldest to newest, so an equal one is newer.
      guard let order = order(of: entry), order >= best?.order ?? .min else { continue }
      best = (entry, order)
    }
    guard let best, !input.isRepeat || best.entry.options.repeats else { return nil }
    return best.entry
  }

  /// Where it stands among the layers, 0 for the page. Nil when it can't run now.
  private func order(of entry: Entry) -> Int? {
    let options = entry.options
    if let scope = options.scope, !scopes.contains(scope) { return nil }
    guard options.isEnabled() else { return nil }
    if options.ignoresModals { return .max }
    let layers = host.layers.layers
    var order = 0
    if let part = options.layer {
      guard host.part(part) != nil else { return nil }
      order = (layers.lastIndex { host.isInside(part, $0.content) } ?? -1) + 1
    }
    let blocking = (layers.lastIndex(where: \.isModal) ?? -1) + 1
    return order >= blocking ? order : nil
  }

  private var focusedPart: AnyPart? { host.focused.flatMap(host.part) }
  private var isTyping: Bool {
    switch focusedPart?.role {
    case .textField, .searchField, .textArea, .combobox: true
    default: false
    }
  }
  /// Whether the press activates the focused control itself, like Enter on a button.
  private func activatesFocused(_ input: KeyPress) -> Bool {
    (input.key == .enter || input.key == .space) && focusedPart?.hasPress ?? false
  }
}
