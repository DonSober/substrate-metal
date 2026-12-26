// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/kernel.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with a UIHost in place of the DOM.

import CoreGraphics
import Foundation

/// What a primitive's `api` is built from.
@MainActor public final class PrimitiveContext<Options, State: Equatable> {
  public let id: String
  public let store: Store<State>
  public unowned let host: any UIHost
  public fileprivate(set) var options: Options
  fileprivate var parts: [PartRef: AnyPart] = [:]
  fileprivate var destroys: [Cleanup] = []
  fileprivate var optionListeners: [@MainActor (Options) -> Void] = []
  private var asked: [AnyKeyPath: Int] = [:]
  private var changing: [AnyKeyPath: Any] = [:]
  /// A controlled value a change asked for that the owner hasn't answered, so the next command in the
  /// same turn builds on it.
  private var requested: [AnyKeyPath: Any] = [:]
  private var stopForgetting: Cleanup?
  /// Whether any option is a binding, and how to take a new look at them.
  fileprivate var isLive = false
  fileprivate var lookAgain: (@MainActor () -> Void)?
  /// The `boundReading` the bindings were last read in.
  private var lastReading: Int?
  private var forgetsAt = 64
  var partCount: Int { parts.count }

  /// Drops the parts that never bound and weren't asked for this time round. A part is otherwise forgotten when it
  /// unbinds, and one that's asked for while it isn't present, like the check of a row that isn't selected, never
  /// binds: a list whose rows come and go would keep one for every row it has ever had. Looked through only when
  /// the parts have doubled since the last time, so asking for a part costs the same as before.
  fileprivate func forgetLeftBehind(asOf now: Double) {
    guard parts.count > forgetsAt else { return }
    parts = parts.filter { $0.value.isBound || $0.value.asked == now }
    forgetsAt = max(64, parts.count * 2)
  }

  init(id: String, options: Options, store: Store<State>, host: any UIHost) {
    self.id = id
    self.options = options
    self.store = store
    self.host = host
  }

  public var state: State { store.state }

  /// The value a command should build on: what's on screen, or what a change just asked a controlled
  /// owner for. Never draw this, since the owner may still refuse it.
  public func latest<Value: Equatable>(_ key: KeyPath<State, Value>) -> Value {
    requested[key].flatMap { $0 as? Value } ?? store.state[keyPath: key]
  }

  /// Takes the values bindings have now. Does nothing without one. During a render it reads them once for each
  /// `boundReading`: an owner's getter that builds its value, like one that maps its model, costs that much each time.
  func refresh() {
    guard isLive else { return }
    if let reading = host.boundReading {
      guard reading != lastReading else { return }
      lastReading = reading
    }
    lookAgain?()
  }

  /// The owner answered.
  fileprivate func answered() {
    requested = [:]
    stopForgetting?()
    stopForgetting = nil
  }

  public func ref(_ slot: String, _ key: String = "") -> PartRef { PartRef(id, slot, key) }
  /// Runs after new options are in place and synced.
  public func onOptions(_ body: @escaping @MainActor (Options) -> Void) { optionListeners.append(body) }
  public func onDestroy(_ body: @escaping Cleanup) { destroys.append(body) }

  /// The bound parts of a slot, in the order they're rendered.
  public func elements(_ slot: String) -> [AnyPart] {
    parts.values.filter { $0.ref.slot == slot && $0.isBound }.sorted { $0.order < $1.order }
  }
  /// The bound part with `key`, or the first bound one.
  public func element(_ slot: String, _ key: String? = nil) -> AnyPart? {
    guard let key else { return elements(slot).first }
    return parts[ref(slot, key)].flatMap { $0.isBound ? $0 : nil }
  }
  /// The props a part last rendered with.
  public func props<Props>(_ slot: String, _ key: String = "", as type: Props.Type = Props.self) -> Props? {
    (parts[ref(slot, key)] as? any HasProps)?.anyProps as? Props
  }

  /// Asks to change a value: calls its `onChange`, then writes state unless the change was canceled,
  /// the value is controlled, or the callback asked for another. Returns false when nothing changed
  /// or the change was canceled.
  @discardableResult public func change<Value: Equatable>(
    _ key: WritableKeyPath<State, Value>, _ control: KeyPath<Options, Control<Value>>, to value: Value,
    reason: ChangeReason, event: InputEvent? = nil, source: ChangeSource? = nil
  ) -> Bool {
    // Unwrapped before the cast: `as? Value` turns a missing entry into nil when Value is optional.
    if let current = changing[key], current as? Value == value { return false }
    let ask = (asked[key] ?? 0) + 1
    asked[key] = ask
    guard latest(key) != value else { return false }
    let details = ChangeDetails(reason: reason, event: event, source: source)
    let isControlled = options[keyPath: control].isControlled
    let before = options[keyPath: control].value
    let outer = changing[key]
    changing[key] = value
    defer { changing[key] = outer }
    let wasTold = options[keyPath: control].onChange != nil
    options[keyPath: control].onChange?(value, details)
    if !details.isCanceled, asked[key] == ask {
      if !isControlled {
        store.update { $0[keyPath: key] = value }
      } else if options[keyPath: control].value == before {
        // The owner hasn't taken it yet. Until it answers, or the next step, build on it.
        requested[key] = value
        if stopForgetting == nil { stopForgetting = host.after(0) { [weak self] in self?.answered() } }
      }
    }
    // The owner was told, so its values may be new, for this control and for any other bound to them.
    if wasTold { host.boundValuesChanged() }
    refresh()
    return !details.isCanceled
  }

