// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/gauge/gauge.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, without CSS or attributes.

import CoreGraphics
import Foundation

/// What a gauge's own value text is made from.
public struct GaugeLabelDetails: Sendable {
  /// The value as `format` shows it. Empty while there is no value.
  public var formatted: String
  /// Where the value sits between the bounds, from 0 to 1. Nil while there is no value.
  public var fraction: Double?
  public var min: Double
  public var max: Double
}

/// A number between bounds shown as a bar: where it sits and how it reads. Progress and Meter are
/// both one.
public struct GaugeReading: Equatable, Sendable {
  public private(set) var value: Double?
  public private(set) var min: Double
  public private(set) var max: Double
  /// From 0 to 1, clamped. Nil while there is no value.
  public private(set) var fraction: Double?
  /// The formatted value. A percent shows where it sits, so 30 of 0 to 60 reads 50%.
  public private(set) var text: String
  /// What assistive technology speaks.
  public private(set) var spoken: String?

  /// A maximum below the minimum is the minimum. `spoken` replaces the formatted value when that
  /// says too little, like "3 of 12 files".
  public init(value: Double?, min: Double = 0, max: Double = 100, format: NumberFormat = NumberFormat(.percent),
              spoken: ((Double?, GaugeLabelDetails) -> String)? = nil) {
    let min = min.isFinite ? min : 0
    let max = Swift.max(min, max.isFinite ? max : 100)
    self.value = value
    self.min = min
    self.max = max
    let fraction = value.map { value in
      max <= min ? (value >= max ? 1 : 0) : (Swift.min(Swift.max(value, min), max) - min) / (max - min)
    }
    let text = format.string(format.style == .percent ? fraction : value)
    self.fraction = fraction
    self.text = text
    let details = GaugeLabelDetails(formatted: text, fraction: fraction, min: min, max: max)
    self.spoken = spoken.map { $0(value, details) } ?? (text.isEmpty ? nil : text)
  }

  /// Writes the range, value and spoken text. A gauge without a value has no `numericValue`.
  public func describe(_ semantics: inout Semantics) {
    semantics.range = min...max
    semantics.numericValue = value.map { Swift.min(Swift.max($0, min), max) }
    semantics.value = spoken
  }

  /// The filled part of a track, from its start. Nil while there is no value.
  public func fill(of track: NumberTrack) -> CGRect? { fraction.map { track.span(0, $0) } }
}
