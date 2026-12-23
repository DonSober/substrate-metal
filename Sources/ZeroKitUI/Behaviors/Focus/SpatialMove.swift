// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/focus/spatial.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit.

import CoreGraphics
import Foundation

/// Arrow keys that go to the nearest item on screen, not the next in order. For layouts that
/// aren't a line or a regular grid, like cards placed anywhere or rows that wrap unevenly.
public enum SpatialMove {
  /// The key of the box nearest `from` in a direction, like (1, 0) for right. Boxes inside a 45°
  /// cone come first, and distance to the side counts double, so one straight ahead beats a
  /// closer one off to the side.
  public static func nearest(
    to from: CGRect, in candidates: [(key: String, frame: CGRect)], direction: CGVector
  ) -> String? {
    var best: (key: String, score: CGFloat, isInCone: Bool)?
    for (key, frame) in candidates {
      let x = frame.midX - from.midX
      let y = frame.midY - from.midY
      let ahead = x * direction.dx + y * direction.dy
      guard ahead > 0 else { continue }
      let aside = abs(direction.dx != 0 ? y : x)
      let isInCone = aside <= ahead
      let score = ahead + aside * 2
      if let best, !(isInCone && !best.isInCone), !(isInCone == best.isInCone && score < best.score) { continue }
      best = (key, score, isInCone)
    }
    return best?.key
  }

  /// A `move` for `RovingFocus`. Directions are physical, whatever the reading direction. Home and
  /// End go to the first and last item. `frame` defaults to where the item's part is.
  @MainActor public static func move(frame: (@MainActor (String) -> CGRect?)? = nil) -> RovingFocus.CustomMove {
    { input, context in
      guard input.modifiers.isDisjoint(with: [.option, .control, .command]) else { return nil }
      let direction: CGVector
      switch input.key {
      case .home: return context.items.first?.key
      case .end: return context.items.last?.key
      case .up: direction = CGVector(dx: 0, dy: -1)
      case .down: direction = CGVector(dx: 0, dy: 1)
      case .left: direction = CGVector(dx: -1, dy: 0)
      case .right: direction = CGVector(dx: 1, dy: 0)
      default: return nil
      }
      let frameOf = frame ?? context.frame
      guard let from = frameOf(context.from.key) else { return nil }
      let candidates = context.items.compactMap { item in
        item.key == context.from.key ? nil : frameOf(item.key).map { (key: item.key, frame: $0) }
      }
      return nearest(to: from, in: candidates, direction: direction)
    }
  }
}
