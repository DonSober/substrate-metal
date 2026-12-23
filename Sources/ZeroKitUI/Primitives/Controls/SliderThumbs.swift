// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/slider/slider-values.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit.

/// Where a slider's thumbs may go and which one a press moves. Thumbs never pass each other, so
/// each keeps its meaning, like "minimum price", and its focus.
public struct SliderThumbs: Equatable, Sendable {
  public var values: [Double]
  public var range: NumberRange
  /// How far apart neighbours stay, in steps.
  public var minStepsBetween: Int
  public init(_ values: [Double], range: NumberRange, minStepsBetween: Int = 0) {
    self.values = values
    self.range = range
    self.minStepsBetween = minStepsBetween
  }

  /// Where one thumb may go: between its neighbours and within the bounds. When thumbs are too
  /// close to keep their distance, the bounds win.
  public func bounds(of index: Int) -> ClosedRange<Double> {
    let gap = Double(minStepsBetween) * range.step
    let end = max(range.maxOnGrid, range.min)
    func clamp(_ value: Double, _ low: Double) -> Double { min(max(value, low), end) }
    let lower = index > 0 && index <= values.count ? clamp(values[index - 1] + gap, range.min) : range.min
    let upper = values.indices.contains(index + 1) ? clamp(values[index + 1] - gap, lower) : end
    return lower...max(lower, upper)
  }

  /// The values with one thumb moved, snapped and kept between its neighbours.
  public func moving(_ index: Int, to target: Double) -> [Double] {
    guard values.indices.contains(index) else { return values }
    let bounds = bounds(of: index)
    var next = values
    next[index] = min(max(range.snapped(target), bounds.lowerBound), bounds.upperBound)
    return next
  }

  /// What a key does to a thumb, or nil for keys a slider ignores. Home and End go to the thumb's
  /// own bounds.
  public func target(of press: KeyPress, index: Int, axis: Axis, direction: LayoutDirection) -> Double? {
    guard values.indices.contains(index),
          let move = NumberRange.Move(press, axis: axis, direction: direction) else { return nil }
    let bounds = bounds(of: index)
    return switch move {
    case .min: bounds.lowerBound
    case .max: bounds.upperBound
    case .step(let sign, let size): range.stepped(values[index], by: sign, size: size)
    }
  }

  /// The thumb a press moves: the nearest, and among thumbs stacked on one place the one on the
  /// side of the press. Right on a stack the first move decides, so `index` is nil.
  public static func pressed(at place: Double, among places: [Double]) -> (index: Int?, stack: [Int]) {
    guard var nearest = places.indices.first else { return (nil, []) }
    for index in places.indices where abs(places[index] - place) < abs(places[nearest] - place) { nearest = index }
    let stack = places.indices.filter { places[$0] == places[nearest] }
    if stack.count == 1 || place < places[nearest] { return (stack.first, stack) }
    return (place > places[nearest] ? stack.last : nil, stack)
  }
}
