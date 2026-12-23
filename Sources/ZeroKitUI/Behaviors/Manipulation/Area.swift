// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/direct-manipulation/area.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit.

import CoreGraphics
import Foundation

/// A value in two dimensions picked on a surface: a color's saturation and brightness, a crop's focal
/// point. A press jumps the thumb under the pointer and a drag follows it. On the thumb, arrows step
/// each axis, Shift ten steps, Page Up and Page Down move y by a tenth, and Home and End go to x's ends.
///
/// Send the surface's `onPointer` to `pointer`, and the thumb's `onKey` and `onAction` to `key` and
/// `action`. The thumb is a slider for x whose text names both.
@MainActor public final class Area {
  public struct Value: Hashable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) {
      self.x = x
      self.y = y
    }
  }

  public struct Range: Sendable {
    public var min: Double
    public var max: Double
    public var step: Double
    public var label: String?
    public init(min: Double = 0, max: Double = 1, step: Double = 0.01, label: String? = nil) {
      self.min = min
      self.max = max
      self.step = step
      self.label = label
    }
    var grid: ManipulationGrid { ManipulationGrid(min: min, max: max, step: step) }
    func fraction(_ value: Double) -> Double { max == min ? 0 : (value - min) / (max - min) }
  }

  public struct Change {
    /// `.trackPress`, `.drag`, `.stepKey`, `.accessibilityAdjust` or `.imperative`.
    public var reason: ChangeReason
    public var event: InputEvent?
  }

  public struct Options {
    /// Left to right, or right to left when the layout is.
    public var x: () -> Range = { Range() }
    /// Bottom to top: a higher value sits higher.
    public var y: () -> Range = { Range() }
    /// Runs when a press or drag ends, or a key changed the value.
    public var onCommit: (Value, Change) -> Void = { _, _ in }
    public var isDisabled: () -> Bool = { false }
    /// The value as it's read aloud. Each axis's label and percentage by default.
    public var valueText: ((Value) -> String)?
    public init() {}
  }

  public var options: Options
  private unowned let host: any UIHost
  private let thumb: PartRef
  private let read: () -> Value
  private let ask: (Value, Change) -> Bool
  private let drag = Drag()
  private var pressReason = ChangeReason.trackPress

  /// `set` asks for a new value and returns whether it went through. `thumb` takes focus on a press, so
  /// the keyboard picks up where the pointer left off.
  public init(host: any UIHost, thumb: PartRef, value: @escaping () -> Value, set: @escaping (Value, Change) -> Bool,
              options: Options = Options()) {
    self.host = host
    self.thumb = thumb
    read = value
    ask = set
    self.options = options
  }

  public var isDragging: Bool { drag.isDragging }

  /// Where the value sits, from 0 to 1 on each axis, with y from the bottom.
  public var fractions: CGPoint {
    let value = read()
    return CGPoint(x: options.x().fraction(value.x), y: options.y().fraction(value.y))
  }

  /// The thumb's center on a surface.
  public func point(in frame: CGRect) -> CGPoint {
    let at = fractions, x = host.layoutDirection == .rightToLeft ? 1 - at.x : at.x
    return CGPoint(x: frame.minX + x * frame.width, y: frame.maxY - at.y * frame.height)
  }

  /// What the thumb says, with the slider role.
  public var semantics: Semantics {
    let value = read(), x = options.x(), y = options.y()
    func percent(_ value: Double, _ range: Range) -> String { "\(Int((range.fraction(value) * 100).rounded()))%" }
    return Semantics {
      $0.value = options.valueText?(value) ?? "\(x.label ?? "X") \(percent(value.x, x)), \(y.label ?? "Y") \(percent(value.y, y))"
      $0.numericValue = value.x
      $0.range = x.min...max(x.min, x.max)
      $0.isDisabled = options.isDisabled()
    }
  }

  /// Sets the value, snapped to each axis's step. Returns whether it changed.
  @discardableResult public func set(_ value: Value) -> Bool { set(value, Change(reason: .imperative)) }

  /// `frame` is the surface's as it's pressed. It holds for the drag.
  public func pointer(_ input: PointerInput, in frame: CGRect) -> Bool {
    if drag.isDragging, options.isDisabled() { drag.cancel() }
    return drag.pointer(input) {
      guard input.button == 0, !options.isDisabled() else { return nil }
      pressReason = .trackPress
      set(value(at: input.location, in: frame), Change(reason: .trackPress, event: .pointer(input)))
      host.focus(thumb)
      return DragGesture(
        onMove: { [unowned self] sample in
          if set(value(at: sample.location, in: frame), Change(reason: .drag, event: sample.event)) { pressReason = .drag }
        },
        onEnd: { [unowned self] sample, _ in options.onCommit(read(), Change(reason: pressReason, event: sample.event)) })
    }
  }

  public func key(_ input: KeyPress) -> Bool {
    guard !options.isDisabled(), !input.isShortcut else { return false }
    let x = options.x(), y = options.y(), times = input.modifiers.contains(.shift) ? 10.0 : 1
    var next = read()
    switch input.key {
    case .left, .right: next.x += Double(input.step(along: .horizontal, host.layoutDirection)!) * x.step * times
    case .up: next.y += y.step * times
    case .down: next.y -= y.step * times
    case .pageUp: next.y += (y.max - y.min) / 10
    case .pageDown: next.y -= (y.max - y.min) / 10
    case .home: next.x = x.min
    case .end: next.x = x.max
    default: return false
    }
    commit(next, Change(reason: .stepKey, event: .key(input)))
    return true
  }

  /// A screen reader's increment and decrement step x.
  public func action(_ action: AccessibilityAction) -> Bool {
    guard !options.isDisabled(), action == .increment || action == .decrement else { return false }
    var next = read()
    next.x += (action == .increment ? 1 : -1) * options.x().step
    commit(next, Change(reason: .accessibilityAdjust, event: .accessibility(action)))
    return true
  }

  private func commit(_ value: Value, _ change: Change) {
    if set(value, change) { options.onCommit(read(), change) }
  }

  @discardableResult private func set(_ value: Value, _ change: Change) -> Bool {
    let next = Value(x: options.x().grid.clamped(value.x), y: options.y().grid.clamped(value.y))
    return next != read() && ask(next, change)
  }

  private func value(at point: CGPoint, in frame: CGRect) -> Value {
    let x = options.x(), y = options.y()
    var across = frame.width > 0 ? (point.x - frame.minX) / frame.width : 0
    if host.layoutDirection == .rightToLeft { across = 1 - across }
    let up = frame.height > 0 ? 1 - (point.y - frame.minY) / frame.height : 0
    return Value(x: x.min + min(1, max(0, across)) * (x.max - x.min), y: y.min + min(1, max(0, up)) * (y.max - y.min))
  }
}
