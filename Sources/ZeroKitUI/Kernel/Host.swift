// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/kernel.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with a UIHost in place of the DOM.

import CoreGraphics
import Foundation

public typealias Cleanup = @MainActor () -> Void

/// Names one part: an instance's slot and, among many in it, its key. `description` is the ID the
/// adapter gives hit regions and accessibility.
public struct PartRef: Hashable, Sendable, CustomStringConvertible {
  public var instance: String
  public var slot: String
  public var key: String
  public init(_ instance: String, _ slot: String, _ key: String = "") {
    self.instance = instance
    self.slot = slot
    self.key = key
  }
  public var description: String { key.isEmpty ? "\(instance)/\(slot)" : "\(instance)/\(slot):\(key)" }
}

public enum AnnouncementPriority: Sendable { case polite, assertive }

/// Hears what goes on across the whole canvas, which parts, hearing only their own input, can't.
public struct HostObserver {
  /// After the host dealt with a pointer event.
  public var pointer: @MainActor (PointerInput) -> Void
  /// After focus moved or was lost.
  public var focus: @MainActor (PartRef?) -> Void
  /// The window became key, or stopped being it.
  public var window: @MainActor (_ isKey: Bool) -> Void
  /// Something asked for a part to be brought into view, like VoiceOver moving to it.
  public var reveal: @MainActor (PartRef) -> Void
  public init(pointer: @escaping @MainActor (PointerInput) -> Void = { _ in },
              focus: @escaping @MainActor (PartRef?) -> Void = { _ in },
              window: @escaping @MainActor (_ isKey: Bool) -> Void = { _ in },
              reveal: @escaping @MainActor (PartRef) -> Void = { _ in }) {
    self.pointer = pointer
    self.focus = focus
    self.window = window
    self.reveal = reveal
  }
}

/// What behaviors need from the outside, in place of the DOM. `UIRuntime` is the one there
/// is; the ZeroKit adapter feeds it input and draws its tree.
@MainActor public protocol UIHost: AnyObject {
  /// Seconds, monotonic.
  var now: Double { get }
  var layoutDirection: LayoutDirection { get }
  var reducesMotion: Bool { get }
  /// The canvas, in points.
  var viewport: CGRect { get }
  var layers: LayerStack { get }

  var focused: PartRef? { get }
  /// Whether something that isn't a part has the keyboard, like a page's own text field. Then a nil
  /// `focused` isn't focus lost, and nothing should bring it back.
  var hasFocusElsewhere: Bool { get }
  /// How the last input arrived, so focus moved by code shows a ring only after the keyboard.
  var lastInput: ChangeSource { get }
  /// Moves focus to a bound part whose policy isn't `none`, telling both parts. Nil clears it.
  @discardableResult func focus(_ ref: PartRef?) -> Bool

  /// A bound part, by name.
  func part(_ ref: PartRef) -> AnyPart?
  /// Whether `ref` is `ancestor` or was rendered inside it.
  func isInside(_ ref: PartRef, _ ancestor: PartRef) -> Bool
  /// The bound parts that can take Tab inside `container`, or everywhere, in order.
  func tabStops(in container: PartRef?) -> [PartRef]
  /// Scrolls a part into view.
  func reveal(_ ref: PartRef)

  func observe(_ observer: HostObserver) -> Cleanup
  /// Asks for another frame.
  func invalidate()
  /// Which reading of bound values is current while a render is under way, or nil between renders. A control whose
  /// values are bound reads them once for each number, not each time one of its parts is asked for.
  var boundReading: Int? { get }
  /// Something bound values may come from changed during a render, so every control reads them again.
  func boundValuesChanged()
  func after(_ seconds: Double, _ body: @escaping Cleanup) -> Cleanup
  /// Runs `body` each frame with its time step until it returns false or the cleanup runs.
  func onFrame(_ body: @escaping @MainActor (Double) -> Bool) -> Cleanup
  /// Has assistive technology speak a message.
  func announce(_ message: String, priority: AnnouncementPriority)
}

extension UIHost {
  public func announce(_ message: String) { announce(message, priority: .polite) }
  public func frame(of ref: PartRef) -> CGRect? { part(ref)?.frame }
}

/// Holds what a store or host hands out, and runs it once.
@MainActor public final class CleanupBag {
  private var items: [Cleanup] = []
  public init() {}
  public func add(_ cleanup: Cleanup?) { if let cleanup { items.append(cleanup) } }
  public func run() {
    let running = items
    items = []
    for item in running { item() }
  }
}
