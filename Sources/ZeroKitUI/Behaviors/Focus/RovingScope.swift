// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/focus/roving-scope.ts and components/toolbar/toolbar-fields.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. A scope is
// handed over as a value, and members are ordered as they are rendered.

import Foundation

/// A roving group whose items come from several primitives, like a toolbar with buttons, a toggle
/// group and a text field in it. Each part joins from its `bind` and asks the scope for its focus
/// policy, so the whole has one Tab stop.
@MainActor public struct RovingScope {
  /// How a part takes part.
  public struct Member {
    /// Can't be activated. Enabled members take the stop first.
    public var isDisabled: @MainActor () -> Bool
    /// Whether it can take focus at all.
    public var isFocusable: @MainActor () -> Bool
    /// A text field's caret, which decides the arrows it keeps.
    public var caret: (@MainActor () -> FieldCaret?)?
    /// Runs when an arrow moves focus in, forward or back, so a field can put its caret at the
    /// end the move pointed to.
    public var onEnter: (@MainActor (_ isForward: Bool) -> Void)?
    public init(
      isDisabled: @escaping @MainActor () -> Bool = { false }, isFocusable: @escaping @MainActor () -> Bool = { true },
      caret: (@MainActor () -> FieldCaret?)? = nil, onEnter: (@MainActor (_ isForward: Bool) -> Void)? = nil
    ) {
      self.isDisabled = isDisabled
      self.isFocusable = isFocusable
      self.caret = caret
      self.onEnter = onEnter
    }
  }

  private let members: Members
  private let isGroupDisabled: Bool

  public init(
    host: any UIHost, arrows: @escaping @MainActor () -> RovingStep.Arrows = { .horizontal },
    loops: @escaping @MainActor () -> Bool = { true }, isDisabled: @escaping @MainActor () -> Bool = { false }
  ) {
    members = Members(host: host, arrows: arrows, loops: loops, isDisabled: isDisabled)
    isGroupDisabled = false
  }
  private init(members: Members, isGroupDisabled: Bool) {
    self.members = members
    self.isGroupDisabled = isGroupDisabled
  }

  /// The scope for what's in one group of it, which may be disabled on its own.
  public func inGroup(isDisabled: Bool) -> RovingScope {
    RovingScope(members: members, isGroupDisabled: isGroupDisabled || isDisabled)
  }
  /// Whether everything in it is disabled. Members stay focusable, so they can be found.
  public var isDisabled: Bool { isGroupDisabled || members.isDisabled() }
  /// The part that holds the Tab stop.
  public var stop: PartRef? { members.roving.stop.flatMap { members.refs[$0] } }

  /// Joins a part. Call it from the slot's `bind` and return its cleanup.
  public func join(_ ref: PartRef, _ member: Member) -> Cleanup { members.join(ref, member) }
  public func policy(_ ref: PartRef) -> FocusPolicy { members.roving.policy(ref.description) }
  public func focusChanged(_ ref: PartRef, _ input: FocusInput) { members.roving.focusChanged(ref.description, input) }
  /// Moves focus for a key pressed on a member, and returns whether it was the scope's.
  public func key(_ input: KeyPress, on ref: PartRef) -> Bool { members.key(input, on: ref) }
  public func focus() { members.roving.focus() }

  @MainActor private final class Members {
    unowned let host: any UIHost
    let isDisabled: @MainActor () -> Bool
    private let arrows: @MainActor () -> RovingStep.Arrows
    private let loops: @MainActor () -> Bool
    private var joined: [String: Member] = [:]
    private(set) var refs: [String: PartRef] = [:]
    private(set) lazy var roving = RovingFocus(
      host: host, items: { [unowned self] in items }, ref: { [unowned self] in refs[$0] ?? PartRef("", $0) },
      arrows: arrows, loops: loops)

    init(host: any UIHost, arrows: @escaping @MainActor () -> RovingStep.Arrows, loops: @escaping @MainActor () -> Bool,
         isDisabled: @escaping @MainActor () -> Bool) {
      self.host = host
      self.arrows = arrows
      self.loops = loops
      self.isDisabled = isDisabled
    }

    private var items: [RovingItem] {
      joined.map { key, member in
        (order: refs[key].flatMap(host.part)?.order ?? .max,
         item: RovingItem(key, isDisabled: member.isDisabled(), isFocusable: member.isFocusable()))
      }
      .sorted { ($0.order, $0.item.key) < ($1.order, $1.item.key) }
      .map(\.item)
    }

    func join(_ ref: PartRef, _ member: Member) -> Cleanup {
      let key = ref.description
      joined[key] = member
      refs[key] = ref
      let leave = roving.bind(key)
      return { [weak self] in
        leave()
        self?.joined[key] = nil
        self?.refs[key] = nil
      }
    }

    func key(_ input: KeyPress, on ref: PartRef) -> Bool {
      let key = ref.description
      guard !input.modifiers.contains(.shift) else { return false }
      if let caret = joined[key]?.caret?(), caret.keeps(input.key, direction: host.layoutDirection) { return false }
      guard let move = roving.key(input, on: key) else { return false }
      if move.didMove, let step = RovingStep.of(input.key, arrows: arrows(), direction: host.layoutDirection) {
        joined[move.to]?.onEnter?(step.isForward)
      }
      return true
    }
  }
}
