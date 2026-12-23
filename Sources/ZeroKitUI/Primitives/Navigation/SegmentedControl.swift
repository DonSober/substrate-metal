// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/segmented-control/segmented-control.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. The indicator is one highlight the renderer moves to the
// checked item's frame.

import Foundation

/// A segmented control: a radio group drawn as a row of segments, with one highlight behind the
/// checked one. It takes `RadioGroup.Options`, with `axis` horizontal unless set, and
/// `State.direction` says which way the highlight last moved.
@MainActor public enum SegmentedControl {
  public typealias Options = RadioGroup.Options
  public typealias State = RadioGroup.State
  public typealias Api = RadioGroup.Api
  public typealias Instance = RadioGroup.Instance

  public static let primitive = RadioGroup.define("segmentedControl", axis: .horizontal)
}
