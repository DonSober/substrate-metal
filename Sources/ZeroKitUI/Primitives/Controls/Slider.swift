// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/slider/{slider,slider-api}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with rects in place of CSS and an optional scale. Escape mid-drag, or a drag cut short, puts the value back.

import CoreGraphics

public struct SliderOptions: FieldControlOptions {
  /// One number per thumb. `onCommit` runs once a drag, a run of keys or an adjustment ends.
  public var value: Control<[Double]>
  public var range: NumberRange
  public var minStepsBetweenThumbs = 0
  /// Vertical sliders grow upward.
  public var axis = Axis.horizontal
  /// Keeps thumbs inside the track's ends in place of centering them there.
  public var keepsThumbsInside = false
  public var scale = NumberScale.linear
  public var format = NumberFormat()
  /// Reads a value in place of `format`.
  public var valueLabel: (@MainActor (Double) -> String)?
  /// Names the slider, or with several thumbs the group.
  public var label: String?
  public var thumbLabels: [String] = []
  public var isDisabled = false
  /// Focusable, but nothing moves it.
  public var isReadOnly = false
  public var field: FieldModel?

  public init(_ value: Control<[Double]>, in range: NumberRange = NumberRange(min: 0, max: 100),
              _ configure: (inout SliderOptions) -> Void = { _ in }) {
    self.value = value
    self.range = range
    configure(&self)
  }

  /// One thumb.
  public init(_ value: Control<Double>, in range: NumberRange = NumberRange(min: 0, max: 100),
              _ configure: (inout SliderOptions) -> Void = { _ in }) {
    var values = Control(initial: [value.initial])
    values.value = value.value.map { [$0] }
    if let onChange = value.onChange { values.onChange = { onChange($0[0], $1) } }
    if let onCommit = value.onCommit { values.onCommit = { onCommit($0[0], $1) } }
    self.init(values, in: range, configure)
  }
}

public struct SliderState: Equatable {
  public var values: [Double]
  public var range = NumberRange(min: 0, max: 100)
  public var minStepsBetweenThumbs = 0
  public var axis = Axis.horizontal
  public var keepsThumbsInside = false
  public var isDisabled = false
  public var isReadOnly = false
  /// The thumb being dragged.
  public var active: Int?
  /// The thumb that moved last, to draw above the others.
  public var last: Int?

  public var thumbs: SliderThumbs { SliderThumbs(values, range: range, minStepsBetween: minStepsBetweenThumbs) }
  public var isLocked: Bool { isDisabled || isReadOnly }
}

@MainActor public final class SliderApi {
  private struct Gesture {
    var part: PartRef
    /// Nil while a press on stacked thumbs waits for the first move to pick one.
    var index: Int?
    var stack: [Int]
    /// How far from its thumb the press was, as a share of the track, kept so the thumb stays under
    /// the pointer.
    var offset: Double
    var start: [Double]
    var reason: ChangeReason
    var event: InputEvent
    var track: NumberTrack
  }

  private let context: PrimitiveContext<SliderOptions, SliderState>
  private var gesture: Gesture?
  private var keys: (start: [Double], thumb: Int, event: InputEvent, stop: Cleanup)?
  /// What a controlled slider asked for, until its owner answers with new options.
  private var asked: [Double]?
  /// The thumb a change is for, while `onChange` or `onCommit` runs. Nil when all changed.
  public private(set) var changingThumb: Int?

  init(_ context: PrimitiveContext<SliderOptions, SliderState>) {
    self.context = context
    context.onOptions { [weak self] _ in
      self?.asked = nil
      self?.endIfLocked()
    }
    context.onDestroy { [weak self] in self?.keys?.stop() }
    context.joinField("root", value: { $0.values.count == 1 ? .number($0.values[0]) : .numbers($0.values) },
                      disabled: \.isDisabled) { [weak self] in self?.reset() }
    context.onDestroy(context.store.subscribe { [weak self] old, new in
      if old.isLocked != new.isLocked { self?.endIfLocked() }
    })
  }

  public var field: FieldModel? { context.options.field }
  public var values: [Double] { context.state.values }

