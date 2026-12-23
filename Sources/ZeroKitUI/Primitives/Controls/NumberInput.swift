// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/number-input/{number-input,number-input-api}.ts and foundation/direct-manipulation/repeat.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Text comes from the adapter through setText, a trackpad adds up to steps in place of stepping on every event, and the pointer isn't locked while scrubbing.

import CoreGraphics

public struct NumberInputOptions: FieldControlOptions {
  /// Nil is an empty field. `onCommit` runs once typing, a key, a held button or a scrub ends.
  public var value: Control<Double?>
  public var min = -Double.infinity
  public var max = Double.infinity
  /// 1 when nil, or the smallest percent a percent format shows, like 0.01.
  public var step: Double?
  /// What Shift, Page Up and Page Down move by. Ten steps when nil.
  public var largeStep: Double?
  /// What Option moves by, on a grid of its own. A tenth of a step when nil.
  public var smallStep: Double?
  public var format = NumberFormat()
  /// Lets the wheel step the value while the input has focus.
  public var stepsOnScroll = false
  public var label: String?
  public var placeholder: String?
  public var incrementLabel = "Increase"
  public var decrementLabel = "Decrease"
  public var isDisabled = false
  public var isReadOnly = false
  public var isRequired = false
  public var field: FieldModel?
  /// Selects the editor's text. A click on a scrub area asks for it, so a new number can be typed.
  public var onSelectText: (@MainActor () -> Void)?
  public init(_ value: Control<Double?> = Control(initial: nil), _ configure: (inout NumberInputOptions) -> Void = { _ in }) {
    self.value = value
    configure(&self)
  }
}

public struct NumberInputState: Equatable {
  public var value: Double?
  /// What the input shows. Typing changes it before the value.
  public fileprivate(set) var text = ""
  public fileprivate(set) var range = NumberRange()
  /// The format with the decimals the steps need, which typed text is read with too.
  public fileprivate(set) var format = NumberFormat()
  public fileprivate(set) var isDisabled = false
  public fileprivate(set) var isReadOnly = false
  public fileprivate(set) var isRequired = false
  public fileprivate(set) var isScrubbing = false
  /// The text was typed since the last commit. Untouched text keeps the exact value, even when it
  /// shows fewer decimals.
  fileprivate var isEdited = false

  public var isLocked: Bool { isDisabled || isReadOnly }
  /// Whether the value is at the bound a step in this direction moves toward.
  public func isAtBound(_ direction: Int, _ size: NumberRange.StepSize = .step) -> Bool {
    guard let value else { return false }
    var range = range
    if size == .small, let small = range.smallStep { range.step = small }
    return direction > 0 ? value >= range.maxOnGrid : value <= range.min
  }
  public func canStep(_ direction: Int, _ size: NumberRange.StepSize = .step) -> Bool {
    !isLocked && !isAtBound(direction, size)
  }

  /// Nil for no text, and also for text that isn't a number.
  fileprivate var typed: Double? { format.number(text) }
  fileprivate var isBlank: Bool { text.allSatisfy(\.isWhitespace) }
  fileprivate mutating func showValue() {
    text = format.string(value)
    isEdited = false
  }
  /// Shows a new value, unless the text typed so far reads as it already.
  fileprivate mutating func follow() {
    if (isBlank && value == nil) || (value != nil && typed == value) { return }
    showValue()
  }

  @MainActor fileprivate mutating func sync(_ options: NumberInputOptions) {
    let old = self
    var fallback = 1.0
    if options.format.style == .percent {
      let digits = options.format.maximumFractionDigits ?? options.format.minimumFractionDigits ?? 0
      fallback = NumberMath.rounded(pow10(-(2 + digits)), to: 2 + digits)
    }
    func positive(_ value: Double?) -> Double? { value.flatMap { $0 > 0 ? $0 : nil } }
    let step = positive(options.step) ?? fallback
    let small = positive(options.smallStep) ?? NumberMath.rounded(step / 10, to: NumberMath.decimals(of: step) + 1)
    range = NumberRange(min: options.min, max: options.max, step: step,
                        largeStep: positive(options.largeStep) ?? step * 10, smallStep: small)
    format = options.format.showing(step: NumberMath.decimals(of: small) > NumberMath.decimals(of: step) ? small : step)
    isDisabled = options.isDisabledNow
    isReadOnly = options.isReadOnly
    isRequired = options.isRequired
    options.value.sync(&value)
    if format != old.format, !isEdited { showValue() } else if value != old.value { follow() }
  }
  private func pow10(_ exponent: Int) -> Double { Double("1e\(exponent)") ?? 1 }
}

