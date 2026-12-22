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
  public init(part: AnyPart, frame: CGRect, clip: CGRect? = nil, z: Int = 0, children: [ComponentNode] = []) {
    self.part = part
    self.frame = frame
    self.clip = clip
    self.z = z
    self.children = children
  }
}

/// The parts on screen, nested as they were rendered. One tree answers pointer hits, Tab order and
/// accessibility, so the three can't disagree.
@MainActor public struct ComponentTree {
  public private(set) var roots: [ComponentNode]
  private var parents: [PartRef: PartRef] = [:]
  private var found: [PartRef: ComponentNode] = [:]
  /// Depth first, as rendered.
  public private(set) var ordered: [ComponentNode] = []

  public init(roots: [ComponentNode] = []) {
    self.roots = roots
    func visit(_ node: ComponentNode, _ parent: PartRef?) {
      ordered.append(node)
      found[node.ref] = node
      parents[node.ref] = parent
      for child in node.children { visit(child, node.ref) }
    }
    for root in roots { visit(root, nil) }
  }

  public subscript(ref: PartRef) -> ComponentNode? { found[ref] }
  public func parent(of ref: PartRef) -> PartRef? { parents[ref] }
  /// The part, then each one around it.
  public func path(from ref: PartRef) -> [PartRef] {
    var path: [PartRef] = []
    var current: PartRef? = found[ref] == nil ? nil : ref
    while let next = current {
      path.append(next)
      current = parents[next]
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
