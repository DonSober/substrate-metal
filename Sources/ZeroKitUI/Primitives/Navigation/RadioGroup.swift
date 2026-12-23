// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/radio/{radio,radio-api,radio-parts}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Items come from data; the hidden input that posts a
// form is left out, and Enter calls `onSubmit`.

import Foundation

/// A radio group. As with native radios, arrows on both axes move the choice, disabled items are
/// skipped, and Tab lands on the checked one. In a toolbar it joins the toolbar's Tab stop and
/// arrows, which then only move focus: Space, Enter or a press checks.
@MainActor public enum RadioGroup {
  public typealias Instance = PrimitiveInstance<Options, State, Api, Slots>

  public struct Options {
    /// Names the group for VoiceOver.
    public var label: String?
    /// In order.
    public var items: [NavigationItem]
    public var value: Control<String?>
    /// Disables every item. They can't be focused.
    public var isDisabled: Bool
    /// Items take focus, but nothing changes the value.
    public var isReadOnly: Bool
    public var isRequired: Bool
    public var loops: Bool
    /// Which way the items run, for accessibility and `State.direction`. Arrows on both axes work either way.
    public var axis: Axis?
    /// Keeps the indicator that's left present, listed in `State.exiting`, until `finishExit`.
    public var animatesIndicator: Bool
    /// The toolbar the group sits in, from `Toolbar`'s api.
    public var toolbar: RovingScope?
    /// Enter on an item, outside a toolbar, for a form's default action.
    public var onSubmit: (@MainActor () -> Void)?
    public init(
      items: [NavigationItem], value: Control<String?> = Control(initial: nil), isDisabled: Bool = false,
      isReadOnly: Bool = false, isRequired: Bool = false, loops: Bool = true, axis: Axis? = nil,
      animatesIndicator: Bool = false, toolbar: RovingScope? = nil, onSubmit: (@MainActor () -> Void)? = nil
    ) {
      self.items = items
      self.value = value
      self.isDisabled = isDisabled
      self.isReadOnly = isReadOnly
      self.isRequired = isRequired
      self.loops = loops
      self.axis = axis
      self.animatesIndicator = animatesIndicator
      self.toolbar = toolbar
      self.onSubmit = onSubmit
    }
  }

  public struct State: Equatable, Sendable {
    public var value: String?
    public var isDisabled = false
    public var isReadOnly = false
    public var isRequired = false
    public var axis: Axis?
    /// Which way the checked item last moved.
    public var direction = SelectionDirection.none
    /// Indicators animating out.
    public var exiting: [String] = []
  }

  public struct IndicatorProps {
    /// Whether the indicator stays rendered while its item is unchecked.
    public var keepsMounted: Bool
    public init(keepsMounted: Bool = false) { self.keepsMounted = keepsMounted }
  }

  @MainActor public final class Api {
    private let context: PrimitiveContext<Options, State>
    private let roving: RovingFocus

    var label: String? { context.options.label }

    init(_ context: PrimitiveContext<Options, State>) {
      self.context = context
      roving = RovingFocus(
        host: context.host,
        items: { [unowned context] in
          context.options.items.map {
            RovingItem($0.key, isDisabled: $0.isDisabled, isFocusable: !$0.isDisabled && !context.state.isDisabled)
          }
        },
        ref: { [unowned context] in context.ref("item", $0) },
        arrows: { .both },
        loops: { [unowned context] in context.options.loops },
        remembers: false,
        preferred: { [unowned context] in context.state.value.map { [$0] } ?? [] },
        move: { [unowned context] input, move in
          // Native radios leave Home and End alone.
          guard input.modifiers.isEmpty, input.key != .home, input.key != .end,
                let step = RovingStep.of(input.key, arrows: .both, direction: move.direction),
                let at = move.items.firstIndex(of: move.from),
                let next = step.index(from: at, count: move.items.count, loops: context.options.loops) else { return nil }
          return move.items[next].key
        })
      context.onDestroy(context.store.subscribe { [weak self] old, next in
        if old.value != next.value { self?.checked(from: old.value, to: next.value) }
      })
    }

    public var value: String? { context.state.value }

    /// Checks an item, as a person would. Disabled items and read-only groups refuse.
    @discardableResult public func setValue(
      _ value: String?, reason: ChangeReason = .imperative, event: InputEvent? = nil
    ) -> Bool {
      guard !context.state.isDisabled, !context.state.isReadOnly, !isToolbarDisabled else { return false }
      if let value, item(value)?.isDisabled ?? false { return false }
      return context.change(\.value, \.value, to: value, reason: reason, event: event)
    }

    /// Goes back to the first value, for a form's reset.
    public func reset() { context.change(\.value, \.value, to: context.options.value.initial, reason: .reset) }