@MainActor public final class NumberInputApi {
  private struct Hold {
    var part: PartRef
    var frame: CGRect
    var direction: Int
    var kind: PointerInput.Kind
    var event: InputEvent
    var size: NumberRange.StepSize
    var isInside = true
    var isHeld = false
    var isStopped = false
    var stop: Cleanup = {}
  }
  private struct Scrub {
    var part: PartRef
    var props: NumberInputScrubProps
    var start: CGPoint
    var last: CGPoint
    /// Adds up across moves, so slow drags step as far as fast ones.
    var distance = 0.0
    var isDrag = false
  }

  private let context: PrimitiveContext<NumberInputOptions, NumberInputState>
  /// The value when the interaction under way began, so a commit only reports a real change.
  private var startValue: Double?
  /// What changed the value since, reported at the next commit.
  private var pending: (reason: ChangeReason, event: InputEvent?)?
  /// What a controlled input asked for, until its owner answers with new options.
  private var asked: Double??
  private var hold: Hold?
  private var scrub: Scrub?
  private var scrolled = 0.0
  private var stopTimer: Cleanup?

  init(_ context: PrimitiveContext<NumberInputOptions, NumberInputState>) {
    self.context = context
    startValue = context.state.value
    context.onOptions { [weak self] _ in self?.asked = nil }
    context.onDestroy { [weak self] in
      self?.stopTimer?()
      self?.hold?.stop()
    }
    context.joinField("control", value: { $0.value.map { .number($0) } ?? .empty }, disabled: \.isDisabled) { [weak self] in
      self?.reset()
    }
  }

  public var field: FieldModel? { context.options.field }
  public var value: Double? { context.state.value }
  public var text: String { context.state.text }

  // MARK: From code. These commit nothing.

  /// Sets the value, clamped and snapped to the step.
  @discardableResult public func setValue(_ value: Double?, reason: ChangeReason = .imperative,
                                          event: InputEvent? = nil) -> Bool {
    change(value.map(context.state.range.snapped), reason, event)
  }
  @discardableResult public func increment(_ size: NumberRange.StepSize = .step, reason: ChangeReason = .imperative,
                                           event: InputEvent? = nil) -> Bool {
    stepFromCode(1, size, reason, event)
  }
  @discardableResult public func decrement(_ size: NumberRange.StepSize = .step, reason: ChangeReason = .imperative,
                                           event: InputEvent? = nil) -> Bool {
    stepFromCode(-1, size, reason, event)
  }
  @discardableResult public func focus() -> Bool { context.host.focus(context.ref("control")) }
  /// A controlled one keeps its value.
  public func reset() {
    guard !context.options.value.isControlled else { return }
    pending = nil
    change(context.options.value.initial, .reset, nil)
    context.store.update { $0.showValue() }
  }

  // MARK: Text

  /// The editor's text changed. Returns false, and keeps the old text, when an insertion could never
  /// become a number, like a letter; the editor then goes back to `text`. The value follows while
  /// the text is a number within the bounds; a commit clamps and snaps it.
  @discardableResult public func setText(_ text: String, event: InputEvent? = nil) -> Bool {
    let state = context.state
    guard !state.isLocked else { return false }
    guard text != state.text else { return true }
    let isDeletion = text.commonPrefix(with: state.text).count + String(text.reversed())
      .commonPrefix(with: String(state.text.reversed())).count >= text.count
    if !isDeletion, !state.format.isPartial(text, allowsNegative: state.range.min < 0) { return false }
    context.store.update { $0.text = text; $0.isEdited = true }
    if text.allSatisfy(\.isWhitespace) {
      write(nil, .inputChange, event)
    } else if let typed = state.format.number(text), typed >= state.range.min, typed <= state.range.max {
      write(typed, .inputChange, event)
    }
    return true
  }

