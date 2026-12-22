// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/popups/safe-area.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Times are in seconds.

import CoreGraphics
import Foundation

/// Lets the pointer cross other triggers or items on its way to an open popup without switching to
/// them. Moves inside the triangle from where it left the trigger to the popup's near edge are
/// ignored until the pointer rests.
@MainActor public final class SafeArea {
  private unowned let host: any UIHost
  private let rest: Double
  private var apex: CGPoint?
  private var last: CGPoint?
  private var popup: () -> CGRect? = { nil }
  private var axis: Axis = .horizontal
  private var resting: Cleanup?
  private var isExpired = false

  /// - Parameter rest: Seconds the pointer may stop inside before the area stops protecting it.
  public init(host: any UIHost, rest: Double = 0.1) {
    self.host = host
    self.rest = rest
  }

  public var isActive: Bool { apex != nil && !isExpired }

  /// Call when the pointer leaves the trigger. `along` is the axis the popup sits on from its
  /// trigger: horizontal beside it, vertical above or below.
  public func start(from point: CGPoint, toward popup: @escaping @MainActor () -> CGRect?, along axis: Axis = .horizontal) {
    apex = point
    last = point
    self.popup = popup
    self.axis = axis
    isExpired = false
  }

  public func stop() {
    apex = nil
    last = nil
    popup = { nil }
    resting?()
    resting = nil
  }

  /// Whether a move should be ignored. `onRest` runs if the pointer then stops inside the area.
  public func contains(_ point: CGPoint, onRest: @escaping Cleanup) -> Bool {
    guard let apex, !isExpired, let rect = popup() else { return false }
    let isHorizontal = axis == .horizontal
    let near: CGFloat
    let ends: (CGPoint, CGPoint)
    if isHorizontal {
      near = rect.minX >= apex.x ? rect.minX : rect.maxX
      ends = (CGPoint(x: near, y: rect.minY - 8), CGPoint(x: near, y: rect.maxY + 8))
    } else {
      near = rect.minY >= apex.y ? rect.minY : rect.maxY
      ends = (CGPoint(x: rect.minX - 8, y: near), CGPoint(x: rect.maxX + 8, y: near))
    }
    func distance(_ point: CGPoint) -> CGFloat { abs(near - (isHorizontal ? point.x : point.y)) }
    let isProgressing = last.map { distance(point) <= distance($0) + 1 } ?? true
    last = point
    resting?()
    resting = nil
    guard isProgressing, Self.isInside(point, apex, ends.0, ends.1) else { return false }
    resting = host.after(rest) { [weak self] in
      self?.isExpired = true
      onRest()
    }
    return true
  }

  private static func isInside(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> Bool {
    func sign(_ p1: CGPoint, _ p2: CGPoint, _ p3: CGPoint) -> CGFloat {
      (p1.x - p3.x) * (p2.y - p3.y) - (p2.x - p3.x) * (p1.y - p3.y)
    }
    let signs = [sign(p, a, b), sign(p, b, c), sign(p, c, a)]
    return !(signs.contains { $0 < 0 } && signs.contains { $0 > 0 })
  }
}
