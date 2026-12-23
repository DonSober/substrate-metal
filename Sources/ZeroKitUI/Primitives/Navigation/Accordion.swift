// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/accordion/accordion.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Items come from data; find in page and panel measuring are left
// out.

import Foundation

/// Sections that open and close under their headers. Each trigger is a Tab stop of its own, also
/// while disabled.
@MainActor public enum Accordion {
  public typealias Instance = PrimitiveInstance<Options, State, Api, Slots>

  public struct Item {
    public var key: String
    public var label: String?
    public var isDisabled: Bool
    /// Runs before the item opens or closes, and before the accordion's `onChange`. `cancel()`
    /// stops the whole change.
    public var onOpenChange: (@MainActor (Bool, ChangeDetails) -> Void)?
    public init(
      _ key: String, label: String? = nil, isDisabled: Bool = false,
      onOpenChange: (@MainActor (Bool, ChangeDetails) -> Void)? = nil
    ) {
      self.key = key
      self.label = label
      self.isDisabled = isDisabled
      self.onOpenChange = onOpenChange
    }
  }

  public struct Options {
    /// In order.
    public var items: [Item]
    /// The open items.
    public var value: Control<[String]>
    /// Whether several can be open. Otherwise opening one closes the others.
    public var allowsMultiple: Bool
    /// Whether the open item can close when only one may be open.
    public var isCollapsible: Bool
    public var isDisabled: Bool
    /// Keeps a panel that closes present, listed in `State.exiting`, until `finishExit`.
    public var animatesPanels: Bool
    /// The headers' level, for accessibility.
    public var headingLevel: Int
    public init(
      items: [Item], value: Control<[String]> = Control(initial: []), allowsMultiple: Bool = false,
      isCollapsible: Bool = true, isDisabled: Bool = false, animatesPanels: Bool = false, headingLevel: Int = 3
    ) {
      self.items = items
      self.value = value
      self.allowsMultiple = allowsMultiple
      self.isCollapsible = isCollapsible
      self.isDisabled = isDisabled
      self.animatesPanels = animatesPanels
      self.headingLevel = headingLevel
    }
  }

  public struct State: Equatable, Sendable {
    public var value: [String]
    public var allowsMultiple = false
    public var isCollapsible = true
    public var isDisabled = false
    /// Panels animating out.
    public var exiting: [String] = []
  }

  public struct PanelProps {
    /// Whether the panel stays rendered, hidden, while closed.
    public var keepsMounted: Bool
    public init(keepsMounted: Bool = false) { self.keepsMounted = keepsMounted }
  }

  @MainActor public final class Api {
    private let context: PrimitiveContext<Options, State>

    init(_ context: PrimitiveContext<Options, State>) {
      self.context = context
      context.onDestroy(context.store.subscribe { [weak self] old, next in
        if old.value != next.value { self?.changed(from: old.value, to: next.value) }
      })
    }

    public var value: [String] { context.state.value }
    private var latest: [String] { context.latest(\.value) }
    public func isOpen(_ key: String) -> Bool { value.contains(key) }

    /// Sets the open items. Only the first counts unless several may be open.
    @discardableResult public func setValue(
      _ value: [String], reason: ChangeReason = .imperative, event: InputEvent? = nil
    ) -> Bool {
      let old = latest
      let next = context.state.allowsMultiple ? value : Array(value.prefix(1))
      // Every item hears first, and any of them can stop the change.
      for key in old.filter({ !next.contains($0) }) + next.filter({ !old.contains($0) }) {
        guard let onOpenChange = item(key)?.onOpenChange else { continue }
        let details = ChangeDetails(reason: reason, event: event)
        onOpenChange(next.contains(key), details)
        if details.isCanceled { return false }
      }
      return context.change(\.value, \.value, to: next, reason: reason, event: event)
    }

