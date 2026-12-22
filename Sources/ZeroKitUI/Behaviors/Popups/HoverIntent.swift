// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/popups/{hover,bridge,popup-features}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Times are in seconds, and the owner reports pointer moves between the two parts.

import CoreGraphics
import Foundation

/// Opening by resting the pointer on a trigger: a delay before it opens, a delay before it closes,
/// and an area spanning the trigger and the popup, so the pointer can cross from one to the other.
@MainActor public final class HoverIntent {
  private unowned let host: any UIHost
  private let trigger: () -> CGRect?
  private let popup: () -> CGRect?
  private let closesOnLeave: () -> Bool
  private let closeDelay: () -> Double
  private let close: (PointerInput) -> Void
  private var opening: Cleanup?
  private var closing: Cleanup?
  private var bridge: HoverBridge?

  /// - Parameters:
  ///   - closesOnLeave: Whether leaving should close the popup now: it's open, and the pointer opened it.
  ///   - closeDelay: Seconds before closing once the pointer has left both.
  public init(host: any UIHost, trigger: @escaping @MainActor () -> CGRect?, popup: @escaping @MainActor () -> CGRect?,
              closesOnLeave: @escaping @MainActor () -> Bool, closeDelay: @escaping @MainActor () -> Double,
              close: @escaping @MainActor (PointerInput) -> Void) {
    self.host = host
    self.trigger = trigger
    self.popup = popup
    self.closesOnLeave = closesOnLeave
    self.closeDelay = closeDelay
    self.close = close
  }

  /// Whether the pointer is on its way between the trigger and the popup, when `moved` matters.
  public var isCrossing: Bool { bridge != nil }

  /// Forgets any pending open or close, like after a press.
  public func clear() {
    opening?()
    closing?()
    opening = nil
    closing = nil
    bridge = nil
  }

  /// The pointer entered the trigger or the popup, which keeps an open one open. From the trigger,
  /// `open` runs after `delay`, at once for 0. Touch has no hover, so a tap never counts.
  public func enter(_ input: PointerInput, delay: Double = 0, open: Cleanup? = nil) {
    guard input.kind != .touch else { return }
    closing?()
    closing = nil
    bridge = nil
    guard let open else { return }
    opening?()
    opening = nil
    if delay > 0 { opening = host.after(delay, open) } else { open() }
  }

  /// The pointer left the trigger or the popup. A pending open is dropped. Between the two, the
  /// popup stays open until `moved` reports a point outside the area that spans both.
  ///
  /// - Parameter hearsMoves: Whether the owner calls `moved`. Without it the popup closes unless
  ///   the pointer arrives soon.
  public func leave(_ input: PointerInput, hearsMoves: Bool = true) {
    guard input.kind != .touch else { return }
    opening?()
    opening = nil
    guard closesOnLeave() else { return }
    guard let trigger = trigger(), let popup = popup() else { return scheduleClose(input) }
    let area = HoverBridge(from: trigger, to: popup)
    guard area.contains(input.location) else { return scheduleClose(input) }
    if hearsMoves { bridge = area } else { scheduleClose(input, atLeast: 0.3) }
  }

  /// The pointer moved, anywhere.
  public func moved(_ input: PointerInput) {
    if let bridge, !bridge.contains(input.location) { scheduleClose(input) }
  }

  private func scheduleClose(_ input: PointerInput, atLeast minimum: Double = 0) {
    bridge = nil
    closing?()
    closing = host.after(max(minimum, closeDelay())) { [weak self] in
      self?.closing = nil
      self?.close(input)
    }
  }
}

/// The area a pointer may cross between a trigger and its popup: on either, or anywhere between
/// them, as the convex hull of both boxes grown by `padding`. The pointer can leave the trigger by
/// any edge, even sideways, on its way.
public struct HoverBridge: Sendable {
  private let hull: [CGPoint]

  public init(from trigger: CGRect, to popup: CGRect, padding: CGFloat = 4) {
    var corners: [CGPoint] = []
    for box in [trigger.insetBy(dx: -padding, dy: -padding), popup.insetBy(dx: -padding, dy: -padding)] {
      for x in [box.minX, box.maxX] { corners += [CGPoint(x: x, y: box.minY), CGPoint(x: x, y: box.maxY)] }
    }
    corners.sort { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
    hull = Self.half(corners) + Self.half(corners.reversed())
  }

  public func contains(_ point: CGPoint) -> Bool {
    hull.indices.allSatisfy { Self.cross(hull[$0], hull[($0 + 1) % hull.count], point) >= 0 }
  }

  private static func half(_ points: [CGPoint]) -> [CGPoint] {
    var chain: [CGPoint] = []
    for point in points {
      while chain.count >= 2, cross(chain[chain.count - 2], chain[chain.count - 1], point) <= 0 { chain.removeLast() }
      chain.append(point)
    }
    return chain.dropLast()
  }
  private static func cross(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGFloat {
    (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
  }
}

/// Popups that share one warm-up, like tooltips: only one is open at a time, and while one is open,
/// or closed a moment ago, the next opens without its delay.
@MainActor public final class HoverWarmth {
  /// How long the group stays warm after the last one closed.
  public static let lasts = 0.4
  public private(set) weak var open: AnyObject?
  private var closedAt = -Double.infinity
  private unowned let host: any UIHost
  public init(host: any UIHost) { self.host = host }

  public var isWarm: Bool { open != nil || host.now - closedAt < Self.lasts }
  public func delay(_ delay: Double) -> Double { isWarm ? 0 : delay }
  public func opened(_ member: AnyObject) { open = member }
  public func closed(_ member: AnyObject) {
    guard open === member else { return }
    open = nil
    closedAt = host.now
  }
}