  /// Takes what's typed as final: clamped, snapped and formatted. Text that isn't a number goes back
  /// to the last value. Enter and leaving the field do this.
  public func commitText(event: InputEvent? = nil) {
    let state = context.state
    guard !state.isLocked else { return }
    if state.isEdited {
      let next = state.isBlank ? nil : state.typed.map(state.range.snapped) ?? state.value
      if next != state.value { write(next, .inputCommit, event) }
    }
    context.store.update { $0.showValue() }
    commit(event)
  }

  // MARK: Input

  fileprivate func key(_ press: KeyPress) -> Bool {
    let state = context.state
    if press.key == .enter {
      commitText(event: .key(press))
      guard !press.isRepeat, let form = field?.form else { return false }
      form.submit()
      return true
    }
    // Left and Right move the caret, and Option leaves Page Up, Page Down, Home and End to it too.
    guard press.modifiers.isDisjoint(with: [.command, .control]), let move = NumberRange.Move(press, arrows: .vertical),
          !press.modifiers.contains(.option) || press.key == .up || press.key == .down else { return false }
    if case .step(let direction, let size) = move {
      step(direction, size, .stepKey, .key(press))
    } else {
      // Home and End go to a bound only when there is one. Otherwise they move the caret.
      let bound = state.range.moved(0, move)
      guard bound.isFinite, !state.isLocked else { return false }
      write(bound, .stepKey, .key(press))
      context.store.update { $0.showValue() }
    }
    if pending?.reason == .stepKey { commit(after: ControlTiming.keyCommit) }
    return true
  }

  fileprivate func scroll(_ input: ScrollInput, on part: PartRef) -> Bool {
    guard context.options.stepsOnScroll, context.host.focused == part, !input.modifiers.contains(.control),
          input.delta.dy != 0, abs(input.delta.dy) >= abs(input.delta.dx) else { return false }
    let steps: Int
    if input.phase == .discrete {
      steps = input.delta.dy < 0 ? 1 : -1
    } else {
      // The fingers have left, so what's still coming isn't meant for the value.
      if input.phase == .momentum { return true }
      if input.phase == .began { scrolled = 0 }
      scrolled -= input.delta.dy
      steps = Int(scrolled / Self.pointsPerScrollStep)
      scrolled -= Double(steps) * Self.pointsPerScrollStep
    }
    if steps != 0 {
      step(steps, NumberRange.StepSize(input.modifiers), .wheel, .scroll(input))
      commit(after: ControlTiming.wheelCommit)
    }
    return true
  }
  private static let pointsPerScrollStep = 10.0

  /// A step button: a mouse steps as it goes down, a finger or pen on release, and both repeat while
  /// held. Repeats wait while the pointer is off the button.
  fileprivate func button(_ input: PointerInput, on part: PartRef, direction: Int, isDisabled: Bool) -> Bool {
    switch input.phase {
    case .down:
      guard input.button == 0, hold == nil, !isDisabled, context.state.canStep(direction),
            let frame = context.host.frame(of: part) else { return false }
      stopTimer?()
      hold = Hold(part: part, frame: frame, direction: direction, kind: input.kind, event: .pointer(input),
                  size: input.modifiers.contains(.shift) ? .large : .step)
      if input.kind == .mouse {
        focus()
        stepHeld()
      }
      repeatHold(after: ControlTiming.repeatDelay)
      return true
    case .move:
      guard let held = hold, held.part == part else { return false }
      hold?.isInside = held.frame.contains(input.location)
      return true
    case .up, .cancel:
      guard let ended = hold, ended.part == part else { return false }
      if ended.kind != .mouse, !ended.isHeld, input.phase == .up, ended.frame.contains(input.location) {
        hold?.event = .pointer(input)
        stepHeld()
      }
      endHold(.pointer(input))
      return true
    case .enter, .leave: return false
    }
  }

  private func stepHeld() {
    guard let held = hold, !held.isStopped else { return }
    let isDone = step(held.direction, held.size, held.direction > 0 ? .incrementPress : .decrementPress, held.event)
    if !isDone || !context.state.canStep(held.direction) { hold?.isStopped = true }
  }
  private func repeatHold(after delay: Double) {
    guard hold?.isStopped == false else { return }
    hold?.stop = context.host.after(delay) { [weak self] in
      guard let self, let held = hold else { return }
      hold?.isHeld = true
      if held.isInside { stepHeld() }
      repeatHold(after: ControlTiming.repeatInterval)
    }
  }
  private func endHold(_ event: InputEvent?) {
    hold?.stop()
    hold = nil
    commit(event)
  }

