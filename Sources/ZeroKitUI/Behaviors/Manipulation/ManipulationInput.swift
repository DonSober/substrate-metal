// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/{number/steps,focus/collection}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with only what direct manipulation needs.

import CoreGraphics
import Foundation

/// A step grid from `min` to `max`, without floating point drift.
struct ManipulationGrid {
  var min: Double
  var max: Double
  var step: Double

  /// On the grid, not bounded.
  func snap(_ value: Double, _ round: (Double) -> Double = ManipulationGrid.round) -> Double {
    guard step > 0 else { return value }
    let base = min.isFinite ? min : 0
    return trimmed(base + round(steps(value - base)) * step)
  }

  /// The nearest value on the grid within the bounds.
  func clamped(_ value: Double) -> Double {
    guard step > 0 else { return Swift.min(Swift.max(value, min), max) }
    let base = min.isFinite ? min : 0
    let top = max.isFinite ? trimmed(base + steps(max - base).rounded(.down) * step) : max
    return trimmed(Swift.min(Swift.max(snap(value), min), top))
  }

  /// Halves go up, as the web rounds, so a negative position snaps like a positive one.
  static func round(_ value: Double) -> Double { (value + 0.5).rounded(.down) }
  static func round(_ value: CGFloat, to step: CGFloat) -> CGFloat {
    step > 0 ? CGFloat(round(Double(value / step))) * step : value
  }

  // Noise grows with magnitude, so it's cut by significant digits.
  private func steps(_ distance: Double) -> Double {
    Double(String(format: "%.14e", distance / step)) ?? distance / step
  }
  private func trimmed(_ value: Double) -> Double {
    let decimals = Swift.max(Self.decimals(step), Self.decimals(min))
    return Double(String(format: "%.\(Swift.min(decimals, 100))f", value)) ?? value
  }
  private static func decimals(_ value: Double) -> Int {
    guard value.isFinite, value != value.rounded() else { return 0 }
    let parts = "\(value)".split(separator: "e")
    let fraction = parts[0].split(separator: ".").dropFirst().first?.count ?? 0
    return Swift.max(0, fraction - (parts.count > 1 ? Int(parts[1]) ?? 0 : 0))
  }
}

extension KeyPress {
  /// Holds a modifier that makes a key a shortcut rather than a move. Shift doesn't.
  var isShortcut: Bool { !modifiers.isDisjoint(with: [.option, .control, .command]) }

  /// Which way an arrow points on screen.
  var arrow: CGVector? {
    switch key {
    case .up: CGVector(dx: 0, dy: -1)
    case .down: CGVector(dx: 0, dy: 1)
    case .left: CGVector(dx: -1, dy: 0)
    case .right: CGVector(dx: 1, dy: 0)
    default: nil
    }
  }

  /// Forward 1 or back -1 along `axis`. Left and Right swap right to left.
  func step(along axis: Axis, _ direction: LayoutDirection) -> Int? {
    guard let arrow else { return nil }
    let by = axis == .vertical ? arrow.dy : direction == .rightToLeft ? -arrow.dx : arrow.dx
    return by == 0 ? nil : Int(by)
  }
}

extension CGRect {
  /// How far a point is from the nearest edge, or 0 inside.
  func manipulationDistance(to point: CGPoint) -> CGFloat {
    hypot(max(minX - point.x, 0, point.x - maxX), max(minY - point.y, 0, point.y - maxY))
  }
}
