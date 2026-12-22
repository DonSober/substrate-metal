// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/direct-manipulation/spans.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Tracks are named by data and measured by the caller, and a span carries only its id.

import CoreGraphics
import Foundation

/// A range on a track, in the track's own units, like minutes from midnight.
public struct Span: Hashable, Sendable {
  public var id: String
  public var track: String
  public var start: Double
  public var end: Double
  public init(id: String, track: String, start: Double, end: Double) {
    self.id = id
    self.track = track
    self.start = start
    self.end = end
  }
}

/// Ranges laid on tracks: events in a week's days, bars in a chart's rows, clips on layers. A drag on an
/// empty stretch of track draws one, a drag on a span moves it along its track and to others, and a drag
/// on an edge resizes it. Everything snaps to `step`. A drag goes through a draft, so render `spans`;
/// only the drop commits. From the keyboard each arrow commits at once.
@MainActor public final class Spans {
  public enum Action: Sendable { case draw, move, resize, delete }
  public enum Edge: Sendable { case start, end }
  /// `cancel` is a drag that put the span back.
  public enum MessageKind: Sendable { case draw, move, resize, delete, cancel }

  /// The spans as they show while a pointer drags.
  public struct Draft: Equatable, Sendable {
    /// The span being drawn, moved or resized.
    public var id: String
    public var action: Action
    public var spans: [Span]
  }

  public struct Change {
    /// `.drag`, `.moveKey`, `.removePress` or `.imperative`.
    public var reason: ChangeReason
    public var event: InputEvent?
    public var id: String
    public var action: Action
  }

  public struct Options {
    public var min: Double = 0
    public var max: Double = 100
    /// What every start and end snaps to, and what arrows move by.
    public var step: Double = 1
    /// The shortest a span can be. The step by default.
    public var minSize: Double?
    public var maxSize: Double?
    /// The way tracks run: down, like a calendar's days, or across, like a chart's rows.
    public var axis = Axis.vertical
    /// Whether spans on one track can overlap. When they can't, a drag stops where it would.
    public var allowsOverlap = true
    /// Makes the span a press on empty track starts to draw, with a new id, or nil to not draw.
    public var create: ((Span) -> Span?)?
    /// How long a span a click on empty track makes. Without it a click makes none.
    public var clickSize: Double?
    public var isDisabled: (Span) -> Bool = { _ in false }
    /// Scrolls when a drag nears an edge.
    public var autoScroll: AutoScroll.Options?
    /// A press on a span that didn't move.
    public var onTap: ((String, PointerInput) -> Void)?
    /// What screen readers call a span, like "Standup, Tuesday 9:00 to 9:30".
    public var label: (Span) -> String = {
      "\($0.track), \(manipulationNumber($0.start)) to \(manipulationNumber($0.end))"
    }
    public var message: (MessageKind, _ label: String) -> String = Spans.message
    public init() {}
  }

  public var options: Options
  private unowned let host: any UIHost
  private let tracks: () -> [String]
  private let trackFrame: (String) -> CGRect?
  private let set: ([Span], Change) -> Bool
  private let drag = Drag()
  private var scroll: AutoScroll?
  private var move: DraftMove<Draft, [Span]>!
  // A press a span left alone goes on to the track around it, which mustn't draw over the span.
  private var declinedPress: PointerInput?

  /// - Parameters:
  ///   - tracks: Every track, in the order the arrows across them go through.
  ///   - trackFrame: Where a track runs on screen, from `min` to `max`, all of it, or nil when it isn't there.
  ///   - set: Asks for new spans and returns whether they went through.
  public init(host: any UIHost, tracks: @escaping () -> [String], trackFrame: @escaping (String) -> CGRect?,
              spans: @escaping () -> [Span], set: @escaping ([Span], Change) -> Bool, options: Options = Options()) {
    self.host = host
    self.tracks = tracks
    self.trackFrame = trackFrame
    self.set = set
    self.options = options
    move = DraftMove(
      host: host, value: spans, shown: \.spans,
      rebase: { [unowned self] in rebase($0, $1, $2) },
      commit: { set($0.spans, Change(reason: $1, event: $2, id: $0.id, action: $0.action)) },
      say: { [unowned self] outcome, draft, spans in
        if let span = spans.first(where: { $0.id == draft.id }) { say(outcome == .drop ? kind(draft.action) : .cancel, span) }
      })
  }

