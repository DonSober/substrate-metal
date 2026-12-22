// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/direct-manipulation/resize.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. The draft is the behavior's, which the renderer reads.

import CoreGraphics
import Foundation

/// Resizes boxes by their edges and corners, and moves them: a crop on an image, a widget on a
/// dashboard. A pointer changes `draft` and the drop commits once. Arrows on a focused handle move its
/// edges, and screen readers hear the new size.
@MainActor public final class Resize {
  /// The edge or corner a handle drags, or `move` for the whole box.
  public enum Handle: String, CaseIterable, Sendable {
    case top, right, bottom, left, topLeft, topRight, bottomLeft, bottomRight, move

    var isLeft: Bool { self == .left || self == .topLeft || self == .bottomLeft }
    var isRight: Bool { self == .right || self == .topRight || self == .bottomRight }
    var isTop: Bool { self == .top || self == .topLeft || self == .topRight }
    var isBottom: Bool { self == .bottom || self == .bottomLeft || self == .bottomRight }
    var isEdge: Bool { self == .top || self == .right || self == .bottom || self == .left }

    /// The cursor that shows what it does.
    public var cursor: Cursor {
      switch self {
      case .top, .bottom: .vertical
      case .left, .right: .horizontal
      case .topRight, .bottomLeft: .risingDiagonal
      case .topLeft, .bottomRight: .fallingDiagonal
      case .move: .move
      }
    }
  }

  public enum Cursor: Sendable { case horizontal, vertical, risingDiagonal, fallingDiagonal, move }

  public struct Limits: Sendable {
    /// The area the box stays inside.
    public var bounds: CGRect?
    public var min: CGSize
    public var max: CGSize?
    /// Width over height, kept while it resizes.
    public var aspect: CGFloat?
    public init(bounds: CGRect? = nil, min: CGSize = CGSize(width: 1, height: 1), max: CGSize? = nil, aspect: CGFloat? = nil) {
      self.bounds = bounds
      self.min = min
      self.max = max
      self.aspect = aspect
    }
  }

  /// The box a pointer is changing.
  public struct Draft: Equatable, Sendable {
    public var key: String
    public var handle: Handle
    public var box: CGRect
    public var guides: [SnapGuide] = []
  }

  public struct Change {
    /// `.drag`, `.resizeKey` or `.imperative`.
    public var reason: ChangeReason
    public var event: InputEvent?
    public init(reason: ChangeReason = .imperative, event: InputEvent? = nil) {
      self.reason = reason
      self.event = event
    }
  }

  public struct Message {
    public var key: String
    public var label: String
    public var handle: Handle
    public var box: CGRect
  }

  public struct Options {
    /// The bounds, sizes and ratio of each box. Without a ratio, Shift on a corner keeps the one the
    /// box had when the drag started.
    public var limits: (String) -> Limits = { _ in Limits() }
    /// The grid a dropped box lands on, and how far an arrow moves an edge.
    public var step: CGFloat = 1
    /// How far Shift with an arrow, or Page Up and Page Down, moves an edge. Ten steps by default.
    public var largeStep: CGFloat?
    /// Points on screen per unit, like a canvas's zoom.
    public var scale: () -> CGFloat = { 1 }
    /// Changes the box a drag makes on every step, after the limits, to pull its edges onto something near.
    public var snap: ((_ box: CGRect, _ key: String, _ handle: Handle, _ input: PointerInput) -> (box: CGRect, guides: [SnapGuide]))?
    /// Runs with each draft, and nil when a drag ends, before a drop commits.
    public var onDraftChange: (Draft?) -> Void = { _ in }
    /// A press that didn't move.
    public var onTap: ((String, PointerInput) -> Void)?
    public var isDisabled: (String) -> Bool = { _ in false }
    public var label: (String) -> String = { $0 }
    public var message: (Message) -> String = Resize.message
    public init() {}
  }

  public var options: Options
  public private(set) var draft: Draft?
  private unowned let host: any UIHost
  private let boxes: () -> [String: CGRect]
  private let set: ([String: CGRect], Change) -> Bool
  private let drag = Drag()
  // An event a handle left alone goes on to the box around it, whose `move` mustn't take it.
  private var declinedKey: KeyPress?
  private var declinedPress: PointerInput?

  /// `set` asks for new boxes and returns whether they went through.
  public init(host: any UIHost, boxes: @escaping () -> [String: CGRect],
              set: @escaping ([String: CGRect], Change) -> Bool, options: Options = Options()) {
    self.host = host
    self.boxes = boxes
    self.set = set
    self.options = options
  }

  public nonisolated static func message(_ message: Message) -> String {
    let box = message.box
    return message.handle == .move
      ? "\(message.label) moved to \(manipulationNumber(box.minX)), \(manipulationNumber(box.minY))."
      : "\(message.label) resized to \(manipulationNumber(box.width)) by \(manipulationNumber(box.height))."
  }

