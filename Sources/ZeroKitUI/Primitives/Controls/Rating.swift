// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/rating/rating.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit.

public struct RatingOptions: FieldControlOptions {
  /// Nil is no score yet.
  public var value: Control<Double?>
  /// How many stars there are.
  public var max = 5
  /// The smallest change, as a share of a star: 0.5 makes half stars, each half its own radio.
  public var step = 1.0
  /// Lets a press on the checked star clear the score.
  public var isDeselectable = false
  /// Whether arrows wrap from the last star to the first.
  public var loops = false
  public var previewsOnHover = true
  /// Names a score, for each radio and for a read-only rating.
  public var valueLabel: @MainActor (_ value: Double, _ max: Int) -> String = { value, _ in
    value == 1 ? "1 star" : "\(RatingState.key(value)) stars"
  }
  public var label: String?
  public var isDisabled = false
  /// Shows the score as one image. Any score shows, like an average of 4.2.
  public var isReadOnly = false
  public var isRequired = false
  public var field: FieldModel?
  public init(_ value: Control<Double?> = Control(initial: nil), _ configure: (inout RatingOptions) -> Void = { _ in }) {
    self.value = value
    configure(&self)
  }
}

public struct RatingState: Equatable {
  public var value: Double?
  /// The score a pointer over the stars previews.
  public fileprivate(set) var highlighted: Double?
  public fileprivate(set) var max = 5
  /// How many radios share a star.
  public fileprivate(set) var partsPerStar = 1
  public fileprivate(set) var isDisabled = false
  public fileprivate(set) var isReadOnly = false
  public fileprivate(set) var isRequired = false

  public var isLocked: Bool { isDisabled || isReadOnly }
  /// How much of a star, from 1, the score shown covers, from 0 to 1.
  public func fill(star: Int) -> Double {
    Swift.min(1, Swift.max(0, NumberMath.rounded((highlighted ?? value ?? 0) - Double(star - 1), to: 4)))
  }
  /// The scores of the radios in a star, lowest first.
  public func scores(star: Int) -> [Double] {
    (1...partsPerStar).map { NumberMath.rounded(Double(star - 1) + Double($0) / Double(partsPerStar), to: 4) }
  }
  public var scores: [Double] { max < 1 ? [] : (1...max).flatMap { scores(star: $0) } }
  /// The key of a score's radio, like "3" or "2.5".
  public static func key(_ score: Double) -> String {
    score == score.rounded() && abs(score) < 1e15 ? String(Int(score)) : String(score)
  }
  /// The radio with the Tab stop: the checked one, or the first.
  fileprivate var stop: Double? { value.flatMap { scores.contains($0) ? $0 : nil } ?? scores.first }
}

@MainActor public final class RatingApi {
  private let context: PrimitiveContext<RatingOptions, RatingState>
  init(_ context: PrimitiveContext<RatingOptions, RatingState>) {
    self.context = context
    context.joinField("root", value: { $0.value.map { .number($0) } ?? .empty }, disabled: \.isDisabled) { [weak self] in
      self?.reset()
    }
  }

  public var field: FieldModel? { context.options.field }
  public var value: Double? { context.state.value }

  /// Sets the score. Locked ratings ignore it, and so does a score no star has. One close to a
  /// radio's, like 1/3 for 0.3333, is that radio's.
  @discardableResult public func setValue(_ value: Double?, reason: ChangeReason = .imperative,
                                          event: InputEvent? = nil) -> Bool {
    let state = context.state
    guard !state.isLocked else { return false }
    guard let value else { return write(nil, reason, event) }
    let parts = Double(state.partsPerStar)
    let score = NumberMath.rounded((value * parts).rounded() / parts, to: 4)
    guard abs(score - value) < 1e-4, score >= 0, score <= Double(state.max) else { return false }
    return write(score, reason, event)
  }
  @discardableResult public func focus() -> Bool {
    context.state.stop.map { context.host.focus(context.ref("radio", RatingState.key($0))) } ?? false
  }
  /// A controlled one keeps its value.
  public func reset() {
    guard !context.options.value.isControlled else { return }
    write(context.options.value.initial, .reset, nil)
  }
  @discardableResult private func write(_ value: Double?, _ reason: ChangeReason, _ event: InputEvent?) -> Bool {
    context.changeOptional(\.value, \.value, to: value, reason: reason, event: event)
  }

