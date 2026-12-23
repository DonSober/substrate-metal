// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/progress/progress.ts and components/meter/meter.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, as one set of parts with two roles.

import CoreGraphics

public struct GaugeOptions {
  /// Nil is a task whose progress isn't known. A meter always has one, and reads nil as its minimum.
  public var value: Double?
  public var min = 0.0
  public var max = 100.0
  /// A percent shows where the value sits between the bounds. Any other style shows the value itself.
  public var format = NumberFormat(.percent)
  /// What assistive technology speaks when the formatted value says too little, like "3 of 12 files".
  public var spoken: ((Double?, GaugeLabelDetails) -> String)?
  public var label: String?
  public init(_ value: Double?, _ configure: (inout GaugeOptions) -> Void = { _ in }) {
    self.value = value
    configure(&self)
  }
}

public struct GaugeState: Equatable {
  public enum Status: Equatable, Sendable { case indeterminate, progressing, complete }
  public var reading: GaugeReading
  public var label: String?
  public var status: Status {
    guard let value = reading.value else { return .indeterminate }
    return value >= reading.max ? .complete : .progressing
  }
}

@MainActor public final class GaugeApi {
  private let context: PrimitiveContext<GaugeOptions, GaugeState>
  init(_ context: PrimitiveContext<GaugeOptions, GaugeState>) { self.context = context }

  /// The formatted value. Empty while it's indeterminate.
  public var text: String { context.state.reading.text }
  /// The filled part of a track, from its start. Nil while it's indeterminate.
  public func fill(track: CGRect, axis: Axis = .horizontal) -> CGRect? {
    context.state.reading.fill(of: NumberTrack(frame: track, axis: axis, direction: context.host.layoutDirection))
  }
}

@MainActor public struct GaugeSlots {
  public typealias Part = Slot<GaugeState, GaugeApi, Void>
  public let root: Part
  public let track = Part("track")
  public let indicator = Part("indicator")
  /// Names the gauge while it's on screen.
  public let label = Part("label", role: { _ in .text })
  /// The visible value. The root says it already.
  public let value = Part("value", semantics: { _ in Semantics { $0.isHidden = true } })

  init(role: Role) {
    root = Part("root", role: { _ in role }, semantics: { part in
      Semantics {
        $0.label = part.state.label
        $0.labelledBy = part.shown("label")
        part.state.reading.describe(&$0)
      }
    })
  }
}

/// How far a task has come.
@MainActor public let progress = definePrimitive(
  name: "progress",
  state: { GaugeState(reading: GaugeReading($0, value: $0.value)) },
  sync: { (options: GaugeOptions, state: inout GaugeState) in
    state.reading = GaugeReading(options, value: options.value.map { $0.isFinite ? $0 : 0 })
    state.label = options.label
  },
  api: GaugeApi.init, slots: GaugeSlots(role: .progressBar))

/// A reading between bounds, like disk space.
@MainActor public let meter = definePrimitive(
  name: "meter",
  state: { GaugeState(reading: GaugeReading($0, value: $0.value)) },
  sync: { (options: GaugeOptions, state: inout GaugeState) in
    let value = options.value.flatMap { $0.isFinite ? $0 : nil }
    state.reading = GaugeReading(options, value: value ?? (options.min.isFinite ? options.min : 0))
    state.label = options.label
  },
  api: GaugeApi.init, slots: GaugeSlots(role: .meter))

extension GaugeReading {
  fileprivate init(_ options: GaugeOptions, value: Double?) {
    self.init(value: value, min: options.min, max: options.max, format: options.format, spoken: options.spoken)
  }
}
