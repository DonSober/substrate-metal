// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/selection/listbox-range.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit.

import CoreGraphics
import Foundation

/// The math of selecting several items, on keys in list order.
///
/// A range runs from the anchor, the item chosen last without Shift, to the item pressed, and adds
/// to the base, the selection when the anchor was set. So extending a range again replaces the
/// range and not the base, like in Finder.
public enum SelectionMath {
  /// Where Shift ranges start, and what they add to.
  public struct Anchor: Equatable, Sendable {
    public var key: String
    public var base: [String]
    public init(key: String, base: [String]) {
      self.key = key
      self.base = base
    }
  }

  /// The keys between two keys in list order, both included, in either direction. Empty when
  /// either isn't in the list.
  public static func keys(in order: [String], from: String, to: String) -> ArraySlice<String> {
    guard let start = order.firstIndex(of: from), let end = order.firstIndex(of: to) else { return [] }
    return order[min(start, end)...max(start, end)]
  }

  /// The selection a Shift range makes: the anchor's base, unless the range replaces it, plus
  /// every key from the anchor to `to` that can be chosen.
  public static func range(
    in order: [String], from anchor: Anchor, to: String, additive: Bool, isSelectable: (String) -> Bool = { _ in true }
  ) -> [String] {
    let base = additive ? anchor.base : []
    let kept = Set(base)
    return base + keys(in: order, from: anchor.key, to: to).filter { isSelectable($0) && !kept.contains($0) }
  }

  /// The selection with `key` added at the end, or removed when it's there.
  public static func toggling(_ key: String, in selected: [String]) -> [String] {
    selected.contains(key) ? selected.filter { $0 != key } : selected + [key]
  }

  /// Every selectable key added, or all of them removed once they're all selected. Keys that
  /// can't be chosen stay as they were.
  public static func togglingAll(_ selectable: [String], in selected: [String]) -> [String] {
    let current = Set(selected)
    if !selectable.isEmpty, selectable.allSatisfy(current.contains) {
      let removed = Set(selectable)
      return selected.filter { !removed.contains($0) }
    }
    return selected + selectable.filter { !current.contains($0) }
  }
}
