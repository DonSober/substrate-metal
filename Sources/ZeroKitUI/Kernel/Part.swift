// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/kernel.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with a UIHost in place of the DOM.

import CoreGraphics
import Foundation

/// What a slot's functions receive: the part they run for.
@MainActor public struct SlotContext<State: Equatable, Api, Props> {
  public let ref: PartRef
  public let props: Props
  /// Not public, so that code outside ZeroKitUI changes state through `api`.
  let store: Store<State>
  public let api: Api
  public let host: any UIHost
  public var state: State { store.state }
  public var id: String { ref.instance }
  public var key: String { ref.key }
  /// Names another part of the same instance.
  public func ref(_ slot: String, _ key: String = "") -> PartRef { PartRef(ref.instance, slot, key) }
}

/// One part of a primitive: when it exists, what it means and how it answers input. Never how it
/// looks. Handlers that return `Bool` say whether they took the event; one that isn't taken goes on
/// to the part around it.
@MainActor public struct Slot<State: Equatable, Api, Props> {
  public typealias Context = SlotContext<State, Api, Props>
  public let name: String
  public var role: @MainActor (Context) -> Role?
  /// Whether the part should be rendered now. The adapter skips it, and its content, when false.
  public var present: @MainActor (Context) -> Bool
  public var focus: @MainActor (Context) -> FocusPolicy
  public var semantics: @MainActor (Context) -> Semantics
  /// Activation: a click, Enter or Space on the focused part, or a screen reader's press. Not
  /// called while `semantics.isDisabled`.
  public var press: (@MainActor (Context, InputEvent?) -> Void)?
  /// Runs before Enter and Space become a `press`.
  public var onKey: (@MainActor (Context, KeyPress) -> Bool)?
  /// Taking `.down` captures the pointer: the part then gets every `.move` and the `.up` or
  /// `.cancel`, wherever they land, and no `press`. `.enter` and `.leave` ignore what's returned.
  public var onPointer: (@MainActor (Context, PointerInput) -> Bool)?
  public var onScroll: (@MainActor (Context, ScrollInput) -> Bool)?
  public var onFocus: (@MainActor (Context, FocusInput) -> Void)?
  /// Accessibility actions other than `press`.
  public var onAction: (@MainActor (Context, AccessibilityAction) -> Bool)?
  /// Runs when the part enters the tree, with its frame known, and its cleanup when it leaves.
  public var bind: (@MainActor (Context) -> Cleanup?)?
  /// How the part appears and leaves, when it does more than come and go.
  public var transition: (@MainActor (Context) -> Transition?)?

  public init(
    _ name: String,
    role: @escaping @MainActor (Context) -> Role? = { _ in nil },
    present: @escaping @MainActor (Context) -> Bool = { _ in true },
    focus: @escaping @MainActor (Context) -> FocusPolicy = { _ in .none },
    semantics: @escaping @MainActor (Context) -> Semantics = { _ in Semantics() },
    press: (@MainActor (Context, InputEvent?) -> Void)? = nil,
    onKey: (@MainActor (Context, KeyPress) -> Bool)? = nil,
    onPointer: (@MainActor (Context, PointerInput) -> Bool)? = nil,
    onScroll: (@MainActor (Context, ScrollInput) -> Bool)? = nil,
    onFocus: (@MainActor (Context, FocusInput) -> Void)? = nil,
    onAction: (@MainActor (Context, AccessibilityAction) -> Bool)? = nil,
    bind: (@MainActor (Context) -> Cleanup?)? = nil
  ) {
    self.name = name
    self.role = role
    self.present = present
    self.focus = focus
    self.semantics = semantics
    self.press = press
    self.onKey = onKey
    self.onPointer = onPointer
    self.onScroll = onScroll
    self.onFocus = onFocus
    self.onAction = onAction
    self.bind = bind
  }
}

/// What an adapter needs of a part to render it.
package struct PartReading {
  package var role: Role?
  package var semantics: Semantics
  package var transition: Transition?
  /// Presses, the pointer or focus can come to it.
  package var takesInput: Bool
}

/// One rendered part with its types erased, as adapters and hosts see it.
@MainActor open class AnyPart {
  public let ref: PartRef
  /// Set by the adapter as it renders: where the part is, its place in the tree, and what clips it.
  public var frame: CGRect = .zero
  public var order = 0
  public fileprivate(set) var isBound = false
  /// The host's time when it was last asked for, by which its primitive tells a part still in use from one left behind.
  var asked = 0.0
  init(ref: PartRef) { self.ref = ref }