    /// Moves focus to the checked item, or the first that can take it.
    public func focus() {
      guard toolbar != nil else { return roving.focus() }
      let items = context.options.items.filter { !isDisabled($0.key) }
      if let item = items.first(where: { $0.key == value }) ?? items.first { context.host.focus(context.ref("item", item.key)) }
    }

    /// An indicator's exit animation ended.
    public func finishExit(_ key: String) { context.store.update { $0.exiting.removeAll { $0 == key } } }

    private var toolbar: RovingScope? { context.options.toolbar }
    var isToolbarDisabled: Bool { toolbar?.isDisabled ?? false }
    func item(_ key: String) -> NavigationItem? { context.options.items.first { $0.key == key } }
    /// Disabled by itself or the group. Such an item can't take focus.
    func isDisabled(_ key: String) -> Bool { context.state.isDisabled || item(key)?.isDisabled ?? false }
    func position(_ key: String) -> Int? { context.options.items.firstIndex { $0.key == key }.map { $0 + 1 } }
    var count: Int { context.options.items.count }

    func policy(_ ref: PartRef) -> FocusPolicy { toolbar?.policy(ref) ?? roving.policy(ref.key) }
    func focusChanged(_ ref: PartRef, _ input: FocusInput) {
      if let toolbar { toolbar.focusChanged(ref, input) } else { roving.focusChanged(ref.key, input) }
    }
    func bind(_ ref: PartRef) -> Cleanup {
      guard let toolbar else { return roving.bind(ref.key) }
      return toolbar.join(ref, .init(
        isDisabled: { [weak self] in self.map { $0.isDisabled(ref.key) || $0.isToolbarDisabled } ?? true },
        isFocusable: { [weak self] in self.map { !$0.isDisabled(ref.key) } ?? false }))
    }
    func key(_ input: KeyPress, on ref: PartRef) -> Bool {
      if let toolbar { return toolbar.key(input, on: ref) }
      if input.key == .enter, input.modifiers.isEmpty {
        // Taken either way, since Enter doesn't check a radio.
        if !input.isRepeat { context.options.onSubmit?() }
        return true
      }
      guard let move = roving.key(input, on: ref.key) else { return false }
      if move.didMove { setValue(move.to, reason: .listNavigation, event: .key(input)) }
      return true
    }

    private func checked(from old: String?, to next: String?) {
      let (options, host) = (context.options, context.host)
      let direction = context.state.axis.map { axis in
        SelectionDirection.between(old, next, in: options.items, axis: axis, host: host) { context.ref("item", $0) }
      }
      context.store.update {
        $0.direction = direction ?? .none
        $0.exiting = NavigationValue.exiting($0.exiting, from: old.map { [$0] } ?? [], to: next.map { [$0] } ?? []) {
          options.animatesIndicator && host.part(context.ref("indicator", $0)) != nil
        }
      }
    }
  }

  @MainActor public struct Slots {
    public let root = Slot<State, Api, Void>(
      "root", role: { _ in .radioGroup },
      semantics: { part in
        Semantics {
          $0.label = part.api.label
          $0.orientation = part.state.axis
          $0.isRequired = part.state.isRequired
          $0.isReadOnly = part.state.isReadOnly
          $0.isDisabled = part.state.isDisabled || part.api.isToolbarDisabled
        }
      })
    /// Keyed by the item.
    public let item = Slot<State, Api, Void>(
      "item", role: { _ in .radio },
      focus: { $0.api.policy($0.ref) },
      semantics: { part in
        Semantics {
          $0.label = part.api.item(part.key)?.label
          $0.checked = part.state.value == part.key ? .on : .off
          $0.isDisabled = part.api.isDisabled(part.key) || part.api.isToolbarDisabled
          $0.isReadOnly = part.state.isReadOnly
          $0.position = part.api.position(part.key)
          $0.setSize = part.api.count
        }
      },
      press: { part, event in part.api.setValue(part.key, reason: .itemPress, event: event) },
      onKey: { part, input in part.api.key(input, on: part.ref) },
      onFocus: { part, input in part.api.focusChanged(part.ref, input) },
      bind: { $0.api.bind($0.ref) })
    /// The mark inside a checked item, keyed by it.
    public let indicator = Slot<State, Api, IndicatorProps>(
      "indicator",
      present: { $0.props.keepsMounted || $0.state.value == $0.key || $0.state.exiting.contains($0.key) },
      semantics: { _ in Semantics { $0.isHidden = true } },
      bind: { part in { part.api.finishExit(part.key) } })
  }

  public static let primitive = define("radioGroup")

  static func define(_ name: String, axis: Axis? = nil) -> Primitive<Options, State, Api, Slots> {
    definePrimitive(
      name: name,
      state: { State(value: $0.value.start) },
      sync: { options, state in
        options.value.sync(&state.value)
        state.isDisabled = options.isDisabled
        state.isReadOnly = options.isReadOnly
        state.isRequired = options.isRequired
        state.axis = options.axis ?? axis
      },
      api: Api.init, slots: Slots())
  }
}
