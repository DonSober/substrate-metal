// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/stepper/stepper.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with the steps as data.

public struct StepperStep: Hashable, Sendable {
  public var value: String
  public var label: String?
  /// It can't be chosen, and next and previous skip it.
  public var isDisabled: Bool
  /// Marks a step after the current one as done, which a linear stepper lets people jump past.
  /// Steps before the current one are done without it.
  public var isCompleted: Bool
  public init(_ value: String, label: String? = nil, isDisabled: Bool = false, isCompleted: Bool = false) {
    self.value = value
    self.label = label
    self.isDisabled = isDisabled
    self.isCompleted = isCompleted
  }
}

public struct StepperOptions {
  public var steps: [StepperStep]
  /// Nil makes the first step current.
  public var value: Control<String?>
  /// Which arrows move between steps.
  public var axis = Axis.horizontal
  /// Steps are taken in order: back to any, forward only to the next, or past completed ones.
  public var isLinear = true
  public var loops = true
  public var label: String?
  public var nextLabel = "Next"
  public var previousLabel = "Previous"
  public init(_ steps: [StepperStep], value: Control<String?> = Control(initial: nil),
              _ configure: (inout StepperOptions) -> Void = { _ in }) {
    self.steps = steps
    self.value = value
    configure(&self)
  }
}

public struct StepperState: Equatable {
  public enum Status: Sendable { case complete, current, upcoming }
  public var value: String?
  public fileprivate(set) var steps: [StepperStep] = []
  public fileprivate(set) var axis = Axis.horizontal
  public fileprivate(set) var isLinear = true
  /// The step before one that was removed: current until the value moves on, like while its owner
  /// decides.
  fileprivate var standIn: String?

  fileprivate func index(_ value: String?) -> Int? { value.flatMap { value in steps.firstIndex { $0.value == value } } }
  private var currentIndex: Int? {
    index(value) ?? (value == nil ? nil : index(standIn)) ?? (steps.isEmpty ? nil : 0)
  }
  public var current: String? { currentIndex.map { steps[$0].value } }

  public func status(_ value: String) -> Status {
    guard let index = index(value), let now = currentIndex else { return .upcoming }
    if index == now { return .current }
    return steps[index].isCompleted || index < now ? .complete : .upcoming
  }
  /// Whether a step can be chosen now.
  public func isReachable(_ value: String) -> Bool {
    guard let index = index(value), !steps[index].isDisabled, let now = currentIndex else { return false }
    return !isLinear || index <= now + 1 || steps[(now + 1)..<index].allSatisfy { $0.isDisabled || $0.isCompleted }
  }
  /// The nearest enabled step after the current one, or before it.
  public func step(_ direction: Int) -> String? {
    guard let now = currentIndex else { return nil }
    let rest = direction > 0 ? Array(steps[(now + 1)...]) : steps[..<now].reversed()
    return rest.first { !$0.isDisabled }?.value
  }
}

@MainActor public final class StepperApi {
  private let context: PrimitiveContext<StepperOptions, StepperState>
  private var known: [StepperStep]

  init(_ context: PrimitiveContext<StepperOptions, StepperState>) {
    self.context = context
    known = context.state.steps
    context.onOptions { [weak self] _ in self?.stepsChanged() }
  }

  /// Nil until one is chosen, when the first step is current.
  public var value: String? { context.state.value }

  /// Makes a step current. Steps that are disabled, out of reach or unknown never are.
  @discardableResult public func setValue(_ value: String, reason: ChangeReason = .imperative,
                                          event: InputEvent? = nil) -> Bool {
    context.state.isReachable(value) && context.change(\.value, \.value, to: value, reason: reason, event: event)
  }
  private var latestState: StepperState {
    var state = context.state
    state.value = context.latest(\.value)
    return state
  }
  @discardableResult public func next(reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    latestState.step(1).map { setValue($0, reason: reason, event: event) } ?? false
  }
  @discardableResult public func previous(reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    latestState.step(-1).map { setValue($0, reason: reason, event: event) } ?? false
  }
  @discardableResult public func focus() -> Bool {
    context.state.current.map { context.host.focus(context.ref("trigger", $0)) } ?? false
  }

  /// When the current step is removed, the nearest enabled one before it takes over, or the first.
  private func stepsChanged() {
    let before = known, state = context.state
    known = state.steps
    guard let value = state.value, state.index(value) == nil,
          let index = before.firstIndex(where: { $0.value == value }) else { return }
    func isUsable(_ step: String) -> Bool { state.steps.contains { $0.value == step && !$0.isDisabled } }
    let next = before[..<index].reversed().first { isUsable($0.value) }?.value
      ?? state.steps.first { !$0.isDisabled }?.value
    context.store.update { $0.standIn = next }
    if !context.options.value.isControlled {
      context.change(\.value, \.value, to: next, reason: .itemRemoved)
    }
  }