  /// A press with no pointer behind it, like VoiceOver's.
  fileprivate func press(_ direction: Int, _ event: InputEvent?) {
    step(direction, .step, direction > 0 ? .incrementPress : .decrementPress, event)
    commit(event)
  }

  fileprivate func adjust(_ action: AccessibilityAction) -> Bool {
    let event = InputEvent.accessibility(action)
    guard !context.state.isLocked else { return false }
    switch action {
    case .increment: step(1, .step, .accessibilityAdjust, event)
    case .decrement: step(-1, .step, .accessibilityAdjust, event)
    case .setValue(let text):
      guard setText(text, event: event) else { return false }
      commitText(event: event)
    default: return false
    }
    commit(event)
    return true
  }

  fileprivate func scrub(_ input: PointerInput, on part: PartRef, _ props: NumberInputScrubProps) -> Bool {
    switch input.phase {
    case .down:
      guard input.button == 0, scrub == nil, !context.state.isLocked else { return false }
      stopTimer?()
      scrub = Scrub(part: part, props: props, start: input.location, last: input.location)
      context.store.update { $0.isScrubbing = true }
      return true
    case .move:
      guard var next = scrub, next.part == part else { return false }
      let dx = input.location.x - next.start.x, dy = input.location.y - next.start.y
      if max(abs(dx), abs(dy)) >= ControlTiming.dragThreshold { next.isDrag = true }
      next.distance += next.props.axis == .vertical ? next.last.y - input.location.y : input.location.x - next.last.x
      next.last = input.location
      let size = next.props.pointsPerStep > 0 ? next.props.pointsPerStep : 2
      let steps = Int(next.distance / size)
      next.distance -= Double(steps) * size
      scrub = next
      if steps != 0 { step(steps, NumberRange.StepSize(input.modifiers), .scrub, .pointer(input)) }
      return true
    case .up, .cancel:
      guard let ended = scrub, ended.part == part else { return false }
      endScrub(.pointer(input))
      if !ended.isDrag, input.phase == .up {
        focus()
        context.options.onSelectText?()
      }
      return true
    case .enter, .leave: return false
    }
  }
  private func endScrub(_ event: InputEvent?) {
    scrub = nil
    context.store.update { $0.isScrubbing = false }
    commit(event)
  }

  /// A part the pointer was captured by left the screen, and hears no more of it.
  fileprivate func left(_ part: PartRef) {
    if hold?.part == part { endHold(nil) }
    if scrub?.part == part { endScrub(nil) }
  }

  // MARK: Writing

  /// Steps from what's typed, or from 0 when empty. The text follows, even onto the same value.
  @discardableResult private func step(_ steps: Int, _ size: NumberRange.StepSize, _ reason: ChangeReason,
                                       _ event: InputEvent?) -> Bool {
    let state = context.state
    guard state.canStep(steps, size) else { return false }
    let value = context.latest(\.value)
    let from = state.isBlank && value == state.value ? nil : state.isEdited ? state.typed ?? value : value
    let isDone = write(state.range.stepped(from ?? 0, by: steps, size: size), reason, event)
    context.store.update { $0.showValue() }
    return isDone
  }

  private func stepFromCode(_ steps: Int, _ size: NumberRange.StepSize, _ reason: ChangeReason, _ event: InputEvent?) -> Bool {
    let interaction = pending
    defer { pending = interaction }
    return step(steps, size, reason, event)
  }

  /// A change that's part of an interaction, which `commit` will report.
  @discardableResult private func write(_ value: Double?, _ reason: ChangeReason, _ event: InputEvent?) -> Bool {
    let before = context.state.value
    guard change(value, reason, event) else { return false }
    if pending == nil { startValue = before }
    pending = (reason, event)
    return true
  }

  @discardableResult private func change(_ value: Double?, _ reason: ChangeReason, _ event: InputEvent?) -> Bool {
    let before = context.state.value
    if context.options.value.isControlled { asked = .some(value) }
    let isDone = context.change(\.value, \.value, to: value, reason: reason, event: event)
    if !isDone { asked = nil }
    if context.state.value != before { context.store.update { $0.follow() } }
    return isDone
  }