  public nonisolated static func message(_ kind: MessageKind, _ label: String) -> String {
    switch kind {
    case .draw: "Added \(label)."
    case .delete: "Deleted \(label)."
    case .cancel: "Put back \(label)."
    case .move, .resize: "\(label)."
    }
  }

  // MARK: Reading

  public var draft: Draft? { move.draft }
  /// The spans to render.
  public var spans: [Span] { move.value }
  /// What a pointer is doing to a span.
  public func action(_ id: String) -> Action? { draft.flatMap { $0.id == id ? $0.action : nil } }

  /// Where a span sits on its track, with its place beside the ones it overlaps, from `stack`.
  public func frame(_ span: Span, in track: CGRect, lane: Lane = Lane(index: 0, count: 1)) -> CGRect {
    let range = options.max > options.min ? options.max - options.min : 1
    let from = (span.start - options.min) / range, size = (span.end - span.start) / range
    let across = CGFloat(lane.index) / CGFloat(lane.count), breadth = 1 / CGFloat(lane.count)
    let isVertical = options.axis == .vertical, isReversed = host.layoutDirection == .rightToLeft
    var unit = isVertical ? CGRect(x: across, y: from, width: breadth, height: size)
      : CGRect(x: from, y: across, width: size, height: breadth)
    if isReversed { unit.origin.x = 1 - unit.maxX }
    return CGRect(x: track.minX + unit.minX * track.width, y: track.minY + unit.minY * track.height,
                  width: unit.width * track.width, height: unit.height * track.height)
  }

  /// The value under a point on a track, snapped, for a hover line or a "new event at" menu.
  public func value(on track: String, at point: CGPoint) -> Double { grid.snap(exact(on: track, at: point)) }

  // MARK: Overlap

  /// A span's place beside those it overlaps: `index` of `count`, so they share the track's width.
  public struct Lane: Equatable, Sendable {
    public var index: Int
    public var count: Int
    public init(index: Int, count: Int) {
      self.index = index
      self.count = count
    }
  }

  /// Each span's lane, by id. Ones that overlap, directly or through others, share a count; ones that
  /// only touch don't overlap.
  public nonisolated static func stackSpans(_ spans: [Span]) -> [String: Lane] {
    var result: [String: Lane] = [:]
    for track in Dictionary(grouping: spans, by: \.track).values {
      var group: [String] = [], ends: [Double] = [], groupEnd = -Double.infinity
      func close() {
        for id in group { result[id]?.count = ends.count }
        group = []
        ends = []
      }
      let ordered = track.enumerated().sorted {
        ($0.element.start, -$0.element.end, $0.offset) < ($1.element.start, -$1.element.end, $1.offset)
      }
      for (_, span) in ordered {
        if span.start >= groupEnd { close() }
        let lane = ends.firstIndex { $0 <= span.start } ?? ends.count
        if lane == ends.count { ends.append(span.end) } else { ends[lane] = span.end }
        result[span.id] = Lane(index: lane, count: 0)
        group.append(span.id)
        groupEnd = Swift.max(groupEnd, span.end)
      }
      close()
    }
    return result
  }

  /// Whether `span` overlaps no other span on its track.
  public nonisolated static func isSpanFree(_ span: Span, among spans: [Span]) -> Bool {
    spans.allSatisfy { $0.id == span.id || $0.track != span.track || $0.end <= span.start || $0.start >= span.end }
  }

  // MARK: Input

  /// Draws a span from where a track is pressed, once the pointer moves a few points; a click makes one
  /// `clickSize` long.
  public func pointer(_ input: PointerInput, onTrack track: String) -> Bool {
    if input.phase == .down, declinedPress == input {
      declinedPress = nil
      return false
    }
    return drag.pointer(input) {
      guard input.button == 0, draft == nil, let create = options.create else { return nil }
      let at = grid.snap(exact(on: track, at: input.location)) { $0.rounded(.down) }
      guard var base = create(Span(id: "", track: track, start: at, end: at + options.step)) else { return nil }
      base.track = track
      return gesture(base.id, .draw, onTap: { [unowned self] _ in
        guard let size = options.clickSize else { return }
        let span = fit(base.id, track, at, at + size, keeping: nil), next = Self.replacing(span, in: move.latest)
        if isAllowed(span, next) { commit(next, span, Change(reason: .drag, event: .pointer(input), id: span.id, action: .draw)) }
      }) { [unowned self] point in
        let value = exact(on: track, at: point)
        return value >= at
          ? fit(base.id, track, at, grid.snap(value) { $0.rounded(.up) }, keeping: .start)
          : fit(base.id, track, grid.snap(value) { $0.rounded(.down) }, at + options.step, keeping: .end)
      }
    }
  }

