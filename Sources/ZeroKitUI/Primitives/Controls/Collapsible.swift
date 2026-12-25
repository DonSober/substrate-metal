// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/collapsible/collapsible.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. The adapter says when a closing panel has finished animating.

public struct CollapsibleOptions {
  public var isOpen: Control<Bool>
  /// The panel stays on screen as it closes, until `api.panelSettled()`. Without it, or with reduced
  /// motion, it leaves at once.
  public var animates = false
  /// Stops the trigger, which stays focusable. `api` still opens and closes it.
  public var isDisabled = false
  /// Names the trigger, for one that shows only an icon.
  public var label: String?
  /// Runs once the panel has finished opening or closing.
  public var onSettled: (@MainActor (Bool) -> Void)?
  public init(_ isOpen: Control<Bool> = Control(initial: false), _ configure: (inout CollapsibleOptions) -> Void = { _ in }) {
    self.isOpen = isOpen
    configure(&self)
  }
}

public struct CollapsibleState: Equatable {
  public var isOpen: Bool
  /// Closed, and still animating out.
  public fileprivate(set) var isClosing = false
  public fileprivate(set) var isDisabled = false
}

@MainActor public final class CollapsibleApi {
  private let context: PrimitiveContext<CollapsibleOptions, CollapsibleState>
  private var isSettling = false

  init(_ context: PrimitiveContext<CollapsibleOptions, CollapsibleState>) {
    self.context = context
    context.onDestroy(context.store.subscribe { [weak self] old, new in
      if old.isOpen != new.isOpen { self?.openChanged(new.isOpen) }
    })
  }

  public var isOpen: Bool { context.state.isOpen }
  var label: String? { context.options.label }
  @discardableResult public func setOpen(_ isOpen: Bool, reason: ChangeReason = .imperative,
                                         event: InputEvent? = nil) -> Bool {
    context.change(\.isOpen, \.isOpen, to: isOpen, reason: reason, event: event)
  }
  @discardableResult public func toggle(reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    setOpen(!context.latest(\.isOpen), reason: reason, event: event)
  }

  private func openChanged(_ isOpen: Bool) {
    isSettling = true
    // Closing needs a panel on screen to animate. Opening brings one.
    let animates = context.options.animates && !context.host.reducesMotion && (isOpen || context.element("panel") != nil)
    context.store.update { $0.isClosing = animates && !isOpen }
    if !animates { panelSettled() }
  }

  /// The panel finished opening or closing.
  public func panelSettled() {
    guard isSettling else { return }
    isSettling = false
    context.store.update { $0.isClosing = false }
    context.options.onSettled?(isOpen)
  }
}

public struct CollapsiblePanelProps {
  /// Keeps the panel, hidden, while closed, so what's in it keeps its state.
  public var staysMounted: Bool
  public init(staysMounted: Bool = false) { self.staysMounted = staysMounted }
}

@MainActor public struct CollapsibleSlots {
  public let root = Slot<CollapsibleState, CollapsibleApi, Void>("root")
  public let trigger = Slot<CollapsibleState, CollapsibleApi, Void>(
    "trigger", role: { _ in .button }, focus: { _ in .tabStop },
    semantics: { part in
      Semantics {
        $0.label = part.api.label
        $0.isExpanded = part.state.isOpen
        $0.isDisabled = part.state.isDisabled
        $0.controls = part.shown("panel")
      }
    },
    press: { part, event in part.api.toggle(reason: .triggerPress, event: event) })
  public let panel = Slot<CollapsibleState, CollapsibleApi, CollapsiblePanelProps>(
    "panel", present: { $0.state.isOpen || $0.state.isClosing || $0.props.staysMounted },
    semantics: { part in Semantics { $0.isHidden = !part.state.isOpen } })
}

@MainActor public let collapsible = definePrimitive(
  name: "collapsible",
  state: { CollapsibleState(isOpen: $0.isOpen.start) },
  sync: { (options: CollapsibleOptions, state: inout CollapsibleState) in
    options.isOpen.sync(&state.isOpen)
    state.isDisabled = options.isDisabled
  },
  api: CollapsibleApi.init, slots: CollapsibleSlots())
