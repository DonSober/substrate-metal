// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/toast/{swipe,toast-dom}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Speeds are in points per second.

import CoreGraphics
import Foundation

/// The decisions of a swipe that dismisses a toast.
public enum ToastSwipe {
  public enum Direction: Sendable, Hashable {
    case up, down, left, right
    var axis: Axis { self == .up || self == .down ? .vertical : .horizontal }
    /// How far a movement goes this way. Negative the other way.
    func along(_ vector: CGVector) -> CGFloat {
      switch self {
      case .up: -vector.dy
      case .down: vector.dy
      case .left: -vector.dx
      case .right: vector.dx
      }
    }
  }
  public enum Start: Sendable, Equatable { case undecided, refused, swipe(Axis) }

  /// How far the pointer moves before a press is a swipe.
  static let slop: CGFloat = 8
  /// How far, or how fast, a swipe dismisses.
  static let threshold: CGFloat = 40
  static let flick: CGFloat = 300

  /// Toward the edge the region sits on, and toward the side it's aligned to.
  public static func directions(side: ToastSide, align: PopupAlign, in layout: LayoutDirection) -> [Direction] {
    let vertical: Direction = side == .top ? .up : .down
    switch align {
    case .center: return [vertical]
    case .start: return [vertical, layout == .rightToLeft ? .right : .left]
    case .end: return [vertical, layout == .rightToLeft ? .left : .right]
    }
  }

  /// Which axis a press moved along first, if one of its directions is on it.
  public static func start(_ moved: CGVector, toward directions: [Direction]) -> Start {
    guard hypot(moved.dx, moved.dy) >= slop else { return .undecided }
    let axis: Axis = abs(moved.dx) > abs(moved.dy) ? .horizontal : .vertical
    return directions.contains { $0.axis == axis } ? .swipe(axis) : .refused
  }

  /// Where the toast shows: with the pointer toward a direction, resisting the other way.
  public static func offset(_ moved: CGVector, along axis: Axis, toward directions: [Direction]) -> CGVector {
    let value = axis == .horizontal ? moved.dx : moved.dy
    let isFree = directions.contains { $0.axis == axis && $0.along(moved) > 0 }
    let shown = isFree ? value : (value < 0 ? -4 : 4) * log1p(abs(value) / 4)
    return axis == .horizontal ? CGVector(dx: shown, dy: 0) : CGVector(dx: 0, dy: shown)
  }

  /// Which way a released swipe dismisses, or nil when it snaps back.
  public static func outcome(_ moved: CGVector, velocity: CGVector, toward directions: [Direction]) -> Direction? {
    directions.first {
      let distance = $0.along(moved)
      return distance >= threshold || distance > slop && $0.along(velocity) >= flick
    }
  }
}