  // MARK: Geometry

  /// The box a handle makes when its edges move by `offset` from `from`, within the limits.
  public nonisolated static func box(from: CGRect, handle: Handle, by offset: CGVector, limits: Limits = Limits()) -> CGRect {
    let left = limits.bounds?.minX ?? -.infinity, right = limits.bounds?.maxX ?? .infinity
    let top = limits.bounds?.minY ?? -.infinity, bottom = limits.bounds?.maxY ?? .infinity
    func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { min(max(value, low), high) }
    if handle == .move {
      return CGRect(x: clamp(from.minX + offset.dx, left, max(left, right - from.width)),
                    y: clamp(from.minY + offset.dy, top, max(top, bottom - from.height)),
                    width: from.width, height: from.height)
    }
    let most = limits.max ?? CGSize(width: CGFloat.infinity, height: CGFloat.infinity)
    let sideways = handle.isLeft || handle.isRight, upright = handle.isTop || handle.isBottom
    // The edges that stay put, and how far the moving ones may go.
    let anchorX = handle.isLeft ? from.maxX : from.minX
    let anchorY = handle.isTop ? from.maxY : from.minY
    let roomX = min(most.width, handle.isLeft ? anchorX - left : right - anchorX)
    let roomY = min(most.height, handle.isTop ? anchorY - top : bottom - anchorY)
    var width = from.width + (handle.isLeft ? -offset.dx : handle.isRight ? offset.dx : 0)
    var height = from.height + (handle.isTop ? -offset.dy : handle.isBottom ? offset.dy : 0)
    if let ratio = limits.aspect, ratio > 0 {
      // A corner follows whichever edge moved further; an edge sets the other side.
      let widthLeads = !sideways ? false : !upright ? true
        : from.width > 0 && from.height > 0
          ? abs(width / from.width - 1) >= abs(height / from.height - 1) : width >= height * ratio
      if !widthLeads { width = height * ratio }
      // An edge grows the other side about the box's middle, so it has room on both sides of it.
      let fitX = sideways ? roomX : 2 * min(from.midX - left, right - from.midX, most.width / 2)
      let fitY = upright ? roomY : 2 * min(from.midY - top, bottom - from.midY, most.height / 2)
      width = clamp(width, max(limits.min.width, limits.min.height * ratio), min(fitX, fitY * ratio))
      height = width / ratio
    } else {
      width = clamp(width, limits.min.width, max(limits.min.width, roomX))
      height = clamp(height, limits.min.height, max(limits.min.height, roomY))
    }
    return CGRect(
      x: handle.isLeft ? anchorX - width : handle.isRight ? anchorX : from.minX + (from.width - width) / 2,
      y: handle.isTop ? anchorY - height : handle.isBottom ? anchorY : from.minY + (from.height - height) / 2,
      width: width, height: height)
  }

  // MARK: Reading and changing

  /// The box as it shows now: the draft's while a pointer drags it.
  public func box(_ key: String) -> CGRect? { draft?.key == key ? draft?.box : boxes()[key] }
  /// The handle being dragged on a box.
  public func dragging(_ key: String) -> Handle? { draft?.key == key ? draft?.handle : nil }

  /// Sets a box, in one change. Returns whether it went through.
  @discardableResult public func resize(_ key: String, to box: CGRect, handle: Handle = .bottomRight, _ change: Change = Change()) -> Bool {
    var next = boxes()
    guard next[key] != box else { return false }
    next[key] = box
    guard set(next, change) else { return false }
    host.announce(options.message(Message(key: key, label: options.label(key), handle: handle, box: box)), priority: .assertive)
    return true
  }

  /// Moves a handle's edges by an offset, within the limits.
  @discardableResult public func resize(_ key: String, _ handle: Handle, by offset: CGVector, _ change: Change = Change()) -> Bool {
    guard let from = boxes()[key], !options.isDisabled(key) else { return false }
    return resize(key, to: Self.box(from: from, handle: handle, by: offset, limits: options.limits(key)), handle: handle, change)
  }

  // MARK: Input

  /// Arrows move the handle's edges, or the box for `move`. On an edge, Home and End take the box to
  /// its smallest and largest, and Page Up and Page Down move the edge by `largeStep`: up and down for
  /// top and bottom, growing and shrinking for the sides.
  public func key(_ input: KeyPress, on key: String, _ handle: Handle) -> Bool {
    if handle == .move, declinedKey == input {
      declinedKey = nil
      return false
    }
    let taken = move(input, key, handle)
    declinedKey = !taken && handle != .move ? input : nil
    return taken
  }