  public func label(_ score: Double) -> String { context.options.valueLabel(score, context.state.max) }
  fileprivate var label: String? { context.options.label }

  fileprivate func press(_ score: Double, _ event: InputEvent?) {
    let clears = context.options.isDeselectable && score == value
    setValue(clears ? nil : score, reason: .itemPress, event: event)
  }

  /// Like native radios, both axes move and moving checks. Enter submits the form.
  fileprivate func key(_ press: KeyPress, from score: Double) -> Bool {
    guard press.modifiers.isEmpty else { return false }
    let ahead = context.host.layoutDirection == .rightToLeft ? -1 : 1
    let step: Int
    switch press.key {
    case .enter:
      if !press.isRepeat { field?.form?.submit() }
      return true
    case .down: step = 1
    case .up: step = -1
    case .right: step = ahead
    case .left: step = -ahead
    default: return false
    }
    let scores = context.state.scores
    guard let index = scores.firstIndex(of: score) else { return false }
    let next = context.options.loops ? (index + step + scores.count) % scores.count
      : min(Swift.max(index + step, 0), scores.count - 1)
    if next != index, context.host.focus(context.ref("radio", RatingState.key(scores[next]))) {
      setValue(scores[next], reason: .listNavigation, event: .key(press))
    }
    return true
  }

  fileprivate func preview(_ score: Double?) {
    guard score == nil || (!context.state.isLocked && context.options.previewsOnHover) else { return }
    context.store.update { $0.highlighted = score }
  }
}

@MainActor public struct RatingSlots {
  public let root = Slot<RatingState, RatingApi, Void>(
    "root", role: { $0.state.isReadOnly ? .image : .radioGroup },
    semantics: { part in
      Semantics {
        $0.label = part.api.label
        $0.isDisabled = part.state.isDisabled
        $0.isRequired = part.state.isRequired
        if part.state.isReadOnly { $0.value = part.api.label(part.state.value ?? 0) }
        part.api.field?.describe(&$0)
      }
    },
    onPointer: { part, input in
      if input.phase == .leave { part.api.preview(nil) }
      return false
    })
  /// One star, holding its radios. Its key is its number, from 1.
  public let star = Slot<RatingState, RatingApi, Void>("star")
  /// A score. Its key is `RatingState.key(score)`, for each of `state.scores(star:)`, which split
  /// the star evenly from its start.
  public let radio = Slot<RatingState, RatingApi, Void>(
    "radio", role: { _ in .radio },
    focus: { part in
      if part.state.isLocked { return .none }
      return part.state.stop == Double(part.key) ? .tabStop : .programmatic
    },
    semantics: { part in
      let score = Double(part.key) ?? 0
      let scores = part.state.scores
      return Semantics {
        $0.label = part.api.label(score)
        $0.checked = CheckedState(part.state.value == score)
        $0.isDisabled = part.state.isDisabled
        $0.isHidden = part.state.isReadOnly
        $0.position = scores.firstIndex(of: score).map { $0 + 1 }
        $0.setSize = scores.count
      }
    },
    press: { part, event in if let score = Double(part.key) { part.api.press(score, event) } },
    onKey: { part, key in Double(part.key).map { part.api.key(key, from: $0) } ?? false },
    onPointer: { part, input in
      if input.phase == .enter || input.phase == .move, input.kind != .touch { part.api.preview(Double(part.key)) }
      return false
    },
    onFocus: { part, input in part.api.field?.focusChanged(input) })
}

@MainActor public let rating = definePrimitive(
  name: "rating",
  state: { RatingState(value: $0.value.start) },
  sync: { (options: RatingOptions, state: inout RatingState) in
    options.value.sync(&state.value)
    state.max = options.max
    state.partsPerStar = options.step > 0 ? Swift.max(1, Int((1 / options.step).rounded())) : 1
    state.isDisabled = options.isDisabledNow
    state.isReadOnly = options.isReadOnly
    state.isRequired = options.isRequired
    if state.isLocked { state.highlighted = nil }
  },
  api: RatingApi.init, slots: RatingSlots())
