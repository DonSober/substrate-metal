// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/toast/{swipe,toast-dom}.ts and packages/core/src/foundation/motion/velocity.ts.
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

/// How fast the pointer moved along one axis as it let go: the slope of a curve fitted to its last
/// 70 ms, or 0 when it had stopped.
struct ToastSwipeVelocity {
  private var samples: [(time: Double, position: Double)] = []

  mutating func add(_ position: CGFloat, at time: Double) {
    if let last = samples.last, time <= last.time { return }
    samples.append((time, position))
    if samples.count > 20 { samples.removeFirst() }
  }

  func velocity(at now: Double) -> CGFloat {
    guard let newest = samples.last, now - newest.time <= 0.04 else { return 0 }
    let recent = samples.filter { newest.time - $0.time <= 0.07 }.map { (t: ($0.time - newest.time) * 1000, x: $0.position) }
    guard recent.count >= 2 else { return 0 }
    return min(8000, max(-8000, (Self.quadratic(recent) ?? Self.linear(recent)) * 1000))
  }

  /// The slope at 0 of x = a + bt + ct². Three points fit any curve exactly, so it takes four.
  private static func quadratic(_ samples: [(t: Double, x: Double)]) -> Double? {
    guard samples.count >= 4 else { return nil }
    func sum(_ power: Int) -> Double { samples.reduce(0) { $0 + pow($1.t, Double(power)) } }
    func product(_ power: Int) -> Double { samples.reduce(0) { $0 + $1.x * pow($1.t, Double(power)) } }
    let (s0, s1, s2, s3, s4) = (sum(0), sum(1), sum(2), sum(3), sum(4))
    let (x0, x1, x2) = (product(0), product(1), product(2))
    let determinant = s0 * (s2 * s4 - s3 * s3) - s1 * (s1 * s4 - s3 * s2) + s2 * (s1 * s3 - s2 * s2)
    guard abs(determinant) >= 1e-9 else { return nil }
    let slope = s0 * (x1 * s4 - s3 * x2) - x0 * (s1 * s4 - s3 * s2) + s2 * (s1 * x2 - x1 * s2)
    return slope / determinant
  }

  private static func linear(_ samples: [(t: Double, x: Double)]) -> Double {
    let count = Double(samples.count)
    let time = samples.reduce(0) { $0 + $1.t } / count
    let position = samples.reduce(0) { $0 + $1.x } / count
    let variance = samples.reduce(0) { $0 + ($1.t - time) * ($1.t - time) }
    let covariance = samples.reduce(0) { $0 + ($1.t - time) * ($1.x - position) }
    return variance > 0 ? covariance / variance : 0
  }
}
