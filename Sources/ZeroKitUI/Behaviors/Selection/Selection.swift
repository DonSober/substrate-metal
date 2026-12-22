// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/selection/selection-model.ts and components/listbox/listbox-root-keyboard.ts (press).
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. A selection changed from outside is noticed at the next use, not through a subscription.

import CoreGraphics
import Foundation

/// Selecting items by key, as a listbox, a tree or a grid does: choosing one, toggling, Shift
/// ranges from an anchor, and everything.
///
/// It holds no keys itself. It reads them, and asks for new ones through `set`, so controlled
/// values and canceled changes work:
/// ```
/// let selection = Selection(
///   keys: { context.state.value },
///   set: { context.change(\.value, \.value, to: $0, reason: $1, event: $2) },
///   order: { listbox.visibleKeys }, allowsMultiple: { context.options.isMultiple })
/// ```
/// Every choice without Shift moves the anchor. Keys that change from outside drop it. In single
/// mode `toggle` clears the selected item, and `extend` chooses.
@MainActor public final class Selection {
  private let keys: @MainActor () -> [String]
  private let set: @MainActor ([String], ChangeReason, InputEvent?) -> Bool
  private let order: @MainActor () -> [String]
  private let allowsMultiple: @MainActor () -> Bool
  private let isSelectable: @MainActor (String) -> Bool

  private var anchorPoint: SelectionMath.Anchor?
  /// The keys as this selection last knew them, and the ones it asked for, which a controlled
  /// owner may hand back later. Any others came from outside.
  private var known: Set<String>
  private var requested: Set<String>?

  /// - Parameters:
  ///   - keys: The selected keys now.
  ///   - set: Asks for new ones, and returns false when the change was refused.
  ///   - order: Every key in list order, for ranges and select all.
  ///   - allowsMultiple: Whether more than one can be selected.
  ///   - isSelectable: Whether a key can be chosen or added. Replacing the selection still removes it.
  public init(
    keys: @escaping @MainActor () -> [String],
    set: @escaping @MainActor ([String], ChangeReason, InputEvent?) -> Bool,
    order: @escaping @MainActor () -> [String],
    allowsMultiple: @escaping @MainActor () -> Bool = { false },
    isSelectable: @escaping @MainActor (String) -> Bool = { _ in true }
  ) {
    self.keys = keys
    self.set = set
    self.order = order
    self.allowsMultiple = allowsMultiple
    self.isSelectable = isSelectable
    known = Set(keys())
  }

  public func isSelected(_ key: String) -> Bool { keys().contains(key) }

  /// The key ranges start from.
  public var anchor: String? {
    settle()
    return anchorPoint?.key
  }

  /// Starts the next range at `key` without selecting it, like when an arrow key moves focus but
  /// doesn't select. The range keeps what's selected now. Nil clears it.
  public func setAnchor(_ key: String?) {
    settle()
    anchorPoint = key.map { SelectionMath.Anchor(key: $0, base: keys()) }
  }

  /// Selects only this item, and starts the next range there.
  public func choose(_ key: String, reason: ChangeReason, event: InputEvent? = nil) {
    settle()
    guard isSelectable(key), keys() == [key] || ask([key], reason, event) else { return }
    anchorPoint = SelectionMath.Anchor(key: key, base: [key])
  }

  /// Adds or removes one item, and starts the next range there. In single mode, selects or clears it.
  public func toggle(_ key: String, reason: ChangeReason, event: InputEvent? = nil) {
    guard isSelectable(key) else { return }
    if !allowsMultiple(), keys() != [key] { return choose(key, reason: reason, event: event) }
    let next = SelectionMath.toggling(key, in: keys())
    if ask(next, reason, event) { anchorPoint = SelectionMath.Anchor(key: key, base: next) }
  }

  /// Selects from the anchor to `key`, keeping what was selected when the anchor was set. Without
  /// an anchor the range starts at `from`, like the item focus was on, or at `key` itself.
  /// `additive: false` drops what was selected before.
  public func extend(to key: String, from: String? = nil, additive: Bool = true, reason: ChangeReason, event: InputEvent? = nil) {
    guard allowsMultiple() else { return choose(key, reason: reason, event: event) }
    settle()
    let list = order()
    let start = anchorPoint.flatMap { list.contains($0.key) ? $0 : nil }
      ?? SelectionMath.Anchor(key: from ?? key, base: keys())
    anchorPoint = start
    let next = SelectionMath.range(in: list, from: start, to: key, additive: additive, isSelectable: isSelectable)
    if next != keys() { ask(next, reason, event) }
  }

  /// Selects everything selectable, or nothing once it all is, like Command-A. Only in multiple mode.
  public func toggleAll(reason: ChangeReason, event: InputEvent? = nil) {
    guard allowsMultiple() else { return }
    let next = SelectionMath.togglingAll(order().filter(isSelectable), in: keys())
    if next != keys() { ask(next, reason, event) }
    if next.isEmpty { anchorPoint = nil }
  }

  /// A click or a screen reader's press, with its modifiers. Shift selects a range and Command
  /// toggles. A plain one replaces the selection, or toggles with `togglesPlainPress`. Touch and
  /// screen readers have no modifiers, so theirs always toggles. In single mode, chooses.
  public func press(_ key: String, togglesPlainPress: Bool, event: InputEvent?) {
    guard allowsMultiple() else { return choose(key, reason: .itemPress, event: event) }
    guard case .pointer(let input) = event, input.kind != .touch else { return toggle(key, reason: .itemPress, event: event) }
    let adds = togglesPlainPress || input.modifiers.contains(.command)
    if input.modifiers.contains(.shift) {
      extend(to: key, additive: adds, reason: .itemPress, event: event)
    } else if adds {
      toggle(key, reason: .itemPress, event: event)
    } else {
      choose(key, reason: .itemPress, event: event)
    }
  }

  @discardableResult private func ask(_ next: [String], _ reason: ChangeReason, _ event: InputEvent?) -> Bool {
    settle()
    requested = Set(next)
    let done = set(next, reason, event)
    if !done { requested = nil }
    settle()
    return done
  }

  /// Drops the anchor when the keys changed to ones this selection didn't ask for.
  private func settle() {
    let now = Set(keys())
    if now == known { return }
    if now != requested { anchorPoint = nil }
    known = now
    requested = nil
  }
}
