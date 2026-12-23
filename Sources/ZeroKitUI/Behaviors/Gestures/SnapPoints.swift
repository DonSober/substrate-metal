// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/motion/snap-points.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with cases for the sizes CSS writes as strings.

import CoreGraphics
import Foundation

/// A place a sheet can rest, measured from the edge it comes from. None can be larger than the sheet.
public enum SnapPoint: Hashable, Sendable {
  /// A share of the space along the sheet's axis, from 0 to 1.
  case fraction(CGFloat)
  case points(CGFloat)
  /// The sheet's own size.
  case content

  /// Its size before the sheet's own caps it.
  public func extent(container: CGFloat, content: CGFloat) -> CGFloat {
    switch self {
    case .fraction(let share): share * container
    case .points(let points): points
    case .content: content
    }
  }

  /// A snap point as an extent, with every one within a point of it merged in.
  public struct Resolved: Equatable, Sendable {
    /// The one of `merged` that was written last, which names the rest.
    public var point: SnapPoint
    public var extent: CGFloat
    public var merged: [SnapPoint]
  }

  /// Ascending extents. Points that come out within 1 of each other share one entry, so `.content`
  /// equal to `.fraction(1)` in a short window doesn't leave a dead stop.
  public static func resolve(_ points: [SnapPoint], container: CGFloat, content: CGFloat) -> [Resolved] {
    let measured = points.enumerated()
      .map { (index: $0.offset, point: $0.element, extent: min($0.element.extent(container: container, content: content), content)) }
      .filter { $0.extent > 0 }
      .sorted { ($0.extent, $0.index) < ($1.extent, $1.index) }
    var resolved: [(index: Int, entry: Resolved)] = []
    for item in measured {
      if let last = resolved.last, item.extent - last.entry.extent < 1 {
        let at = resolved.count - 1
        resolved[at].entry.merged.append(item.point)
        resolved[at].entry.extent = max(last.entry.extent, item.extent)
        if item.index > last.index {
          resolved[at].index = item.index
          resolved[at].entry.point = item.point
        }
        continue
      }
      let extent = (item.extent * 100).rounded() / 100
      resolved.append((item.index, Resolved(point: item.point, extent: extent, merged: [item.point])))
    }
    return resolved.map(\.entry)
  }

  /// The entry this point merged into.
  public func index(in resolved: [Resolved]) -> Int? { resolved.firstIndex { $0.merged.contains(self) } }
}