  /// Moves a span, or resizes it from `edge` when the press is on one.
  public func pointer(_ input: PointerInput, on id: String, edge: Edge? = nil) -> Bool {
    let taken = drag.pointer(input) {
      guard draft == nil, let span = move.latest.first(where: { $0.id == id }), !options.isDisabled(span) else { return nil }
      let grabbed = exact(on: span.track, at: input.location) - span.start
      return gesture(id, edge == nil ? .move : .resize, onTap: { [unowned self] in options.onTap?(id, $0) }) { [unowned self] point in
        switch edge {
        case .start: return fit(id, span.track, value(on: span.track, at: point), span.end, keeping: .end)
        case .end: return fit(id, span.track, span.start, value(on: span.track, at: point), keeping: .start)
        case nil:
          let track = track(at: point) ?? span.track
          let start = grid.snap(exact(on: track, at: point) - grabbed)
          return fit(id, track, start, start + span.end - span.start, keeping: nil)
        }
      }
    }
    if input.phase == .down { declinedPress = taken ? nil : input }
    return taken
  }

  /// Handles a key on a span. Arrows along the axis move it a step, with Shift they move its end; arrows
  /// across move it to the next track; Delete and Backspace delete it.
  public func key(_ input: KeyPress, on id: String) -> Bool {
    guard draft == nil, !input.isShortcut, let span = move.latest.first(where: { $0.id == id }), !options.isDisabled(span)
    else { return false }
    let event = InputEvent.key(input), across: Axis = options.axis == .vertical ? .horizontal : .vertical
    var next = span, action = Action.move
    if input.key == .delete || input.key == .backspace {
      return commit(move.latest.filter { $0.id != id }, span, Change(reason: .removePress, event: event, id: id, action: .delete))
    } else if let step = input.step(along: options.axis, host.layoutDirection) {
      let by = Double(step) * options.step
      if input.modifiers.contains(.shift) {
        action = .resize
        next = fit(id, span.track, span.start, span.end + by, keeping: .start)
      } else {
        next = fit(id, span.track, span.start + by, span.end + by, keeping: nil)
      }
    } else if let step = input.step(along: across, host.layoutDirection), !input.modifiers.contains(.shift) {
      let tracks = tracks()
      guard let at = tracks.firstIndex(of: span.track), tracks.indices.contains(at + step) else { return false }
      next.track = tracks[at + step]
    } else {
      return false
    }
    let result = Self.replacing(next, in: move.latest)
    if next != span, isAllowed(next, result) { commit(result, next, Change(reason: .moveKey, event: event, id: id, action: action)) }
    return true
  }

  // MARK: From code

  /// Changes a span at once, like from a form. Returns whether it went through.
  @discardableResult public func update(_ id: String, track: String? = nil, start: Double? = nil, end: Double? = nil) -> Bool {
    guard let span = move.latest.first(where: { $0.id == id }) else { return false }
    let from = start ?? span.start, to = end ?? span.end
    let size = min(max(to - from, minSize), options.maxSize ?? options.max - options.min)
    let next = start == nil ? fit(id, track ?? span.track, from, to, keeping: .start)
      : end == nil ? fit(id, track ?? span.track, from, to, keeping: .end)
      : fit(id, track ?? span.track, from, from + size, keeping: nil)
    let result = Self.replacing(next, in: move.latest)
    let action: Action = next.end - next.start == span.end - span.start ? .move : .resize
    return isAllowed(next, result) && commit(result, next, Change(reason: .imperative, id: id, action: action))
  }

  /// Deletes a span. Returns whether it went through.
  @discardableResult public func remove(_ id: String) -> Bool {
    guard let span = move.latest.first(where: { $0.id == id }) else { return false }
    return commit(move.latest.filter { $0.id != id }, span, Change(reason: .imperative, id: id, action: .delete))
  }

  /// Ends a drag and puts its span back.
  public func cancel() { drag.cancel() }

  // MARK: Private

