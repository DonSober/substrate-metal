// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/tabs/tabs.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Tabs come from data; find in page, links and panels kept
// for agents are left out.

import Foundation

/// Tabs: a list with one Tab stop whose arrows move between tabs, and a panel for the selected one.
///
///     let tabs = Tabs.primitive.make(id: "views", host: host, options: .init(items: [.init("list"), .init("board")]))
///     tabs.part(\.tab, "list")
@MainActor public enum Tabs {
  public typealias Instance = PrimitiveInstance<Options, State, Api, Slots>

  public enum Activation: Sendable {
    /// Arrows select the tab they focus.
    case automatic
    /// Arrows only focus. Enter or Space selects.
    case manual
  }

  public struct Options {
    /// Names the group for VoiceOver.
    public var label: String?
    /// In order. Disabled tabs take focus but are never selected.
    public var items: [NavigationItem]
    /// The selected tab. Uncontrolled, it starts on the first enabled tab when it's nil or not
    /// among `items`, without calling `onChange`.
    public var value: Control<String?>
    public var axis: Axis
    public var activation: Activation
    public var loops: Bool
    /// Keeps the panel that's left present, listed in `State.exiting`, until `finishExit`.
    public var animatesPanels: Bool
    public init(
      items: [NavigationItem], value: Control<String?> = Control(initial: nil), axis: Axis = .horizontal,
      activation: Activation = .automatic, loops: Bool = true, animatesPanels: Bool = false
    ) {
      self.items = items
      self.value = value
      self.axis = axis
      self.activation = activation
      self.loops = loops
      self.animatesPanels = animatesPanels
    }
  }

  public struct State: Equatable, Sendable {
    public var value: String?
    public var axis: Axis
    /// Which way the last selection moved.
    public var direction = SelectionDirection.none
    /// Panels animating out.
    public var exiting: [String] = []
  }

  public struct PanelProps {
    /// Whether the panel stays rendered, hidden, while its tab isn't selected.
    public var keepsMounted: Bool
    public init(keepsMounted: Bool = false) { self.keepsMounted = keepsMounted }
  }

  @MainActor public final class Api {
    private let context: PrimitiveContext<Options, State>
    public let roving: RovingFocus
    private var hasPicked: Bool
    private var isAskingPanel = false

    var label: String? { context.options.label }

    init(_ context: PrimitiveContext<Options, State>) {
      self.context = context
      hasPicked = !context.options.items.isEmpty
      roving = RovingFocus(
        host: context.host,
        items: { [unowned context] in context.options.items.map { RovingItem($0.key, isDisabled: $0.isDisabled) } },
        ref: { [unowned context] in context.ref("tab", $0) },
        arrows: { [unowned context] in .init(context.state.axis) },
        loops: { [unowned context] in context.options.loops },
        remembers: false,
        preferred: { [unowned context] in context.state.value.map { [$0] } ?? [] })
      context.onOptions { [weak self] _ in self?.check() }
      context.onDestroy(context.store.subscribe { [weak self] old, next in
        if old.value != next.value { self?.selected(from: old.value, to: next.value) }
      })
    }

    public var value: String? { context.state.value }

    /// Selects a tab, or nothing. False for a disabled tab, or when nothing changed.
    @discardableResult public func select(
      _ value: String?, reason: ChangeReason = .imperative, event: InputEvent? = nil
    ) -> Bool {
      if let value, item(value)?.isDisabled ?? false { return false }
      guard context.change(\.value, \.value, to: value, reason: reason, event: event) else { return false }
      // Code that selects a tab doesn't scroll to it.
      if let value, event != nil { context.host.reveal(context.ref("tab", value)) }
      return true
    }

    /// Moves focus to the tab with the Tab stop.
    public func focus() { roving.focus() }

    /// A panel's exit animation ended.
    public func finishExit(_ key: String) { context.store.update { $0.exiting.removeAll { $0 == key } } }

