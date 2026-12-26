// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/kernel.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with a UIHost in place of the DOM.

import CoreGraphics
import Foundation

/// A rendered part and the parts rendered inside it.
@MainActor public struct ComponentNode {
  public let part: AnyPart
  public var ref: PartRef { part.ref }
  public var frame: CGRect
  /// What clips it, in the canvas's points.
  public var clip: CGRect?
  public var z: Int
  public var children: [ComponentNode]
  /// The text drawn in it that is no part itself. A part with no label is named by it, as is what the part labels.
  public var text: String?
  public init(part: AnyPart, frame: CGRect, clip: CGRect? = nil, z: Int = 0, children: [ComponentNode] = [], text: String? = nil) {
    self.part = part
    self.frame = frame
    self.clip = clip
    self.z = z
    self.children = children
    self.text = text
  }
}

/// The parts on screen, nested as they were rendered. One tree answers pointer hits, Tab order and
/// accessibility, so the three can't disagree.
@MainActor public struct ComponentTree {
  public private(set) var roots: [ComponentNode]
  /// Where each part is in `ordered`, and the one around it.
  private var found: [PartRef: (index: Int, parent: PartRef?)] = [:]
  /// Depth first, as rendered.
  public private(set) var ordered: [ComponentNode] = []

  public init(roots: [ComponentNode] = []) { self.init(roots: roots, expecting: 0) }
  /// `expecting` is about how many parts there are, to make room for them at once.
  init(roots: [ComponentNode], expecting count: Int) {
    self.roots = roots
    ordered.reserveCapacity(count)
    found.reserveCapacity(count)
    func visit(_ node: ComponentNode, _ parent: PartRef?) {
      found[node.ref] = (ordered.count, parent)
      ordered.append(node)
      for child in node.children { visit(child, node.ref) }
    }
    for root in roots { visit(root, nil) }
  }

  public subscript(ref: PartRef) -> ComponentNode? { found[ref].map { ordered[$0.index] } }
  public func parent(of ref: PartRef) -> PartRef? { found[ref]?.parent }
  /// The part, then each one around it.
  public func path(from ref: PartRef) -> [PartRef] {
    var path: [PartRef] = []
    var current: PartRef? = ref
    while let next = current, let entry = found[next] {
      path.append(next)
      current = entry.parent
    }
    return path
  }
  public func isInside(_ ref: PartRef, _ ancestor: PartRef) -> Bool { path(from: ref).contains(ancestor) }

  /// The topmost node at a point: the highest `z`, then the last rendered.
  public func hit(_ point: CGPoint, where test: (ComponentNode) -> Bool = { _ in true }) -> ComponentNode? {
    var best: ComponentNode?
    for node in ordered where node.frame.contains(point) && node.clip?.contains(point) ?? true && test(node) {
      if best.map({ node.z >= $0.z }) ?? true { best = node }
    }
    return best
  }
}