  private var grid: ManipulationGrid { ManipulationGrid(min: options.min, max: options.max, step: options.step) }
  private var minSize: Double { max(options.minSize ?? options.step, options.step) }

  private func gesture(_ id: String, _ action: Action, onTap: @escaping (PointerInput) -> Void,
                       next: @escaping (CGPoint) -> Span) -> DragGesture {
    func update(_ point: CGPoint) {
      guard var current = draft else { return }
      let span = next(point), spans = Self.replacing(span, in: current.spans)
      guard isAllowed(span, spans), spans != current.spans else { return }
      current.spans = spans
      move.change(current)
    }
    return DragGesture(
      threshold: Drag.threshold,
      onStart: { [unowned self] _ in
        guard draft == nil else { return false }
        move.pickUp(Draft(id: id, action: action, spans: move.latest))
        scroll = options.autoScroll.map { AutoScroll(host: host, options: $0) }
        return true
      },
      onMove: { [unowned self] sample in
        scroll?.onScroll = { _ in update(sample.location) }
        scroll?.update(sample.location)
        update(sample.location)
      },
      onEnd: { [unowned self] sample, isCanceled in
        scroll?.stop()
        scroll = nil
        isCanceled ? move.cancel() : move.drop(.drag, sample.event)
      },
      onTap: onTap)
  }

  @discardableResult private func commit(_ spans: [Span], _ span: Span, _ change: Change) -> Bool {
    guard set(spans, change) else { return false }
    say(kind(change.action), span)
    return true
  }

  private func say(_ kind: MessageKind, _ span: Span) { host.announce(options.message(kind, options.label(span))) }
  private func kind(_ action: Action) -> MessageKind {
    switch action {
    case .draw: .draw
    case .move: .move
    case .resize: .resize
    case .delete: .delete
    }
  }

  /// Held in range and size, keeping the edge that didn't move, or the size when neither did.
  private func fit(_ id: String, _ track: String, _ start: Double, _ end: Double, keeping: Edge?) -> Span {
    let low = options.min, high = options.max, longest = options.maxSize ?? high - low
    var span = Span(id: id, track: track, start: start, end: end)
    switch keeping {
    case nil:
      span.start = min(max(start, low), high - (end - start))
      span.end = span.start + (end - start)
    case .start: span.end = min(high, start + longest, max(end, start + minSize))
    case .end: span.start = max(low, end - longest, min(start, end - minSize))
    }
    return span
  }

  private nonisolated static func replacing(_ span: Span, in spans: [Span]) -> [Span] {
    spans.contains { $0.id == span.id } ? spans.map { $0.id == span.id ? span : $0 } : spans + [span]
  }

  private func isAllowed(_ span: Span, _ spans: [Span]) -> Bool { options.allowsOverlap || Self.isSpanFree(span, among: spans) }

  /// The spans the owner has now with the held one where the drag put it, or nil when it's gone or would
  /// overlap one the owner put there.
  private func rebase(_ draft: Draft, _ now: [Span], _ moved: Bool) -> Draft? {
    guard draft.action == .draw || now.contains(where: { $0.id == draft.id }) else { return nil }
    var next = draft
    next.spans = now
    if moved, let span = draft.spans.first(where: { $0.id == draft.id }) {
      next.spans = Self.replacing(span, in: now)
      if !isAllowed(span, next.spans) { return nil }
    }
    return next
  }

  private func exact(on track: String, at point: CGPoint) -> Double {
    guard let frame = trackFrame(track) else { return options.min }
    let isVertical = options.axis == .vertical, length = isVertical ? frame.height : frame.width
    var fraction = length > 0 ? (isVertical ? point.y - frame.minY : point.x - frame.minX) / length : 0
    if !isVertical, host.layoutDirection == .rightToLeft { fraction = 1 - fraction }
    return options.min + min(1, max(0, fraction)) * (options.max - options.min)
  }

  /// The track under a point across the axis, else the nearest.
  private func track(at point: CGPoint) -> String? {
    let isVertical = options.axis == .vertical
    return tracks().compactMap { track in
      trackFrame(track).map { frame in
        (track: track, distance: isVertical ? max(frame.minX - point.x, 0, point.x - frame.maxX) : max(frame.minY - point.y, 0, point.y - frame.maxY))
      }
    }.min { $0.distance < $1.distance }?.track
  }
}
