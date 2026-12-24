import Foundation

/// A small non-interactive label, like a status or count. Its look is up to the adapter.
public struct BadgeOptions {
  public var label: String
  public init(_ label: String) { self.label = label }
}

public struct BadgeState: Equatable {
  public var label: String
}

@MainActor public struct BadgeSlots {
  public let root = Slot<BadgeState, Void, Void>(
    "root", role: { _ in .text },
    semantics: { part in Semantics { $0.label = part.state.label } })
}

@MainActor public let badge = definePrimitive(
  name: "badge",
  state: { (options: BadgeOptions) in BadgeState(label: options.label) },
  sync: { (options: BadgeOptions, state: inout BadgeState) in state.label = options.label },
  api: { _ in () }, slots: BadgeSlots())