    func item(_ key: String) -> NavigationItem? { context.options.items.first { $0.key == key } }
    func position(_ key: String) -> Int? { context.options.items.firstIndex { $0.key == key }.map { $0 + 1 } }
    var count: Int { context.options.items.count }

    func key(_ input: KeyPress, on key: String) -> Bool {
      guard input.modifiers.isEmpty, let move = roving.key(input, on: key) else { return false }
      if move.didMove, context.options.activation == .automatic {
        select(move.to, reason: .listNavigation, event: .key(input))
      }
      return true
    }

    /// A panel takes Tab only when nothing inside it can.
    func panelPolicy(_ ref: PartRef) -> FocusPolicy {
      guard context.state.value == ref.key, !isAskingPanel else { return .none }
      isAskingPanel = true
      defer { isAskingPanel = false }
      return context.host.tabStops(in: ref).isEmpty ? .tabStop : .none
    }

    /// Uncontrolled tabs always select something, so a selected tab that's gone gives way.
    private func check() {
      let items = context.options.items
      guard !items.isEmpty else { return }
      let isFirst = !hasPicked
      hasPicked = true
      guard !context.options.value.isControlled, !items.contains(where: { $0.key == value }),
            let first = items.first(where: { !$0.isDisabled }) else { return }
      if isFirst { context.store.update { $0.value = first.key } } else { select(first.key, reason: .itemRemoved) }
    }

    private func selected(from old: String?, to next: String?) {
      let (options, host) = (context.options, context.host)
      let direction = SelectionDirection.between(old, next, in: options.items, axis: context.state.axis, host: host) {
        context.ref("tab", $0)
      }
      context.store.update {
        $0.direction = direction
        $0.exiting = NavigationValue.exiting($0.exiting, from: old.map { [$0] } ?? [], to: next.map { [$0] } ?? []) {
          options.animatesPanels && host.part(context.ref("panel", $0)) != nil
        }
      }
    }
  }

  @MainActor public struct Slots {
    public let root = Slot<State, Api, Void>("root")
    public let list = Slot<State, Api, Void>(
      "list", role: { _ in .tabList }, semantics: { part in Semantics { $0.label = part.api.label; $0.orientation = part.state.axis } })
    /// Keyed by the tab.
    public let tab = Slot<State, Api, Void>(
      "tab", role: { _ in .tab },
      focus: { $0.api.roving.policy($0.key) },
      semantics: { part in
        Semantics {
          let panel = part.ref("panel", part.key)
          $0.label = part.api.item(part.key)?.label
          $0.isSelected = part.state.value == part.key
          $0.isDisabled = part.api.item(part.key)?.isDisabled ?? false
          $0.controls = part.host.part(panel) == nil ? nil : panel
          $0.position = part.api.position(part.key)
          $0.setSize = part.api.count
        }
      },
      press: { part, event in part.api.select(part.key, reason: .itemPress, event: event) },
      onKey: { part, input in part.api.key(input, on: part.key) },
      onFocus: { part, input in part.api.roving.focusChanged(part.key, input) },
      bind: { $0.api.roving.bind($0.key) })
    /// Keyed by its tab.
    public let panel = Slot<State, Api, PanelProps>(
      "panel", role: { _ in .tabPanel },
      present: { $0.props.keepsMounted || $0.state.value == $0.key || $0.state.exiting.contains($0.key) },
      focus: { $0.api.panelPolicy($0.ref) },
      semantics: { part in
        Semantics {
          $0.labelledBy = part.ref("tab", part.key)
          $0.isHidden = part.state.value != part.key
        }
      },
      bind: { part in { part.api.finishExit(part.key) } })
  }

  public static let primitive = definePrimitive(
    name: "tabs",
    state: { (options: Options) in
      let start = options.value.start
      let isKnown = options.value.isControlled || options.items.contains { $0.key == start }
      let value = isKnown ? start : options.items.first { !$0.isDisabled }?.key ?? start
      return State(value: value, axis: options.axis)
    },
    sync: { options, state in
      options.value.sync(&state.value)
      state.axis = options.axis
    },
    api: Api.init, slots: Slots())
}
