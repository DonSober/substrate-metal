// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/number/scale.ts and components/slider/slider-values.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with a track's geometry as rects in place of CSS.

import CoreGraphics
import Foundation

/// How positions map to values: evenly, by ratio (for volume, frequency or zoom, with a positive
/// minimum), or through functions that map values into an even space and back.
public enum NumberScale: Sendable {
  case linear
  case log
  case custom(to: @Sendable (Double) -> Double, from: @Sendable (Double) -> Double)

  /// Where a value sits between the bounds, from 0 to 1. Values outside them sit at an end.
  public func fraction(of value: Double, min: Double, max: Double) -> Double {
    let low = to(min)
    let fraction = (to(Swift.min(Swift.max(value, min), max)) - low) / (to(max) - low)
    return fraction.isFinite ? Swift.min(Swift.max(fraction, 0), 1) : 0
  }

  /// The value at a fraction from 0 to 1. Unsnapped; `NumberRange` puts it on the grid.
  public func value(at fraction: Double, min: Double, max: Double) -> Double {
    let low = to(min)
    let value = from(low + Swift.min(Swift.max(fraction, 0), 1) * (to(max) - low))
    return Swift.min(Swift.max(value, min), max)
  }

  private func to(_ value: Double) -> Double {
    switch self {
    case .linear: value
    case .log: Foundation.log(value)
    case .custom(let to, _): to(value)
    }
  }
  private func from(_ position: Double) -> Double {
    switch self {
    case .linear: position
    case .log: exp(position)
    case .custom(_, let from): from(position)
    }
  }
}

/// A rail that values lie along: left to right, right to left, or bottom to top. Places a slider's
/// thumbs and fill, or a progress bar's, and reads presses back.
public struct NumberTrack: Equatable, Sendable {
  public var frame: CGRect
  public var axis: Axis
  public var direction: LayoutDirection
  public init(frame: CGRect, axis: Axis = .horizontal, direction: LayoutDirection = .leftToRight) {
    self.frame = frame
    self.axis = axis
    self.direction = direction
  }

  /// The span a thumb's center travels when the thumb stays inside the track's ends.
  public func inset(byThumb size: CGSize) -> NumberTrack {
    var track = self
    track.frame = axis == .horizontal
      ? frame.insetBy(dx: Swift.min(size.width, frame.width) / 2, dy: 0)
      : frame.insetBy(dx: 0, dy: Swift.min(size.height, frame.height) / 2)
    return track
  }

  /// Where a point falls, from 0 at the start to 1 at the end, and beyond either past it.
  public func fraction(at point: CGPoint) -> Double {
    let fraction = switch (axis, direction) {
    case (.vertical, _): (frame.maxY - point.y) / frame.height
    case (_, .rightToLeft): (frame.maxX - point.x) / frame.width
    default: (point.x - frame.minX) / frame.width
    }
    return fraction.isFinite ? Double(fraction) : 0
  }

  /// The point at a fraction, centered across the track.
  public func point(at fraction: Double) -> CGPoint {
    let fraction = CGFloat(fraction)
    return switch (axis, direction) {
    case (.vertical, _): CGPoint(x: frame.midX, y: frame.maxY - fraction * frame.height)
    case (_, .rightToLeft): CGPoint(x: frame.maxX - fraction * frame.width, y: frame.midY)
    default: CGPoint(x: frame.minX + fraction * frame.width, y: frame.midY)
    }
  }

  /// The part of the track between two fractions.
  public func span(_ start: Double, _ end: Double) -> CGRect {
    let a = point(at: start), b = point(at: end)
    return axis == .horizontal
      ? CGRect(x: min(a.x, b.x), y: frame.minY, width: abs(a.x - b.x), height: frame.height)
      : CGRect(x: frame.minX, y: min(a.y, b.y), width: frame.width, height: abs(a.y - b.y))
  }
}