  /// Sets the values, sorted, clamped, snapped and kept apart. A locked slider ignores it.
  @discardableResult public func setValues(_ values: [Double], reason: ChangeReason = .imperative,
                                           event: InputEvent? = nil) -> Bool {
    guard !context.state.isLocked else { return false }
    var thumbs = context.state.thumbs
    thumbs.values = values.map(thumbs.range.clamp).sorted()
    for index in thumbs.values.indices { thumbs.values = thumbs.moving(index, to: thumbs.values[index]) }
    return write(thumbs.values, reason, event, thumb: nil)
  }
  @discardableResult public func setValue(_ value: Double, reason: ChangeReason = .imperative,
                                          event: InputEvent? = nil) -> Bool {
    setValues([value], reason: reason, event: event)
  }
  @discardableResult public func focus(thumb index: Int = 0) -> Bool {
    context.elements("thumb").first { Self.index($0.ref.key) == index }.map { context.host.focus($0.ref) } ?? false
  }
  /// A controlled one keeps its value.
  public func reset() {
    guard !context.options.value.isControlled else { return }
    let start = context.options.value.initial.map(context.state.range.clamp).sorted()
    write(start, .reset, nil, thumb: nil)
  }

  // MARK: What parts show

  public func text(_ value: Double) -> String {
    context.options.valueLabel?(value) ?? context.options.format.showing(step: context.state.range.step).string(value)
  }
  /// Every value, a range joined with a dash.
  public var text: String { values.map(text).joined(separator: " – ") }

  /// Where a value sits on the track, from 0 to 1.
  public func fraction(_ value: Double) -> Double {
    let range = context.state.range
    return context.options.scale.fraction(of: value, min: range.min, max: range.max)
  }
  /// Where to center a thumb of `size` on a track.
  public func center(ofThumb index: Int, size: CGSize, track: CGRect) -> CGPoint {
    guard values.indices.contains(index) else { return CGPoint(x: track.midX, y: track.midY) }
    return travel(track, thumb: size).point(at: fraction(values[index]))
  }
  /// The filled part: from the start to a single thumb, or between the first and the last.
  public func fill(track: CGRect) -> CGRect {
    let start = values.count > 1 ? fraction(values[0]) : 0
    return travel(track, thumb: .zero).span(start, values.last.map(fraction) ?? 0)
  }

  // MARK: Input

  /// The control and its thumbs send every pointer event here.
  fileprivate func pointer(_ input: PointerInput, on part: PartRef, thumb: Int?) -> Bool {
    switch input.phase {
    case .down: return begin(input, on: part, thumb: thumb)
    case .move:
      guard gesture?.part == part else { return false }
      drag(input)
      return true
    case .up:
      guard gesture?.part == part else { return false }
      end(.pointer(input))
      return true
    case .cancel:
      guard gesture?.part == part else { return false }
      cancel()
      return true
    case .enter, .leave: return false
    }
  }

  private func begin(_ input: PointerInput, on part: PartRef, thumb: Int?) -> Bool {
    let state = context.state
    guard input.button == 0, !state.isLocked, gesture == nil, !values.isEmpty,
          let rail = (context.element("track") ?? context.element("control"))?.frame else { return false }
    // Keys still waiting to commit are an interaction of their own.
    commitKeys()
    let size = (thumb.flatMap { index in context.elements("thumb").first { Self.index($0.ref.key) == index } }
      ?? context.element("thumb"))?.frame.size ?? .zero
    let track = travel(rail, thumb: size)
    let place = track.fraction(at: input.location)
    let places = values.map(fraction)
    var next = Gesture(part: part, index: nil, stack: [], offset: 0, start: values, reason: .trackPress,
                       event: .pointer(input), track: track)
    if let thumb, places.indices.contains(thumb) {
      next.stack = places.indices.filter { places[$0] == places[thumb] }
      next.index = next.stack.count > 1 ? nil : thumb
      next.offset = place - places[thumb]
    } else {
      (next.index, next.stack) = SliderThumbs.pressed(at: min(max(place, 0), 1), among: places)
    }
    gesture = next
    let focused = next.index ?? next.stack[0]
    context.store.update { $0.active = focused }
    focus(thumb: focused)
    if thumb == nil, let index = next.index { move(index, toPlace: place, .trackPress, .pointer(input)) }
    return true
  }

