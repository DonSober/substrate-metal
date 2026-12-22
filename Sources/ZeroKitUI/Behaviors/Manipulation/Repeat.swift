// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/direct-manipulation/repeat.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Built on Hold, whose keyboard rules it shares.

import CoreGraphics
import Foundation

/// Steps once when pressed, then keeps stepping while held, like a stepper's arrows. A mouse or a key
/// steps as it goes down; a finger or a pen on release, or once held, so a scroll that starts there
/// never steps. Repeats wait while the pointer is off the part and go on when it comes back.
///
/// Send it the part's `onPointer`, `onKey` and `onFocus`, and `press` for a screen reader's.
@MainActor public final class Repeat {
  public struct Step {
    /// What's behind the step.
    public var event: InputEvent
    /// Which step of the press this is, from 1.
    public var count: Int
    public var source: ChangeSource { event.source }
  }

  public struct Options {
    /// How long a press lasts before it repeats, in seconds.
    public var delay = 0.4
    /// How often it steps while held.
    public var interval = 0.06
    public var keys: Set<Key> = [.space, .enter]
    public var isDisabled: () -> Bool = { false }
    /// Runs as a press starts. Return false to ignore it.
    public var onPress: (Hold.Press) -> Bool = { _ in true }
    /// Return false to stop repeating, like at a bound.
    public var onStep: (Step) -> Bool
    /// Runs once when a press ends, with its last step.
    public var onEnd: (Step) -> Void = { _ in }
    public init(onStep: @escaping (Step) -> Bool) { self.onStep = onStep }
  }

  public var options: Options { didSet { configure() } }
  private let hold: Hold
  private var count = 0
  private var stopped = false
  private var isInside = true

  public init(host: any UIHost, options: Options) {
    self.options = options
    hold = Hold(host: host)
    configure()
  }

  public var isPressed: Bool { hold.isPressed }

  /// `frame` is the part's, which repeats pause outside of.
  public func pointer(_ input: PointerInput, in frame: CGRect) -> Bool {
    if input.phase == .down || input.phase == .move || input.phase == .up { isInside = frame.contains(input.location) }
    return hold.pointer(input)
  }
  public func key(_ input: KeyPress) -> Bool { hold.key(input) }
  public func keyUp(_ key: Key) { hold.keyUp(key) }
  public func focus(_ input: FocusInput) { hold.focus(input) }
  public func stop() { hold.stop() }

  /// A press with nothing held behind it, like a screen reader's: one step.
  public func press(_ event: InputEvent) {
    guard !options.isDisabled() else { return }
    let step = Step(event: event, count: 1)
    _ = options.onStep(step)
    options.onEnd(step)
  }

  private func configure() {
    hold.options.delay = options.delay
    hold.options.repeats = options.interval
    hold.options.tolerance = .infinity
    hold.options.keys = options.keys
    hold.options.isDisabled = options.isDisabled
    hold.options.onPress = { [unowned self] press in
      guard options.onPress(press) else { return false }
      count = 0
      stopped = false
      if !Self.waits(press.source) { _ = step(press.event) }
      return true
    }
    hold.options.onHold = { [unowned self] press in !isInside || step(press.event) }
    hold.options.onEnd = { [unowned self] end in
      if Self.waits(end.press.source), !end.isHeld, !end.isCanceled, isInside, !options.isDisabled() {
        _ = step(end.press.event)
      }
      isInside = true
      options.onEnd(Step(event: end.press.event, count: count))
    }
  }

  private static func waits(_ source: ChangeSource) -> Bool { source == .touch || source == .pen }

  private func step(_ event: InputEvent) -> Bool {
    guard !stopped else { return false }
    count += 1
    stopped = !options.onStep(Step(event: event, count: count))
    return !stopped
  }
}