  private func move(_ input: KeyPress, _ key: String, _ handle: Handle) -> Bool {
    guard !input.isShortcut else { return false }
    let change = Change(reason: .resizeKey, event: .key(input))
    let large = options.largeStep ?? options.step * 10
    if let arrow = input.arrow {
      // An edge moves along its own axis only.
      if handle == .top || handle == .bottom, arrow.dx != 0 { return false }
      if handle == .left || handle == .right, arrow.dy != 0 { return false }
      let by = input.modifiers.contains(.shift) ? large : options.step
      resize(key, handle, by: CGVector(dx: arrow.dx * by, dy: arrow.dy * by), change)
      return true
    }
    guard handle.isEdge, let from = boxes()[key], !options.isDisabled(key) else { return false }
    let grows: CGFloat = handle == .bottom || handle == .right ? 1 : -1
    let by: CGFloat
    switch input.key {
    case .home: by = -.infinity * grows
    case .end: by = .infinity * grows
    case .pageUp: by = (handle == .right ? 1 : -1) * large
    case .pageDown: by = (handle == .right ? -1 : 1) * large
    default: return false
    }
    let isUpright = handle == .top || handle == .bottom
    let box = Self.box(from: from, handle: handle, by: CGVector(dx: isUpright ? 0 : by, dy: isUpright ? by : 0), limits: options.limits(key))
    // With no maximum or bounds, End has no largest size to go to.
    guard box.width.isFinite, box.height.isFinite else { return false }
    resize(key, to: box, handle: handle, change)
    return true
  }

  /// Drags a handle, or the box with `move`.
  public func pointer(_ input: PointerInput, on key: String, _ handle: Handle) -> Bool {
    if handle == .move, input.phase == .down, declinedPress == input {
      declinedPress = nil
      return false
    }
    let taken = drag.pointer(input) {
      guard let from = boxes()[key], !options.isDisabled(key) else { return nil }
      return gesture(key, onStart: Draft(key: key, handle: handle, box: from)) { [unowned self] offset, input in
        var limits = options.limits(key)
        if limits.aspect == nil, input.modifiers.contains(.shift), from.height > 0 { limits.aspect = from.width / from.height }
        return (handle, Self.box(from: from, handle: handle, by: offset, limits: limits))
      }
    }
    if input.phase == .down { declinedPress = !taken && handle != .move ? input : nil }
    return taken
  }

  /// Draws a new box from a press on empty space: the drag pulls a corner out from `at`, the press in
  /// box units, and the drop commits it under `key`. Until then `box(key)` is the one to show. Shift
  /// keeps it square.
  public func draw(_ input: PointerInput, _ key: String, at point: CGPoint) -> Bool {
    drag.pointer(input) {
      guard !options.isDisabled(key) else { return nil }
      let from = CGRect(origin: point, size: .zero)
      return gesture(key, onStart: Draft(key: key, handle: .bottomRight, box: from)) { [unowned self] offset, input in
        var limits = options.limits(key)
        if limits.aspect == nil, input.modifiers.contains(.shift) { limits.aspect = 1 }
        let handle: Handle = offset.dy < 0 ? (offset.dx < 0 ? .topLeft : .topRight) : offset.dx < 0 ? .bottomLeft : .bottomRight
        return (handle, Self.box(from: from, handle: handle, by: offset, limits: limits))
      }
    }
  }

  /// Puts a dragged box back.
  public func cancel() { drag.cancel() }

  private func gesture(_ key: String, onStart first: Draft, box: @escaping (CGVector, PointerInput) -> (Handle, CGRect)) -> DragGesture {
    DragGesture(
      threshold: Drag.threshold,
      onStart: { [unowned self] _ in
        setDraft(first)
        return true
      },
      onMove: { [unowned self] sample in
        let scale = options.scale()
        let (handle, next) = box(CGVector(dx: sample.translation.dx / scale, dy: sample.translation.dy / scale), sample.input)
        let snapped = options.snap?(next, key, handle, sample.input) ?? (box: next, guides: [])
        setDraft(Draft(key: key, handle: handle, box: snapped.box, guides: snapped.guides))
      },
      onEnd: { [unowned self] sample, isCanceled in
        guard let ended = draft else { return }
        setDraft(nil)
        guard !isCanceled else { return }
        let step = options.step
        let box = CGRect(
          x: ManipulationGrid.round(ended.box.minX, to: step), y: ManipulationGrid.round(ended.box.minY, to: step),
          width: ManipulationGrid.round(ended.box.width, to: step), height: ManipulationGrid.round(ended.box.height, to: step))
        resize(key, to: box, handle: ended.handle, Change(reason: .drag, event: sample.event))
      },
      onTap: { [unowned self] in options.onTap?(key, $0) })
  }

  private func setDraft(_ next: Draft?) {
    draft = next
    options.onDraftChange(next)
    host.invalidate()
  }
}

extension ChangeReason { public static let resizeKey: Self = "resize-key" }
