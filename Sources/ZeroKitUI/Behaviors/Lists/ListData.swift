// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/lists/listbox.ts and foundation/lists/listbox-engine.ts (its data).
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Text folds with Foundation, not Intl.Collator, so accents never count.

import CoreGraphics
import Foundation

/// An option, as data. `key` identifies it, and is what choosing it reports.
public struct ListItem: Hashable, Sendable, Identifiable {
  public var key: String
  /// The text shown, and matched by typing and filtering.
  public var label: String
  /// More words filtering matches, like "team" for a plan called Pro.
  public var keywords: [String]
  /// Can't be chosen. Keys and the pointer pass over it.
  public var isDisabled: Bool
  public var id: String { key }
  public init(_ key: String, label: String? = nil, keywords: [String] = [], isDisabled: Bool = false) {
    self.key = key
    self.label = label ?? key
    self.keywords = keywords
    self.isDisabled = isDisabled
  }
}

/// Options under a heading, which names them.
public struct ListGroup: Hashable, Sendable, Identifiable {
  /// Names the group's own part. Unique among the list's groups.
  public var key: String
  public var label: String?
  public var items: [ListItem]
  public var id: String { key }
  public init(_ key: String, label: String? = nil, items: [ListItem]) {
    self.key = key
    self.label = label
    self.items = items
  }
}

/// One entry of a list's data.
public enum ListEntry: Hashable, Sendable {
  case item(ListItem)
  case group(ListGroup)
  case separator

  /// The options in it, in order.
  public var items: [ListItem] {
    switch self {
    case .item(let item): [item]
    case .group(let group): group.items
    case .separator: []
    }
  }
}

/// How typing narrows a list: a score for each option and query. 0 hides the option, and higher
/// ranks first; equal scores keep the data's order.
///
/// Filtered data is kept until the items, the query or `id` change. So two filters that would
/// answer differently, like one whose closure captured something new, need different IDs.
public struct ListFilter {
  public let id: String
  public let score: (ListItem, String) -> Double
  public init(id: String, score: @escaping (ListItem, String) -> Double) {
    self.id = id
    self.score = score
  }
  /// Keeps the options a test passes, in the data's order.
  public init(id: String, matches: @escaping (ListItem, String) -> Bool) {
    self.init(id: id) { matches($0, $1) ? 1 : 0 }
  }

  /// Options whose label or a keyword contains the query, whatever its case and accents.
  @MainActor public static let contains = ListFilter(id: "contains") { (item: ListItem, query: String) -> Bool in
    let needle = foldedForMatching(query)
    return ([item.label] + item.keywords).contains { foldedForMatching($0).contains(needle) }
  }
  /// Options whose label or a keyword starts with it.
  @MainActor public static let startsWith = ListFilter(id: "startsWith") { (item: ListItem, query: String) -> Bool in
    let needle = foldedForMatching(query)
    return ([item.label] + item.keywords).contains { foldedForMatching($0).hasPrefix(needle) }
  }
  /// Every option, for results that were filtered elsewhere.
  @MainActor public static let none = ListFilter(id: "none") { (_: ListItem, _: String) -> Double in 1 }
}

extension [ListEntry] {
  /// Plain options from their labels.
  public init(labels: [String]) { self = labels.map { .item(ListItem($0)) } }

  /// Every option in order, without the headings and separators around them.
  public var allItems: [ListItem] { flatMap(\.items) }

  /// The entries a query leaves: the options that match, best first, groups that still have some,
  /// and separators between what's left. A blank query leaves everything. Ranking that moves an
  /// entry drops the separators, since the sections they divide are gone.
  public func filtered(by query: String, _ filter: ListFilter) -> [ListEntry] {
    let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty, filter.id != "none" else { return self }

    var kept: [(entry: ListEntry, score: Double, followsSeparator: Bool)] = []
    // A separator waits for the next kept entry, so none leads, trails or doubles.
    var isSeparated = false
    func keep(_ entry: ListEntry, _ score: Double) {
      kept.append((entry, score, isSeparated && !kept.isEmpty))
      isSeparated = false
    }
    for entry in self {
      switch entry {
      case .separator:
        isSeparated = true
      case .item(let item):
        let score = filter.score(item, query)
        if score > 0 { keep(entry, score) }
      case .group(var group):
        let ranked = Self.ranked(group.items.map { ($0, filter.score($0, query)) }.filter { $0.1 > 0 }, by: \.1)
        guard let best = ranked.items.first else { continue }
        group.items = ranked.items.map(\.0)
        keep(.group(group), best.1)
      }
    }
    let ranked = Self.ranked(kept, by: \.score)
    return ranked.items.flatMap { !ranked.moved && $0.followsSeparator ? [.separator, $0.entry] : [$0.entry] }
  }

  /// The first `count` options, with the groups and separators between them.
  public func capped(at count: Int) -> [ListEntry] {
    var result: [ListEntry] = []
    var left = count
    for entry in self {
      if left <= 0 { break }
      if case .group(var group) = entry {
        group.items = Array<ListItem>(group.items.prefix(left))
        left -= group.items.count
        result.append(.group(group))
      } else {
        result.append(entry)
        if entry != .separator { left -= 1 }
      }
    }
    guard result.allItems.count < allItems.count else { return self }
    while result.last == .separator { result.removeLast() }
    return result
  }

  private static func ranked<T>(_ items: [T], by score: (T) -> Double) -> (items: [T], moved: Bool) {
    guard zip(items, items.dropFirst()).contains(where: { score($0) < score($1) }) else { return (items, false) }
    let sorted = items.enumerated().sorted {
      (score($1.element), $0.offset) < (score($0.element), $1.offset)
    }
    return (sorted.map(\.element), true)
  }
}

/// Text without its case, accents and surrounding space.
func foldedForMatching(_ text: String) -> String {
  // Foundation's folding is slow, and a list folds every label for each key typed.
  let folded = text.utf8.allSatisfy { $0 < 0x80 }
    ? text.lowercased() : text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
  return folded.trimmingCharacters(in: .whitespacesAndNewlines)
}