  /// The step with the Tab stop: the one focus is on, or the current one.
  fileprivate var stop: String? {
    if let focused = context.host.focused, focused == context.ref("trigger", focused.key) { return focused.key }
    return context.state.current
  }

  /// Arrows along the axis, Home and End. Steps out of reach take focus too, so people hear what's
  /// ahead.
  fileprivate func key(_ press: KeyPress, from value: String) -> Bool {
    let state = context.state, count = state.steps.count
    guard press.modifiers.isDisjoint(with: [.option, .control, .command]), let index = state.index(value) else { return false }
    let ahead = context.host.layoutDirection == .rightToLeft ? -1 : 1
    var next: Int
    switch (press.key, state.axis) {
    case (.home, _): next = 0
    case (.end, _): next = count - 1
    case (.down, .vertical): next = index + 1
    case (.up, .vertical): next = index - 1
    case (.right, .horizontal): next = index + ahead
    case (.left, .horizontal): next = index - ahead
    default: return false
    }
    next = context.options.loops ? (next + count) % count : min(max(next, 0), count - 1)
    context.host.focus(context.ref("trigger", state.steps[next].value))
    return true
  }
  fileprivate var options: StepperOptions { context.options }
}

public struct StepperPanelProps {
  /// Keeps the panel, hidden, while its step isn't current, so what was typed in it stays.
  public var staysMounted: Bool
  public init(staysMounted: Bool = false) { self.staysMounted = staysMounted }
}

/// Every part but the root, list and buttons is keyed by its step's value.
@MainActor public struct StepperSlots {
  public typealias Part = Slot<StepperState, StepperApi, Void>
  public let root = Part("root", role: { _ in .group }, semantics: { part in
    Semantics { $0.label = part.api.options.label }
  })
  public let list = Part("list", role: { _ in .list }, semantics: { part in
    Semantics { $0.orientation = part.state.axis }
  })
  public let item = Part("item", role: { _ in .listItem }, semantics: { part in
    Semantics {
      $0.position = part.state.index(part.key).map { $0 + 1 }
      $0.setSize = part.state.steps.count
    }
  })
  public let trigger = Part(
    "trigger", role: { _ in .button },
    focus: { $0.api.stop == $0.key ? .tabStop : .programmatic },
    semantics: { part in
      Semantics {
        $0.label = part.state.index(part.key).flatMap { part.state.steps[$0].label }
        $0.labelledBy = part.shown("title", part.key)
        $0.describedBy = part.shown("description", part.key)
        $0.isSelected = part.state.status(part.key) == .current
        $0.isDisabled = !part.state.isReachable(part.key)
      }
    },
    press: { part, event in part.api.setValue(part.key, reason: .itemPress, event: event) },
    onKey: { part, key in part.api.key(key, from: part.key) })
  public let indicator = Part("indicator")
  public let separator = Part("separator", semantics: { _ in Semantics { $0.isHidden = true } })
  public let title = Part("title", role: { _ in .text })
  public let description = Part("description", role: { _ in .text })
  public let panel = Slot<StepperState, StepperApi, StepperPanelProps>(
    "panel", role: { _ in .group },
    present: { $0.props.staysMounted || $0.state.status($0.key) == .current },
    semantics: { part in
      Semantics {
        $0.labelledBy = part.shown("title", part.key)
        $0.isHidden = part.state.status(part.key) != .current
      }
    })
  public let previous = Part(
    "previous", role: { _ in .button }, focus: { _ in .tabStop },
    semantics: { part in
      Semantics { $0.label = part.api.options.previousLabel; $0.isDisabled = part.state.step(-1) == nil }
    },
    press: { part, event in part.api.previous(reason: .previousPress, event: event) })
  public let next = Part(
    "next", role: { _ in .button }, focus: { _ in .tabStop },
    semantics: { part in
      Semantics { $0.label = part.api.options.nextLabel; $0.isDisabled = part.state.step(1) == nil }
    },
    press: { part, event in part.api.next(reason: .nextPress, event: event) })
}

@MainActor public let stepper = definePrimitive(
  name: "stepper",
  state: { StepperState(value: $0.value.start) },
  sync: { (options: StepperOptions, state: inout StepperState) in
    options.value.sync(&state.value)
    state.steps = options.steps
    state.axis = options.axis
    state.isLinear = options.isLinear
  },
  api: StepperApi.init, slots: StepperSlots())
