// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/motion/spring.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, in seconds and points per second.

import CoreGraphics
import Foundation

/// A damped spring solved ahead of time, so a frame samples it at any moment. It starts
/// `displacement` points from its target, which is at 0, moving at `velocity` points per second.
public struct GestureSpring: Sendable, Equatable {
  private enum Kind: Sendable, Equatable { case under(damped: Double, b: Double), critical(b: Double), over(fast: Double, slow: Double, fastWeight: Double, slowWeight: Double) }
  private let start: Double
  private let decay: Double
  private let kind: Kind

  /// - Parameters:
  ///   - response: The period in seconds.
  ///   - dampingRatio: 1 for no bounce, below 1 to bounce.
  public init(response: Double, dampingRatio: Double, displacement: CGFloat, velocity: CGFloat = 0) {
    let omega = 2 * .pi / response, x = Double(displacement), v = Double(velocity)
    start = x
    if abs(dampingRatio - 1) < 1e-6 {
      decay = omega
      kind = .critical(b: v + omega * x)
    } else if dampingRatio < 1 {
      decay = dampingRatio * omega
      let damped = omega * (1 - dampingRatio * dampingRatio).squareRoot()
      kind = .under(damped: damped, b: (v + decay * x) / damped)
    } else {
      decay = 0
      let root = (dampingRatio * dampingRatio - 1).squareRoot()
      let fast = -omega * (dampingRatio + root), slow = -omega * (dampingRatio - root)
      let slowWeight = (v - fast * x) / (slow - fast)
      kind = .over(fast: fast, slow: slow, fastWeight: x - slowWeight, slowWeight: slowWeight)
    }
  }

  /// Points from the target, `time` seconds in.
  public func position(at time: Double) -> CGFloat {
    switch kind {
    case .under(let damped, let b): CGFloat(exp(-decay * time) * (start * cos(damped * time) + b * sin(damped * time)))
    case .critical(let b): CGFloat(exp(-decay * time) * (start + b * time))
    case .over(let fast, let slow, let fastWeight, let slowWeight):
      CGFloat(slowWeight * exp(slow * time) + fastWeight * exp(fast * time))
    }
  }

  public func velocity(at time: Double) -> CGFloat {
    switch kind {
    case .under(let damped, let b):
      CGFloat(exp(-decay * time)
        * ((b * damped - decay * start) * cos(damped * time) - (start * damped + decay * b) * sin(damped * time)))
    case .critical(let b): CGFloat(exp(-decay * time) * (b - decay * (start + b * time)))
    case .over(let fast, let slow, let fastWeight, let slowWeight):
      CGFloat(slowWeight * slow * exp(slow * time) + fastWeight * fast * exp(fast * time))
    }
  }

  /// When the spring is both near its target and slow, which skips the moments a bouncing one passes
  /// the target at speed.
  public func settleTime(positionTolerance: CGFloat = 0.5, velocityTolerance: CGFloat = 20, limit: Double = 10) -> Double {
    for step in 0...max(0, Int(limit * 1000)) {
      let time = Double(step) / 1000
      if abs(position(at: time)) <= positionTolerance, abs(velocity(at: time)) <= velocityTolerance { return time }
    }
    return limit
  }
}
