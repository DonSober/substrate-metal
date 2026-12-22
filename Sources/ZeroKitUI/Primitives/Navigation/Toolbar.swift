// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/toolbar/toolbar.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. A link is an item with another role, and a text field joins through
// the scope.

import Foundation

/// A row of controls with one Tab stop: arrows move between them, and Tab goes back to the one
/// focused last.
///
/// Its own items are keyed parts. A `ToggleGroup`, `RadioGroup` or `SegmentedControl` in it takes
/// `api.scope` as its `toolbar` option, and any other part joins the scope itself.
@MainActor public enum Toolbar {
  public typealias Instance = PrimitiveInstance<Options, State, Api, Slots>

  public struct Options {
    /// Names the group for VoiceOver.
    public var label: String?
    public var axis: Axis
    public var loops: Bool
    /// Stops every item from being used. They keep focus, so they can be found.
    public var isDisabled: Bool
    public init(axis: Axis = .horizontal, loops: Bool = true, isDisabled: Bool = false) {
      self.axis = axis
      self.loops = loops
      self.isDisabled = isDisabled
    }
  }

  public struct State: Equatable, Sendable {
    public var axis = Axis.horizontal
    public var isDisabled = false
  }

  public struct ItemProps {
    /// A label, and whatever else it means, like that it opens a menu. `isDisabled` is set for you.
    public var semantics: Semantics
    public var role: Role
    public var isDisabled: Bool
    /// Whether arrows still reach it while disabled, so a tooltip can say why.
    public var isFocusableWhenDisabled: Bool
    /// Whether the group it sits in is disabled.
    public var isGroupDisabled: Bool
    public var press: @MainActor (InputEvent?) -> Void
    public init(
      _ semantics: Semantics = Semantics(), role: Role = .button, isDisabled: Bool = false,
      isFocusableWhenDisabled: Bool = true, isGroupDisabled: Bool = false, press: @escaping @MainActor (InputEvent?) -> Void
    ) {
      self.semantics = semantics
      self.role = role
      self.isDisabled = isDisabled
      self.isFocusableWhenDisabled = isFocusableWhenDisabled
      self.isGroupDisabled = isGroupDisabled
      self.press = press
    }
  }

  public struct GroupProps {
    public var label: String?
    /// Give the same to the items in it, or `scope.inGroup(isDisabled:)` to a primitive in it.
    public var isDisabled: Bool
    public init(label: String? = nil, isDisabled: Bool = false) {
      self.label = label
      self.isDisabled = isDisabled
    }
  }

  @MainActor public final class Api {
    private let context: PrimitiveContext<Options, State>
    /// What other primitives in the toolbar join.
    public let scope: RovingScope

    var label: String? { context.options.label }

    init(_ context: PrimitiveContext<Options, State>) {
      self.context = context
      // Holds the context, since a group in the toolbar can outlive it for a render.
      scope = RovingScope(
        host: context.host,
        arrows: { .init(context.state.axis) },
        loops: { context.options.loops },
        isDisabled: { context.state.isDisabled })
    }

    /// Moves focus to the item with the Tab stop: the one focused last, or the first.
    public func focus() { scope.focus() }

    func isDisabled(_ props: ItemProps) -> Bool { props.isDisabled || props.isGroupDisabled || context.state.isDisabled }
    func bind(_ ref: PartRef) -> Cleanup {
      // Reads the props the item last rendered with.
      let props = { [weak context] in context?.props(ref.slot, ref.key, as: ItemProps.self) }
      return scope.join(ref, .init(
        isDisabled: { [weak self] in props().flatMap { self?.isDisabled($0) } ?? true },
        isFocusable: { [weak self] in
          guard let self, let props = props() else { return false }
          return !isDisabled(props) || props.isFocusableWhenDisabled
        }))
    }
  }

  @MainActor public struct Slots {
    public let root = Slot<State, Api, Void>(
      "root", role: { _ in .toolbar },
      semantics: { part in
        Semantics {
          $0.label = part.api.label
          $0.orientation = part.state.axis
          $0.isDisabled = part.state.isDisabled
        }
      })
    /// A button, or anything pressed, by key.
    public let item = Slot<State, Api, ItemProps>(
      "item", role: { $0.props.role },
      focus: { $0.api.scope.policy($0.ref) },
      semantics: { part in
        var semantics = part.props.semantics
        semantics.isDisabled = part.api.isDisabled(part.props)
        return semantics
      },
      press: { part, event in part.props.press(event) },
      onKey: { part, input in part.api.scope.key(input, on: part.ref) },
      onFocus: { part, input in part.api.scope.focusChanged(part.ref, input) },
      bind: { $0.api.bind($0.ref) })
    public let group = Slot<State, Api, GroupProps>(
      "group", role: { _ in .group },
      semantics: { part in
        Semantics {
          $0.label = part.props.label
          $0.isDisabled = part.props.isDisabled || part.state.isDisabled
        }
      })
    /// A line across the toolbar.
    public let separator = Slot<State, Api, Void>(
      "separator", role: { _ in .separator },
      semantics: { part in Semantics { $0.orientation = part.state.axis == .horizontal ? .vertical : .horizontal } })
  }

  public static let primitive = definePrimitive(
    name: "toolbar",
    state: { (_: Options) in State() },
    sync: { options, state in
      state.axis = options.axis
      state.isDisabled = options.isDisabled
    },
    api: Api.init, slots: Slots())
}