    @discardableResult public func open(_ key: String, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
      guard !latest.contains(key) else { return false }
      return setValue(context.state.allowsMultiple ? latest + [key] : [key], reason: reason, event: event)
    }
    /// Closes an item, unless it's the one that must stay open.
    @discardableResult public func close(_ key: String, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
      guard latest.contains(key), !isLocked(key, among: latest) else { return false }
      return setValue(latest.filter { $0 != key }, reason: reason, event: event)
    }
    @discardableResult public func toggle(_ key: String, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
      latest.contains(key) ? close(key, reason: reason, event: event) : open(key, reason: reason, event: event)
    }
    /// Opens every enabled item, when several may be open.
    @discardableResult public func openAll(reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
      guard context.state.allowsMultiple else { return false }
      let closed = context.options.items.map(\.key).filter { !latest.contains($0) && !isDisabled($0) }
      return setValue(latest + closed, reason: reason, event: event)
    }
    /// Closes every item that may close.
    @discardableResult public func closeAll(reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
      setValue(latest.filter { isLocked($0, among: latest) || isDisabled($0) }, reason: reason, event: event)
    }

    /// Moves focus to an item's trigger, or the first.
    public func focus(_ key: String? = nil) {
      if let key = key ?? context.options.items.first?.key { context.host.focus(context.ref("trigger", key)) }
    }

    /// A panel's exit animation ended.
    public func finishExit(_ key: String) { context.store.update { $0.exiting.removeAll { $0 == key } } }

    func item(_ key: String) -> Item? { context.options.items.first { $0.key == key } }
    func isDisabled(_ key: String) -> Bool { context.state.isDisabled || item(key)?.isDisabled ?? false }
    /// Only one may be open, and it can't close.
    func isLocked(_ key: String) -> Bool { isLocked(key, among: value) }
    private func isLocked(_ key: String, among open: [String]) -> Bool {
      !context.state.allowsMultiple && !context.state.isCollapsible && open.contains(key)
    }
    var headingLevel: Int { context.options.headingLevel }

    private func changed(from old: [String], to next: [String]) {
      let (animates, host) = (context.options.animatesPanels, context.host)
      context.store.update {
        $0.exiting = NavigationValue.exiting($0.exiting, from: old, to: next) {
          animates && host.part(context.ref("panel", $0)) != nil
        }
      }
    }
  }

  /// Every slot but `root` is keyed by the item.
  @MainActor public struct Slots {
    public let root = Slot<State, Api, Void>("root")
    public let item = Slot<State, Api, Void>("item")
    public let header = Slot<State, Api, Void>(
      "header", role: { _ in .heading }, semantics: { part in Semantics { $0.level = part.api.headingLevel } })
    public let trigger = Slot<State, Api, Void>(
      "trigger", role: { _ in .button }, focus: { _ in .tabStop },
      semantics: { part in
        Semantics {
          let panel = part.ref("panel", part.key)
          $0.label = part.api.item(part.key)?.label
          $0.isExpanded = part.api.isOpen(part.key)
          // Also when the open item can't close.
          $0.isDisabled = part.api.isDisabled(part.key) || part.api.isLocked(part.key)
          $0.controls = part.host.part(panel) == nil ? nil : panel
        }
      },
      press: { part, event in part.api.toggle(part.key, reason: .triggerPress, event: event) })
    public let panel = Slot<State, Api, PanelProps>(
      "panel", role: { _ in .region },
      present: { $0.props.keepsMounted || $0.api.isOpen($0.key) || $0.state.exiting.contains($0.key) },
      semantics: { part in
        Semantics {
          $0.labelledBy = part.ref("trigger", part.key)
          $0.isHidden = !part.api.isOpen(part.key)
        }
      },
      bind: { part in { part.api.finishExit(part.key) } })
  }

  public static let primitive = definePrimitive(
    name: "accordion",
    state: { State(value: $0.value.start) },
    sync: { (options: Options, state: inout State) in
      options.value.sync(&state.value)
      state.allowsMultiple = options.allowsMultiple
      state.isCollapsible = options.isCollapsible
      state.isDisabled = options.isDisabled
    },
    api: Api.init, slots: Slots())
}
