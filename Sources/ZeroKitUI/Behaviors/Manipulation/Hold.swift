// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/direct-manipulation/hold.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Without key-up events a held key is known by its repeats.

import CoreGraphics
import Foundation

/// Press and hold: a long press that opens a menu, a button held to confirm, a stepper that repeats.
/// A short press clicks, through `onClick`; one that's held or canceled doesn't.
///
/// Send it the part's `onPointer`, `onKey` and `onFocus`. A pointer is timed. A key counts as held
/// only while its repeats arrive, so a lost key-up can never leave it firing, and its release is taken
/// `releaseWait` after the last one unless the app calls `keyUp`.
@MainActor public final class Hold {
  /// The event that started a press.
  public struct Press {
    public var event: InputEvent
    public var source: ChangeSource { event.source }
    /// How many times it has been held for, from 1. 0 as it starts.
    public var count = 0
  }

  public struct End {
    public var press: Press
    /// Lasted past `delay`.
    public var isHeld: Bool
    /// Ended without a release: moved past `tolerance`, Escape, or focus left.
    public var isCanceled: Bool
  }

  public struct Options {
    /// How long a press lasts before it's held, in seconds.
    public var delay = 0.5
    /// Runs `onHold` again this often while held. Without it, `onHold` runs once.
    public var repeats: Double?
    /// How far a pointer moves before it's held, in points, before the press is canceled.
    public var tolerance: CGFloat = 10
    /// The keys that press it. Empty leaves keys alone.
    public var keys: Set<Key> = [.space, .enter]
    /// Whether a press can't start, and a held one stops repeating.
    public var isDisabled: () -> Bool = { false }
    /// Runs as a press starts. Return false to ignore it.
    public var onPress: (Press) -> Bool = { _ in true }
    /// Runs once held, then every `repeats`. Return false to stop repeating, like at a bound.
    public var onHold: (Press) -> Bool = { _ in true }
    /// Runs once when the press ends.
    public var onEnd: (End) -> Void = { _ in }
    /// A short press that was released.
    public var onClick: (InputEvent) -> Void = { _ in }
    public init() {}
  }

  /// How long a key can go without repeating before it counts as released.
  public static let releaseWait = 0.5

  public var options: Options
  private unowned let host: any UIHost
  private var press: Press?
  private var started = 0.0
  private var origin = CGPoint.zero
  private var held = false { didSet { if held != oldValue { host.invalidate() } } }
  private var stopped = false
  private var lastTick = 0.0
  private var timer: Cleanup?
  private var presses = 0

  public init(host: any UIHost, options: Options = Options()) {
    self.host = host
    self.options = options
  }

  public var isPressed: Bool { press != nil }
  /// Whether the press has lasted past `delay`.
  public var isHeld: Bool { held }
  /// How much of `delay` has gone, from 0 to 1, to fill a hold-to-confirm button. Draw every frame while pressed.
  public var progress: Double {
    guard press != nil else { return 0 }
    return held || options.delay <= 0 ? 1 : min(1, max(0, (host.now - started) / options.delay))
  }

  public func pointer(_ input: PointerInput) -> Bool {
    switch input.phase {
    case .enter, .leave: return false
    case .down:
      if case .pointer = press?.event { end(isCanceled: true) }
      guard input.button == 0, start(.pointer(input)) else { return false }
      origin = input.location
      wait(options.delay)
      return true
    case .move:
      guard case .pointer = press?.event else { return false }
      if !held, hypot(input.location.x - origin.x, input.location.y - origin.y) > options.tolerance { end(isCanceled: true) }
      return true
    case .up, .cancel:
      guard case .pointer = press?.event else { return false }
      end(isCanceled: input.phase == .cancel)
      return true
    }
  }

  public func key(_ input: KeyPress) -> Bool {
    if input.key == .escape, isPressed {
      end(isCanceled: true)
      return true
    }
    guard options.keys.contains(input.key) else { return false }
    if input.isRepeat {
      // One that ended early, or that was canceled, keeps its key until it comes up.
      guard case .key(let down) = press?.event, down.key == input.key else { return true }
      let now = host.now
      if now - started >= options.delay, !held || now - lastTick >= options.repeats ?? .infinity { tick() }
      if isPressed { awaitRelease() }
      return true
    }
    guard !input.isShortcut else { return false }
    if case .key = press?.event { end(isCanceled: false) }
    guard start(.key(input)) else { return false }
    awaitRelease()
    return true
  }

  /// The key came up. Ends the press at once rather than after `releaseWait`.
  public func keyUp(_ key: Key) {
    if case .key(let down) = press?.event, down.key == key { end(isCanceled: false) }
  }

  /// Focus leaving cancels the press.
  public func focus(_ input: FocusInput) { if !input.isFocused { end(isCanceled: true) } }

  /// Stops a press under way without calling `onEnd`, like when the part goes away.
  public func stop() {
    presses += 1
    timer?()
    timer = nil
    held = false
    if press != nil {
      press = nil
      host.invalidate()
    }
  }

  private func start(_ event: InputEvent) -> Bool {
    let press = Press(event: event)
    guard self.press == nil, !options.isDisabled() else { return false }
    let id = presses
    guard options.onPress(press), id == presses else { return false }
    self.press = press
    started = host.now
    held = false
    stopped = false
    host.invalidate()
    return true
  }

  private func wait(_ seconds: Double) {
    timer?()
    timer = host.after(seconds) { [weak self] in
      guard let self else { return }
      tick()
      if held, !stopped, let repeats = options.repeats { wait(repeats) }
    }
  }

  private func awaitRelease() {
    timer?()
    timer = host.after(Self.releaseWait) { [weak self] in self?.end(isCanceled: false) }
  }

  private func tick() {
    guard var current = press, !options.isDisabled() else { return stopped = true }
    guard !stopped else { return }
    current.count += 1
    press = current
    held = true
    lastTick = host.now
    // It may have ended the press.
    if !options.onHold(current) { stopped = true }
  }

  private func end(isCanceled: Bool) {
    guard let press else { return }
    let wasHeld = held
    stop()
    options.onEnd(End(press: press, isHeld: wasHeld, isCanceled: isCanceled))
    if !wasHeld, !isCanceled { options.onClick(press.event) }
  }
}
