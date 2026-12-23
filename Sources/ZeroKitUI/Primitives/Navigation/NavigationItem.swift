// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/selection/indicator.ts and foundation/focus/collection.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Falls back to the items' order when one isn't
// rendered.

import CoreGraphics
import Foundation

/// An item of tabs, a radio group, a toggle group or a segmented control, from the owner's data.
/// Its part is rendered with the same `key`.
public struct NavigationItem: Hashable, Sendable {
  /// Identifies the item. It's what the group's value holds.
  public var key: String
  /// What assistive technology calls it.
  public var label: String?
  public var isDisabled: Bool
  public init(_ key: String, label: String? = nil, isDisabled: Bool = false) {
    self.key = key
    self.label = label
    self.isDisabled = isDisabled
  }
}

/// Which way a selection moved, on screen.
public enum SelectionDirection: Sendable, Hashable {
  case none, left, right, up, down

  /// From one item to another, by where they're drawn, else by their order.
  @MainActor static func between(
    _ from: String?, _ to: String?, in items: [NavigationItem], axis: Axis, host: any UIHost, ref: (String) -> PartRef
  ) -> SelectionDirection {
    guard let from, let to, from != to else { return .none }
    let isForward: Bool
    if let start = host.frame(of: ref(from)), let end = host.frame(of: ref(to)) {
      let (a, b) = axis == .vertical ? (start.minY, end.minY) : (start.minX, end.minX)
      guard a != b else { return .none }
      isForward = b > a
    } else {
      guard let a = items.firstIndex(where: { $0.key == from }), let b = items.firstIndex(where: { $0.key == to }) else {
        return .none
      }
      isForward = (b > a) != (axis == .horizontal && host.layoutDirection == .rightToLeft)
    }
    return axis == .vertical ? (isForward ? .down : .up) : (isForward ? .right : .left)
  }
}

enum NavigationValue {
  /// Values in the items' order. Ones no item has keep their place at the end.
  static func ordered(_ values: [String], by items: [NavigationItem]) -> [String] {
    let rank = Dictionary(items.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { first, _ in first })
    return values.enumerated()
      .sorted { (rank[$0.element] ?? .max, $0.offset) < (rank[$1.element] ?? .max, $1.offset) }
      .map(\.element)
  }

  /// The parts animating out once `value` replaces `from`: the ones it leaves, and the ones already
  /// leaving that it doesn't bring back.
  static func exiting(_ exiting: [String], from: [String], to value: [String], isRendered: (String) -> Bool) -> [String] {
    exiting.filter { !value.contains($0) }
      + from.filter { !value.contains($0) && !exiting.contains($0) && isRendered($0) }
  }
}
