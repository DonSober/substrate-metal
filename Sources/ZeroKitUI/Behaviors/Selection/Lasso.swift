// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/selection/lasso.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with item frames from its owner, so items that aren't rendered can be selected too.

import CoreGraphics
import Foundation

extension ChangeReason {
  public static let lasso: Self = "lasso"
}

/// Rectangle selection: drag on empty space and every item the rectangle touches is selected, like
/// on the desktop. Shift adds to what was selected. The selection commits once, when the pointer
/// lifts; Escape lets go without selecting.
///
/// Send it the surface's pointer input: `onPointer: { part, input in part.api.lasso.pointer(input, surface: ...) }`.
/// Parts inside the surface that take presses keep theirs, so it starts only on empty space.
@MainActor public final class Lasso {
  /// The rectangle being drawn, relative to the surface, and what it would select.
  public struct Draft: Equatable, Sendable {
    public var rect: CGRect
    public var keys: [String]
    public init(rect: CGRect, keys: [String]) {
      self.rect = rect
      self.keys = keys
    }
  }

  public struct Item: Equatable, Sendable {
    public var key: String
    /// In the canvas's points.
    public var frame: CGRect
    public init(_ key: String, frame: CGRect) {
      self.key = key
      self.frame = frame
    }
  }

  /// How far the pointer moves before a press becomes a rectangle.
  public static let threshold: CGFloat = 3

  private unowned let host: any UIHost
  private let link: StateLink<Draft?>
  private let items: @MainActor () -> [Item]
  private let selected: @MainActor () -> [String]
  private let set: @MainActor ([String], InputEvent) -> Bool
  private let message: (Int) -> String
  private var drag: (start: CGPoint, base: [String], items: [Item], hasMoved: Bool)?

  /// - Parameters:
  ///   - draft: Where the rectangle is kept while one is drawn.
  ///   - items: What can be selected, in order. Read once, as a drag starts.
  ///   - selected: The selection now, which Shift adds to.
  ///   - set: Asks for the new selection, with the reason `.lasso`. Returns false when refused.
  ///   - message: What VoiceOver says when the rectangle lifts.
  public init(
    host: any UIHost, draft: StateLink<Draft?>,
    items: @escaping @MainActor () -> [Item],
    selected: @escaping @MainActor () -> [String],
    set: @escaping @MainActor ([String], InputEvent) -> Bool,
    message: @escaping (Int) -> String = { "\($0) \($0 == 1 ? "item" : "items") selected." }
  ) {
    self.host = host
    link = draft
    self.items = items
    self.selected = selected
    self.set = set
    self.message = message
  }

  public var draft: Draft? { link.get() }
  /// Whether the rectangle being drawn touches an item, or keeps it selected.
  public func touches(_ key: String) -> Bool { draft?.keys.contains(key) ?? false }

  /// Returns true for a press it takes, which captures the pointer for the drag.
  public func pointer(_ input: PointerInput, surface: CGRect) -> Bool {
    switch input.phase {
    case .down:
      guard input.button == 0 else { return false }
      drag = (input.location, input.modifiers.contains(.shift) ? selected() : [], items(), false)
      return true
    case .move:
      guard let start = drag?.start else { return false }
      let (x, y) = (input.location.x, input.location.y)
      if drag?.hasMoved == false {
        guard max(abs(x - start.x), abs(y - start.y)) >= Self.threshold else { return true }
        drag?.hasMoved = true
      }
      draw(CGRect(x: min(start.x, x), y: min(start.y, y), width: abs(x - start.x), height: abs(y - start.y)), surface)
      return true
    case .up, .cancel:
      guard drag != nil else { return false }
      drag = nil
      guard let draft else { return true }
      link.set(nil)
      host.invalidate()
      if input.phase == .up, set(draft.keys, .pointer(input)) { host.announce(message(draft.keys.count)) }
      return true
    case .enter, .leave:
      return false
    }
  }

  private func draw(_ rect: CGRect, _ surface: CGRect) {
    guard let drag else { return }
    let base = Set(drag.base)
    let hit = drag.items.filter { item in
      let frame = item.frame
      return rect.minX < frame.maxX && rect.maxX > frame.minX && rect.minY < frame.maxY && rect.maxY > frame.minY
        && !base.contains(item.key)
    }
    link.set(Draft(rect: rect.offsetBy(dx: -surface.minX, dy: -surface.minY), keys: drag.base + hit.map(\.key)))
    host.invalidate()
  }
}