  private func drag(_ input: PointerInput) {
    guard var current = gesture else { return }
    let place = current.track.fraction(at: input.location) - current.offset
    if current.index == nil {
      // Stacked thumbs: the direction of the first move picks one.
      let stacked = fraction(values[current.stack[0]])
      guard place != stacked, let index = place < stacked ? current.stack.first : current.stack.last else { return }
      current.index = index
      gesture = current
      context.store.update { $0.active = index }
      focus(thumb: index)
    }
    if move(current.index!, toPlace: place, .drag, .pointer(input)) {
      gesture?.reason = .drag
      gesture?.event = .pointer(input)
    }
  }

  @discardableResult private func move(_ index: Int, toPlace place: Double, _ reason: ChangeReason,
                                       _ event: InputEvent) -> Bool {
    let range = context.state.range
    let target = context.options.scale.value(at: place, min: range.min, max: range.max)
    return write(context.state.thumbs.moving(index, to: target), reason, event, thumb: index)
  }

  private func end(_ event: InputEvent? = nil) {
    guard let ended = gesture else { return }
    gesture = nil
    context.store.update { $0.active = nil }
    commit(from: ended.start, ended.reason, event ?? ended.event, thumb: ended.index)
  }

  private func cancel() {
    guard let ended = gesture else { return }
    gesture = nil
    context.store.update { $0.active = nil }
    write(ended.start, ended.reason, ended.event, thumb: ended.index)
  }

  private func endIfLocked() { if context.state.isLocked { end() } }

  /// The part a drag captured left the screen, and hears no more of it.
  fileprivate func left(_ part: PartRef) { if gesture?.part == part { end() } }

  fileprivate func key(_ press: KeyPress, thumb index: Int) -> Bool {
    let state = context.state
    guard !state.isDisabled, press.modifiers.isDisjoint(with: [.command, .control]),
          let target = state.thumbs.target(of: press, index: index, axis: state.axis,
                                           direction: context.host.layoutDirection) else { return false }
    guard !state.isReadOnly else { return true }
    if let keys, keys.thumb != index { commitKeys() }
    let start = keys?.start ?? values
    keys?.stop()
    keys = (start, index, .key(press), context.host.after(ControlTiming.keyCommit) { [weak self] in self?.commitKeys() })
    write(state.thumbs.moving(index, to: target), .stepKey, .key(press), thumb: index)
    return true
  }

  fileprivate func commitKeys() {
    guard let ended = keys else { return }
    ended.stop()
    keys = nil
    commit(from: ended.start, .stepKey, ended.event, thumb: ended.thumb)
  }

  /// A step or a value from assistive technology. It commits at once.
  fileprivate func adjust(_ action: AccessibilityAction, thumb index: Int) -> Bool {
    let state = context.state
    guard !state.isLocked, values.indices.contains(index) else { return false }
    let target: Double
    switch action {
    case .increment: target = state.range.stepped(values[index], by: 1)
    case .decrement: target = state.range.stepped(values[index], by: -1)
    case .setValue(let text):
      guard let value = context.options.format.number(text) else { return false }
      target = value
    default: return false
    }
    let start = values
    write(state.thumbs.moving(index, to: target), .accessibilityAdjust, .accessibility(action), thumb: index)
    commit(from: start, .accessibilityAdjust, .accessibility(action), thumb: index)
    return true
  }

  // MARK: Writing

  @discardableResult private func write(_ next: [Double], _ reason: ChangeReason, _ event: InputEvent?,
                                        thumb: Int?) -> Bool {
    guard next != values else { return false }
    let outer = changingThumb
    changingThumb = thumb
    defer { changingThumb = outer }
    asked = context.options.value.isControlled ? next : nil
    let isDone = context.change(\.values, \.value, to: next, reason: reason, event: event)
    if !isDone { asked = nil }
    if isDone, let thumb { context.store.update { $0.last = thumb } }
    return isDone
  }

