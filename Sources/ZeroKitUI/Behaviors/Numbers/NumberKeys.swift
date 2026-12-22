// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/number/keys.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit.

extension NumberRange.Move {
  /// Which arrows step. `vertical` leaves Left and Right to a text caret.
  public enum Arrows: Sendable { case all, horizontal, vertical }

  /// The move a key asks of a numeric control, or nil for keys it leaves alone. Up and Right step
  /// up, Down and Left down; Shift takes the large step and Option the small one; Page Up and Down
  /// take the large step; Home and End go to the bounds. Right to left flips Left and Right on a
  /// horizontal control only. Control and Command are the caller's to check.
  public init?(_ press: KeyPress, axis: Axis = .horizontal, direction: LayoutDirection = .leftToRight,
               arrows: Arrows = .all) {
    let ahead = direction == .rightToLeft && axis == .horizontal ? -1 : 1
    let sign: Int
    switch press.key {
    case .home: self = .min; return
    case .end: self = .max; return
    case .pageUp: self = .step(1, .large); return
    case .pageDown: self = .step(-1, .large); return
    case .up where arrows != .horizontal: sign = 1
    case .down where arrows != .horizontal: sign = -1
    case .right where arrows != .vertical: sign = ahead
    case .left where arrows != .vertical: sign = -ahead
    default: return nil
    }
    self = .step(sign, NumberRange.StepSize(press.modifiers))
  }
}

extension NumberRange.StepSize {
  /// Shift picks the large step and Option the small one.
  public init(_ modifiers: Modifiers) {
    self = modifiers.contains(.shift) ? .large : modifiers.contains(.option) ? .small : .step
  }
}
