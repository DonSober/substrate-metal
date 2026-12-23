// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/toggle/toggle-group.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. The group renders its own toggles, from data.

import Foundation

/// Toggle buttons that share a value and one Tab stop, like a text editor's bold and italic. Arrows
/// move between them, and Tab goes back to the one focused last. In a toolbar they join the
/// toolbar's stop. Disabled toggles keep focus, so they can be found.
@MainActor public enum ToggleGroup {
  public typealias Instance = PrimitiveInstance<Options, State, Api, Slots>

  public struct Options {
    /// Names the group for VoiceOver.
    public var label: String?
    /// In order.
    public var items: [NavigationItem]
    /// The pressed toggles, in the items' order.
    public var value: Control<[String]>
    /// Whether several can be pressed. Otherwise pressing one lets go of the others.
    public var allowsMultiple: Bool
    /// Whether the one pressed toggle can be let go. `setValue([])` still clears it.
    public var isDeselectable: Bool
    public var isDisabled: Bool
    public var axis: Axis
    public var loops: Bool
    /// The toolbar the group sits in, from `Toolbar`'s api.
    public var toolbar: RovingScope?
    public init(
      items: [NavigationItem], value: Control<[String]> = Control(initial: []), allowsMultiple: Bool = false,
      isDeselectable: Bool = true, isDisabled: Bool = false, axis: Axis = .horizontal, loops: Bool = true,
      toolbar: RovingScope? = nil
    ) {
      self.items = items
      self.value = value
      self.allowsMultiple = allowsMultiple
      self.isDeselectable = isDeselectable
      self.isDisabled = isDisabled
      self.axis = axis
      self.loops = loops
      self.toolbar = toolbar
    }
  }

  public struct State: Equatable, Sendable {
    public var value: [String]
    public var isDisabled = false
    public var axis = Axis.horizontal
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
          context.options.items.map { RovingItem($0.key, isDisabled: $0.isDisabled || context.state.isDisabled) }
        },
        ref: { [unowned context] in context.ref("item", $0) },
        arrows: { [unowned context] in .init(context.state.axis) },
        loops: { [unowned context] in context.options.loops },
        preferred: { [unowned context] in Set(context.state.value) })
    }

    public var value: [String] { context.state.value }
    public func isPressed(_ key: String) -> Bool { value.contains(key) }

    /// Sets the pressed toggles. Only the first counts unless several may be pressed.
    @discardableResult public func setValue(
      _ value: [String], reason: ChangeReason = .imperative, event: InputEvent? = nil
    ) -> Bool {
      var seen: Set<String> = []
      let next = context.options.allowsMultiple
        ? NavigationValue.ordered(value.filter { seen.insert($0).inserted }, by: context.options.items)
        : Array(value.prefix(1))
      return context.change(\.value, \.value, to: next, reason: reason, event: event)
    }

    /// Presses a toggle, or lets go of a pressed one, as a person would.
    @discardableResult public func toggle(
      _ key: String, reason: ChangeReason = .imperative, event: InputEvent? = nil
    ) -> Bool {
      let current = context.latest(\.value)
      let isPressed = current.contains(key)
      guard isPressed || item(key) != nil, !isDisabled(key) else { return false }
      let options = context.options
      if isPressed, !options.allowsMultiple, !options.isDeselectable { return false }
      let others = options.allowsMultiple ? current.filter { $0 != key } : []
      return setValue(isPressed ? others : others + [key], reason: reason, event: event)
    }

    /// Moves focus to a toggle, or the one with the Tab stop.
    public func focus(_ key: String? = nil) {
      guard toolbar != nil else { return roving.focus(key) }
      if let key = key ?? context.options.items.first?.key { context.host.focus(context.ref("item", key)) }
    }

    private var toolbar: RovingScope? { context.options.toolbar }
    var isGroupDisabled: Bool { context.state.isDisabled || toolbar?.isDisabled ?? false }
    func item(_ key: String) -> NavigationItem? { context.options.items.first { $0.key == key } }
    func isDisabled(_ key: String) -> Bool { isGroupDisabled || item(key)?.isDisabled ?? false }

    func policy(_ ref: PartRef) -> FocusPolicy { toolbar?.policy(ref) ?? roving.policy(ref.key) }
    func focusChanged(_ ref: PartRef, _ input: FocusInput) {
      if let toolbar { toolbar.focusChanged(ref, input) } else { roving.focusChanged(ref.key, input) }
    }
    func bind(_ ref: PartRef) -> Cleanup {
      guard let toolbar else { return roving.bind(ref.key) }
      return toolbar.join(ref, .init(isDisabled: { [weak self] in self?.isDisabled(ref.key) ?? true }))
    }
    func key(_ input: KeyPress, on ref: PartRef) -> Bool {
      if let toolbar { return toolbar.key(input, on: ref) }
      return !input.modifiers.contains(.shift) && roving.key(input, on: ref.key) != nil
    }
  }

  @MainActor public struct Slots {
    /// A group, not a toolbar: a toolbar may hold one.
    public let root = Slot<State, Api, Void>(
      "root", role: { _ in .group }, semantics: { part in Semantics { $0.label = part.api.label; $0.isDisabled = part.api.isGroupDisabled } })
    /// Keyed by the item.
    public let item = Slot<State, Api, Void>(
      "item", role: { _ in .button },
      focus: { $0.api.policy($0.ref) },
      semantics: { part in
        Semantics {
          $0.label = part.api.item(part.key)?.label
          $0.isPressed = part.api.isPressed(part.key)
          $0.isDisabled = part.api.isDisabled(part.key)
        }
      },
      press: { part, event in part.api.toggle(part.key, reason: .itemPress, event: event) },
      onKey: { part, input in part.api.key(input, on: part.ref) },
      onFocus: { part, input in part.api.focusChanged(part.ref, input) },
      bind: { $0.api.bind($0.ref) })
  }

  public static let primitive = definePrimitive(
    name: "toggleGroup",
    state: { State(value: $0.value.start) },
    sync: { (options: Options, state: inout State) in
      options.value.sync(&state.value)
      state.isDisabled = options.isDisabled
      state.axis = options.axis
    },
    api: Api.init, slots: Slots())
}