  private func commit(from start: [Double], _ reason: ChangeReason, _ event: InputEvent?, thumb: Int?) {
    let value = asked ?? values
    guard value != start else { return }
    changingThumb = thumb
    defer { changingThumb = nil }
    context.commit(\.value, value, reason: reason, event: event)
  }

  private func travel(_ track: CGRect, thumb: CGSize) -> NumberTrack {
    let rail = NumberTrack(frame: track, axis: context.state.axis, direction: context.host.layoutDirection)
    return context.state.keepsThumbsInside ? rail.inset(byThumb: thumb) : rail
  }

  /// A thumb's key is its index, or empty for the only one.
  fileprivate static func index(_ key: String) -> Int { Int(key) ?? 0 }

  fileprivate func describe(thumb index: Int, _ semantics: inout Semantics) {
    let state = context.state
    guard state.values.indices.contains(index) else { return }
    let isOnly = state.values.count == 1
    let labels = context.options.thumbLabels
    semantics.label = labels.indices.contains(index) ? labels[index] : isOnly ? context.options.label : nil
    semantics.value = text(state.values[index])
    semantics.numericValue = state.values[index]
    semantics.range = state.thumbs.bounds(of: index)
    semantics.orientation = state.axis
    semantics.isDisabled = state.isDisabled
    semantics.isReadOnly = state.isReadOnly
    if isOnly { field?.describe(&semantics) }
  }
}

@MainActor public struct SliderSlots {
  public let root = Slot<SliderState, SliderApi, Void>(
    "root", role: { _ in .group },
    semantics: { part in
      Semantics {
        $0.isDisabled = part.state.isDisabled
        guard part.state.values.count > 1 else { return }
        $0.label = part.api.label
        part.api.field?.describe(&$0)
      }
    })
  /// Where presses land. One on the track moves the nearest thumb there.
  public let control = Slot<SliderState, SliderApi, Void>(
    "control",
    onPointer: { part, input in part.api.pointer(input, on: part.ref, thumb: nil) },
    bind: { part in { [api = part.api, ref = part.ref] in api.left(ref) } })
  /// The rail thumbs move along.
  public let track = Slot<SliderState, SliderApi, Void>("track")
  public let indicator = Slot<SliderState, SliderApi, Void>("indicator")
  /// Its key is its index, or empty for the only one.
  public let thumb = Slot<SliderState, SliderApi, Void>(
    "thumb", role: { _ in .slider },
    focus: { $0.state.isDisabled ? .none : .tabStop },
    semantics: { part in Semantics { part.api.describe(thumb: SliderApi.index(part.key), &$0) } },
    onKey: { part, key in part.api.key(key, thumb: SliderApi.index(part.key)) },
    onPointer: { part, input in part.api.pointer(input, on: part.ref, thumb: SliderApi.index(part.key)) },
    onFocus: { part, input in
      if !input.isFocused { part.api.commitKeys() }
      part.api.field?.focusChanged(input)
    },
    onAction: { part, action in part.api.adjust(action, thumb: SliderApi.index(part.key)) },
    bind: { part in { [api = part.api, ref = part.ref] in api.left(ref) } })
  /// The formatted value, `api.text`. Thumbs say it already.
  public let value = Slot<SliderState, SliderApi, Void>("value", semantics: { _ in Semantics { $0.isHidden = true } })
}

extension SliderApi {
  fileprivate var label: String? { context.options.label }
}

@MainActor public let slider = definePrimitive(
  name: "slider",
  state: { SliderState(values: $0.value.start) },
  sync: { (options: SliderOptions, state: inout SliderState) in
    options.value.sync(&state.values)
    state.range = options.range
    if !(state.range.step > 0) { state.range.step = 1 }
    // New bounds move the value without a change, like a native range.
    if state.range.min <= state.range.max { state.values = state.values.map(state.range.clamp).sorted() }
    state.minStepsBetweenThumbs = options.minStepsBetweenThumbs
    state.axis = options.axis
    state.keepsThumbsInside = options.keepsThumbsInside
    state.isDisabled = options.isDisabledNow
    state.isReadOnly = options.isReadOnly
  },
  api: SliderApi.init, slots: SliderSlots())
