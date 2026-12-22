// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/drag-and-drop/pointer.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. The runtime captures the pointer, so a drag only reads the events its part gets, one report per event.

import CoreGraphics
import Foundation

/// Follows one press of a part until it lifts: a slider, a splitter, an item dragged somewhere. Send
/// it everything the part's `onPointer` gets. One at a time: a new press means the last one's release
/// was missed, and cancels it.
///
/// ```swift
/// onPointer: { part, input in
///   part.api.drag.pointer(input) { DragGesture(onMove: { part.api.move(to: $0.location) }, onEnd: …) }
/// }
/// ```
///
/// Taking the press keeps the runtime from sending `press`, so a part that's also a button does its
/// action in `onTap`. When the part leaves the screen mid-drag its events stop: call `cancel` from its
/// `bind` cleanup, or keep it rendered.
@MainActor public final class Drag {
  /// How far a press moves, along either axis, before it's a drag rather than a click.
  public static let threshold: CGFloat = 3

  /// Where the pointer is in a drag.
  public struct Sample {
    public var location: CGPoint
    /// Where the press was.
    public var start: CGPoint
    /// Since the last report.
    public var movement: CGVector
    public var input: PointerInput
    /// From the press. Measure from here rather than adding up `movement`, so nothing drifts.
    public var translation: CGVector { CGVector(dx: location.x - start.x, dy: location.y - start.y) }
    public var event: InputEvent { .pointer(input) }
  }

  private var gesture: DragGesture?
  private var down: PointerInput?
  private var last: Sample?
  /// The press has become a drag.
  public private(set) var isDragging = false
  public var isPressed: Bool { down != nil }
  public init() {}

  /// Handles any phase. On a press it asks for the gesture to start, which can be nil to refuse, and
  /// returns whether it took it.
  public func pointer(_ input: PointerInput, begin: () -> DragGesture? = { nil }) -> Bool {
    switch input.phase {
    case .enter, .leave: return false
    case .down:
      if isPressed { cancel() }
      guard let gesture = begin(), gesture.buttons.contains(input.button) else { return false }
      self.gesture = gesture
      down = input
      last = Sample(location: input.location, start: input.location, movement: .zero, input: input)
      isDragging = gesture.threshold <= 0 && gesture.onStart == nil && gesture.pick == nil
      return true
    case .move:
      guard isPressed else { return false }
      move(input)
      return true
    case .up:
      guard isPressed else { return false }
      if let last, last.location != input.location { move(input) }
      guard let gesture, var last else { return true }
      let wasDragging = isDragging
      last.input = input
      stop()
      wasDragging ? gesture.onEnd(last, false) : gesture.onTap?(input)
      return true
    case .cancel:
      guard isPressed else { return false }
      cancel()
      return true
    }
  }

  private func move(_ input: PointerInput) {
    guard let gesture, let previous = last else { return }
    let sample = Sample(
      location: input.location, start: previous.start,
      movement: CGVector(dx: input.location.x - previous.location.x, dy: input.location.y - previous.location.y),
      input: input)
    if !isDragging {
      let by = sample.translation
      if let pick = gesture.pick {
        guard let picked = pick(sample) else { return }
        if !picked { return stop() }
      } else if gesture.threshold > 0, abs(by.dx) < gesture.threshold, abs(by.dy) < gesture.threshold {
        return
      }
      isDragging = true
      if gesture.onStart?(sample) == false { return stop() }
    }
    last = sample
    gesture.onMove(sample)
  }

  /// Ends the drag as canceled, where the pointer last was, so its draft goes back.
  public func cancel() {
    let ended = isDragging ? gesture : nil
    let sample = last
    stop()
    if let ended, let sample { ended.onEnd(sample, true) }
  }

  /// Lets go without telling anyone.
  public func stop() {
    gesture = nil
    down = nil
    last = nil
    isDragging = false
  }
}

/// What a drag does. With no threshold, `onStart` or `pick`, the press itself starts it.
@MainActor public struct DragGesture {
  public var threshold: CGFloat
  /// The buttons that drag: 0 is the primary.
  public var buttons: Set<Int>
  /// Decides from each move, in place of `threshold`: nil keeps waiting, false lets the press go,
  /// like one that turned out to be a scroll.
  public var pick: ((Drag.Sample) -> Bool?)?
  /// Runs once, as the press becomes a drag, before its first `onMove`. Return false to refuse it.
  public var onStart: ((Drag.Sample) -> Bool)?
  public var onMove: (Drag.Sample) -> Void
  /// Runs once for a drag that started, with whether it was cut short, like by Escape.
  public var onEnd: (Drag.Sample, _ isCanceled: Bool) -> Void
  /// The press lifted before it became a drag: a click.
  public var onTap: ((PointerInput) -> Void)?

  public init(
    threshold: CGFloat = 0, buttons: Set<Int> = [0], pick: ((Drag.Sample) -> Bool?)? = nil,
    onStart: ((Drag.Sample) -> Bool)? = nil, onMove: @escaping (Drag.Sample) -> Void,
    onEnd: @escaping (Drag.Sample, _ isCanceled: Bool) -> Void = { _, _ in }, onTap: ((PointerInput) -> Void)? = nil
  ) {
    self.threshold = threshold
    self.buttons = buttons
    self.pick = pick
    self.onStart = onStart
    self.onMove = onMove
    self.onEnd = onEnd
    self.onTap = onTap
  }
}

/// A dragged item as it follows the pointer, for the renderer to draw above everything else.
public struct DragPreview: Equatable, Sendable {
  public var key: String
  /// How many items move with it, itself included.
  public var count: Int
  /// Where the item was when it was pressed.
  public var origin: CGRect
  /// How far the pointer has moved since.
  public var offset: CGVector
  /// Where to draw it now.
  public var frame: CGRect { origin.offsetBy(dx: offset.dx, dy: offset.dy) }
  /// How far to shift an item drawn in its place in the list, at `frame`, so it stays under the
  /// pointer as the list moves it.
  public func offset(from frame: CGRect) -> CGVector {
    CGVector(dx: self.frame.minX - frame.minX, dy: self.frame.minY - frame.minY)
  }
}