  private func commit(after delay: Double) {
    stopTimer?()
    stopTimer = context.host.after(delay) { [weak self] in self?.commit(nil) }
  }
  /// Reports the value once an interaction ends, with the event that ended it when that's of the
  /// same kind as the one behind the change.
  private func commit(_ end: InputEvent?) {
    stopTimer?()
    stopTimer = nil
    guard let last = pending else { return }
    pending = nil
    let value = asked ?? context.state.value
    guard value != startValue else { return }
    context.commit(\.value, value, reason: last.reason, event: end?.isSameKind(as: last.event) == true ? end : last.event)
  }

  fileprivate func describe(_ semantics: inout Semantics) {
    let state = context.state, options = context.options
    semantics.label = options.label
    semantics.placeholder = options.placeholder
    semantics.value = state.text
    semantics.numericValue = state.value
    if state.range.min.isFinite, state.range.max.isFinite, state.range.min <= state.range.max {
      semantics.range = state.range.min...state.range.max
    }
    semantics.isDisabled = state.isDisabled
    semantics.isReadOnly = state.isReadOnly
    semantics.isRequired = state.isRequired
    field?.describe(&semantics)
  }
  fileprivate func stepLabel(_ direction: Int) -> String {
    direction > 0 ? context.options.incrementLabel : context.options.decrementLabel
  }
}

public struct NumberInputButtonProps {
  /// Turns off this button alone.
  public var isDisabled: Bool
  public init(isDisabled: Bool = false) { self.isDisabled = isDisabled }
}

public struct NumberInputScrubProps {
  /// Right and up increase.
  public var axis: Axis
  public var pointsPerStep: Double
  public init(axis: Axis = .horizontal, pointsPerStep: Double = 2) {
    self.axis = axis
    self.pointsPerStep = pointsPerStep
  }
}

@MainActor public struct NumberInputSlots {
  public typealias StepButton = Slot<NumberInputState, NumberInputApi, NumberInputButtonProps>

  public let root = Slot<NumberInputState, NumberInputApi, Void>("root")
  /// Holds the input and its buttons.
  public let group = Slot<NumberInputState, NumberInputApi, Void>("group", role: { _ in .group })
  /// Where the adapter puts a text editor. It shows `api.text` and sends edits to `api.setText`.
  public let control = Slot<NumberInputState, NumberInputApi, Void>(
    "control", role: { _ in .textField },
    focus: { $0.state.isDisabled ? .none : .tabStop },
    semantics: { part in Semantics { part.api.describe(&$0) } },
    onKey: { part, key in part.api.key(key) },
    onScroll: { part, input in part.api.scroll(input, on: part.ref) },
    onFocus: { part, input in
      if !input.isFocused { part.api.commitText(event: .focus(input)) }
      part.api.field?.focusChanged(input)
    },
    onAction: { part, action in part.api.adjust(action) })
  public let increment = Self.stepButton("increment", 1)
  public let decrement = Self.stepButton("decrement", -1)
  /// Drag across it to change the value, like a label in a design tool. A click focuses the input.
  public let scrubArea = Slot<NumberInputState, NumberInputApi, NumberInputScrubProps>(
    "scrub-area",
    onPointer: { part, input in part.api.scrub(input, on: part.ref, part.props) },
    bind: { part in { [api = part.api, ref = part.ref] in api.left(ref) } })

  /// Not on the Tab path: the input takes the same steps from the keyboard.
  private static func stepButton(_ name: String, _ direction: Int) -> StepButton {
    StepButton(
      name, role: { _ in .button },
      semantics: { part in
        Semantics {
          $0.label = part.api.stepLabel(direction)
          $0.controls = part.ref("control")
          $0.isDisabled = part.props.isDisabled || !part.state.canStep(direction)
        }
      },
      press: { part, event in part.api.press(direction, event) },
      onPointer: { part, input in
        part.api.button(input, on: part.ref, direction: direction, isDisabled: part.props.isDisabled)
      },
      bind: { part in { [api = part.api, ref = part.ref] in api.left(ref) } })
  }
}

@MainActor public let numberInput = definePrimitive(
  name: "number-input",
  state: { (options: NumberInputOptions) in
    var state = NumberInputState(value: options.value.start)
    state.sync(options)
    state.showValue()
    return state
  },
  sync: { (options: NumberInputOptions, state: inout NumberInputState) in state.sync(options) },
  api: NumberInputApi.init, slots: NumberInputSlots())
