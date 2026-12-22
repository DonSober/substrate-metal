// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/text/typeahead.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with the time passed in rather than a timer.

import Foundation

/// Finds the item someone types the start of, in menus, lists and trees. Typed characters build a
/// query that clears after a pause. Pressing the same character again steps through the items
/// that start with it, unless one starts with it repeated, like "Llama" for "ll".
///
///     if Typeahead.takes(input), let text = input.characters.first,
///       let index = typeahead.search(text, in: labels, from: current, at: input.time) { … }
public struct Typeahead {
  /// Seconds after which the query clears.
  public var timeout: Double
  private var folder: TextFolder?
  private var query: [Character] = []
  private var last: Character?
  private var isStepping = false
  private var typedAt = -Double.infinity

  /// - Parameter folder: The language to match in. Nil is the user's.
  public init(timeout: Double = 0.5, folder: TextFolder? = nil) {
    self.timeout = timeout
    self.folder = folder
  }

  /// Whether a key press types a character to search for: a printable one, without a shortcut's
  /// modifiers.
  public static func takes(_ input: KeyPress) -> Bool {
    guard input.modifiers.isDisjoint(with: [.control, .command, .option]), input.characters.count == 1 else { return false }
    return input.characters.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
  }

  /// Whether a query is in progress, so Space continues it rather than activating.
  public func isActive(at time: Double) -> Bool { !query.isEmpty && time - typedAt < timeout }

  public mutating func reset() { self = Typeahead(timeout: timeout, folder: folder) }

  /// The index of the item to move to, or nil. `labels` are what each item is called, with "" for
  /// one to skip, and `current` is where the search goes on from.
  public mutating func search(_ character: Character, in labels: [String], from current: Int?, at time: Double) -> Int? {
    if !isActive(at: time) { reset() }
    // Before a query, Space is the key that activates.
    if character == " ", query.isEmpty { return nil }
    typedAt = time
    let folder = folder ?? .user
    let typed = folder.fold(String(character)).first ?? character
    isStepping = typed == last && (isStepping || query.count == 1)
    last = typed
    query.append(typed)

    let here = max(current ?? 0, 0)
    let next = current.map { $0 + 1 } ?? 0
    if isStepping {
      return scan(labels, for: query, from: here, folder) ?? scan(labels, for: [typed], from: next, folder)
    }
    return scan(labels, for: query, from: query.count == 1 ? next : here, folder)
  }

  private func scan(_ labels: [String], for prefix: [Character], from start: Int, _ folder: TextFolder) -> Int? {
    for step in labels.indices {
      let index = (start + step) % labels.count
      if folder.normalize(labels[index]).starts(with: prefix) { return index }
    }
    return nil
  }
}