  public var role: Role? { nil }
  public var isPresent: Bool { true }
  public var focusPolicy: FocusPolicy { .none }
  public var semantics: Semantics { Semantics() }
  public var transition: Transition? { nil }
  public var hasPress: Bool { false }
  public var hasPointer: Bool { false }
  public var hasScroll: Bool { false }
  /// Places the part and reads it, or returns nil if it isn't present. One call, because asking for each
  /// property by itself makes the slot's context again every time.
  package func read(at frame: CGRect) -> PartReading? { nil }
  /// Returns false when the part has no `press` or is disabled.
  @discardableResult public func press(_ event: InputEvent? = nil) -> Bool { false }
  public func key(_ input: KeyPress) -> Bool { false }
  public func pointer(_ input: PointerInput) -> Bool { false }
  public func scroll(_ input: ScrollInput) -> Bool { false }
  public func focusChanged(_ input: FocusInput) {}
  public func action(_ action: AccessibilityAction) -> Bool { false }
  /// The adapter calls these as the part enters and leaves the tree. Repeats do nothing.
  public func bind() {}
  public func unbind() {}
}

@MainActor public final class Part<State: Equatable, Api, Props>: AnyPart {
  public internal(set) var props: Props
  public let api: Api
  let store: Store<State>
  private let slot: Slot<State, Api, Props>
  private unowned let host: any UIHost
  private let left: @MainActor (PartRef) -> Void
  /// Takes what the primitive's bindings have now, before input is answered.
  private let refresh: @MainActor () -> Void
  private var cleanup: Cleanup?

  init(ref: PartRef, slot: Slot<State, Api, Props>, props: Props, api: Api, store: Store<State>, host: any UIHost,
       refresh: @escaping @MainActor () -> Void, left: @escaping @MainActor (PartRef) -> Void) {
    self.slot = slot
    self.props = props
    self.api = api
    self.store = store
    self.host = host
    self.refresh = refresh
    self.left = left
    super.init(ref: ref)
  }

  public var context: SlotContext<State, Api, Props> {
    SlotContext(ref: ref, props: props, store: store, api: api, host: host)
  }
  public var state: State { store.state }
  public override var role: Role? { slot.role(context) }
  public override var isPresent: Bool { slot.present(context) }
  public override var focusPolicy: FocusPolicy { slot.focus(context) }
  public override var semantics: Semantics { slot.semantics(context) }
  public override var transition: Transition? { slot.transition?(context) }
  public override var hasPress: Bool { slot.press != nil }
  public override var hasPointer: Bool { slot.onPointer != nil }
  public override var hasScroll: Bool { slot.onScroll != nil }
  package override func read(at frame: CGRect) -> PartReading? {
    let context = context
    guard slot.present(context) else { return nil }
    self.frame = frame
    return PartReading(
      role: slot.role(context), semantics: slot.semantics(context), transition: slot.transition?(context),
      takesInput: hasPress || hasPointer || slot.focus(context) != .none)
  }

  @discardableResult public override func press(_ event: InputEvent? = nil) -> Bool {
    refresh()
    guard let press = slot.press, !semantics.isDisabled else { return false }
    press(context, event)
    return true
  }
  public override func key(_ input: KeyPress) -> Bool {
    refresh()
    return slot.onKey?(context, input) ?? false
  }
  public override func pointer(_ input: PointerInput) -> Bool {
    refresh()
    return slot.onPointer?(context, input) ?? false
  }
  public override func scroll(_ input: ScrollInput) -> Bool {
    refresh()
    return slot.onScroll?(context, input) ?? false
  }
  public override func focusChanged(_ input: FocusInput) { slot.onFocus?(context, input) }
  public override func action(_ action: AccessibilityAction) -> Bool {
    refresh()
    return action == .press ? press(.accessibility(.press)) : slot.onAction?(context, action) ?? false
  }
  public override func bind() {
    guard !isBound else { return }
    isBound = true
    cleanup = slot.bind?(context)
  }
  public override func unbind() {
    guard isBound else { return }
    isBound = false
    let running = cleanup
    cleanup = nil
    running?()
    left(ref)
  }
}