  /// Reports the final value of an interaction that changed it in steps.
  public func commit<Value: Equatable>(
    _ control: KeyPath<Options, Control<Value>>, _ value: Value, reason: ChangeReason, event: InputEvent? = nil,
    source: ChangeSource? = nil
  ) {
    guard let onCommit = options[keyPath: control].onCommit else { return }
    onCommit(value, ChangeDetails(reason: reason, event: event, source: source))
    host.boundValuesChanged()
  }
}

@MainActor protocol HasProps { var anyProps: Any { get } }
extension Part: HasProps { var anyProps: Any { props } }

/// A component's behavior without its looks: its state, an api that changes it, and its named parts.
/// `Slots` is a struct with one `Slot` per part, so a part is named by key path and its props typed.
@MainActor public struct Primitive<Options, State: Equatable, Api, Slots> {
  public let name: String
  public let slots: Slots
  let state: @MainActor (Options) -> State
  let sync: @MainActor (Options, inout State) -> Void
  let api: @MainActor (PrimitiveContext<Options, State>) -> Api

  /// An instance keeps the host unowned: the host outlives what it shows.
  public func make(id: String, host: any UIHost, options: Options) -> PrimitiveInstance<Options, State, Api, Slots> {
    PrimitiveInstance(id: id, primitive: self, host: host, options: options)
  }
}

/// Defines a component once, for any renderer.
///
/// - Parameters:
///   - state: The starting state, from the first options.
///   - sync: Writes options that state mirrors, like a controlled value or `isDisabled`. Runs at the
///     start and whenever options change.
///   - api: Runs once per instance. Its result is what slots and callers use to change things.
///   - slots: The parts.
@MainActor public func definePrimitive<Options, State: Equatable, Api, Slots>(
  name: String,
  state: @escaping @MainActor (Options) -> State,
  sync: @escaping @MainActor (Options, inout State) -> Void = { _, _ in },
  api: @escaping @MainActor (PrimitiveContext<Options, State>) -> Api,
  slots: Slots
) -> Primitive<Options, State, Api, Slots> {
  Primitive(name: name, slots: slots, state: state, sync: sync, api: api)
}

@MainActor public final class PrimitiveInstance<Options, State: Equatable, Api, Slots> {
  public let id: String
  public let primitive: Primitive<Options, State, Api, Slots>
  private let boundApi: Api
  let context: PrimitiveContext<Options, State>
  private var isDestroyed = false

  init(id: String, primitive: Primitive<Options, State, Api, Slots>, host: any UIHost, options: Options) {
    LiveControls.wereRead = false
    var state = primitive.state(options)
    primitive.sync(options, &state)
    let isLive = LiveControls.wereRead
    self.id = id
    self.primitive = primitive
    context = PrimitiveContext(id: id, options: options, store: Store(state), host: host)
    context.isLive = isLive
    boundApi = primitive.api(context)
    context.lookAgain = { [weak context] in
      guard let context else { return }
      var next = context.state
      primitive.sync(context.options, &next)
      guard next != context.state else { return }
      context.answered()
      context.store.update { $0 = next }
      for listener in context.optionListeners { listener(context.options) }
    }
    context.destroys.append(context.store.subscribe { [weak host] _, _ in host?.invalidate() })
  }

  public var api: Api {
    context.refresh()
    return boundApi
  }
  public var state: State {
    context.refresh()
    return context.store.state
  }
  public var options: Options { context.options }
  public func subscribe(_ body: @escaping @MainActor (State, State) -> Void) -> Cleanup { context.store.subscribe(body) }

  public func setOptions(_ options: Options) {
    context.options = options
    context.answered()
    // Read as soon as these options are synced: the store's listeners run next, and one that syncs another
    // primitive leaves that one's answer in the flag.
    var isLive = false
    context.store.update {
      LiveControls.wereRead = false
      primitive.sync(options, &$0)
      isLive = LiveControls.wereRead
    }
    context.isLive = isLive
    for listener in context.optionListeners { listener(options) }
  }

  /// The part of a slot, made the first time it's asked for, with its newest props. Call it each
  /// time the part is rendered. `key` tells parts of one slot apart.
  @discardableResult public func part<Props>(
    _ slot: KeyPath<Slots, Slot<State, Api, Props>>, _ key: String = "", _ props: Props
  ) -> Part<State, Api, Props> {
    let definition = primitive.slots[keyPath: slot]
    let ref = PartRef(id, definition.name, key)
    context.refresh()
    let now = context.host.now
    if let found = context.parts[ref] as? Part<State, Api, Props> {
      found.props = props
      found.asked = now
      return found
    }
    let part = Part(ref: ref, slot: definition, props: props, api: boundApi, store: context.store, host: context.host,
                    refresh: { [weak context] in context?.refresh() }) {
      [weak context] in context?.parts[$0] = nil
    }
    part.asked = now
    context.parts[ref] = part
    context.forgetLeftBehind(asOf: now)
    return part
  }
  @discardableResult public func part(
    _ slot: KeyPath<Slots, Slot<State, Api, Void>>, _ key: String = ""
  ) -> Part<State, Api, Void> { part(slot, key, ()) }

  /// The instance left for good. Unbinds its parts, then stops what its api started.
  public func destroy() {
    guard !isDestroyed else { return }
    isDestroyed = true
    for part in context.parts.values.sorted(by: { $0.order < $1.order }) { part.unbind() }
    context.parts = [:]
    let running = context.destroys
    context.destroys = []
    for body in running { body() }
  }
}
