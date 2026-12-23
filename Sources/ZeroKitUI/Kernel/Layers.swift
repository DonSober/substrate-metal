// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/kernel.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with a UIHost in place of the DOM.

import CoreGraphics
import Foundation

/// The open popups, bottom to top. The host asks it about Escape and presses before parts hear them.
@MainActor public final class LayerStack {
  public struct Layer {
    public var content: PartRef
    /// Parts outside the content that count as inside it, like its trigger.
    public var branches: [PartRef]
    /// Keeps focus, input and accessibility inside.
    public var isModal: Bool
    /// Return true when the event is used up. Escape goes to the topmost layer that takes it.
    public var onEscape: @MainActor (InputEvent) -> Bool
    /// A press outside this layer and every one above it. Return true to keep the press from
    /// reaching what's under it.
    public var onOutsidePress: @MainActor (InputEvent) -> Bool
    public init(content: PartRef, branches: [PartRef] = [], isModal: Bool = false,
                onEscape: @escaping @MainActor (InputEvent) -> Bool = { _ in false },
                onOutsidePress: @escaping @MainActor (InputEvent) -> Bool = { _ in false }) {
      self.content = content
      self.branches = branches
      self.isModal = isModal
      self.onEscape = onEscape
      self.onOutsidePress = onOutsidePress
    }
  }

  public private(set) var layers: [Layer] = []
  /// Parts that stay usable whatever is open, like a region of toasts.
  public var persistent: [PartRef] = []
  public init() {}

  public func push(_ layer: Layer) -> Cleanup {
    remove(layer.content)
    layers.append(layer)
    return { [weak self] in self?.remove(layer.content) }
  }
  private func remove(_ content: PartRef) { layers.removeAll { $0.content == content } }

  /// The topmost modal layer's content. Nothing under it takes focus, input or VoiceOver.
  public var modal: PartRef? { layers.last(where: \.isModal)?.content }

  /// While a modal layer is open, what can be used: its content and that of every layer above it,
  /// like a select's list opened from a dialog, and the persistent parts. Nil when everything can.
  public var scope: [PartRef]? {
    layers.lastIndex(where: \.isModal).map { layers[$0...].map(\.content) + persistent }
  }

  public func escape(_ event: InputEvent) -> Bool {
    for layer in layers.reversed() where layer.onEscape(event) { return true }
    return false
  }

  /// Tells the layers a press at `target` is outside of, from the top down to the first it's in.
  public func press(_ event: InputEvent, target: PartRef?, host: any UIHost) -> Bool {
    var taken = false
    for layer in layers.reversed() {
      if let target, ([layer.content] + layer.branches).contains(where: { host.isInside(target, $0) }) { break }
      if layer.onOutsidePress(event) { taken = true }
      if layer.isModal { return true }
    }
    return taken
  }
}
