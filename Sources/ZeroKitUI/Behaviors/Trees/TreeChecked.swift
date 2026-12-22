// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/lists/tree-checked.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit.

import CoreGraphics
import Foundation

/// Which nodes a tree's checked value lists, and whether checks cascade.
public enum TreeCheckStrategy: Sendable, Hashable {
  /// The checked leaves. A branch is checked when all its leaves are.
  case leaf
  /// The outermost fully checked nodes, so a checked folder stands for everything in it.
  case trunk
  /// Every fully checked node, branches and leaves.
  case branch
  /// Each node on its own, with no cascading and no mixed state.
  case independent
}

/// Every node that isn't unchecked, for a checked value, from one pass over the tree. A branch in
/// the value stands for every leaf under it, whatever the strategy, so a value from before its
/// children loaded still reads right.
public func treeCheckedStates(
  _ tree: TreeCollection, _ value: [String], strategy: TreeCheckStrategy = .leaf
) -> [String: CheckedState] {
  if strategy == .independent { return Dictionary(value.map { ($0, .on) }, uniquingKeysWith: { first, _ in first }) }
  return states(tree, leaves: checkedLeaves(tree, value))
}

/// The checked value after a node's checkbox is pressed. A branch whose checkable leaves are all
/// checked unchecks them, and any other checks them. Nodes `isCheckable` refuses, like disabled
/// ones, keep their state and shield what's under them.
public func toggleTreeChecked(
  _ tree: TreeCollection, _ value: [String], _ key: String, strategy: TreeCheckStrategy = .leaf,
  isCheckable: (String) -> Bool = { _ in true }
) -> [String] {
  guard isCheckable(key) else { return value }
  if strategy == .independent { return SelectionMath.toggling(key, in: value) }
  var leaves = checkedLeaves(tree, value)
  let depth = tree.ancestors(of: key).count + 1
  let affected = leavesUnder(tree, key).filter { leaf in
    isCheckable(leaf) && tree.ancestors(of: leaf).dropFirst(depth).allSatisfy(isCheckable)
  }
  // Unchecks once every leaf it can change is checked, so a branch with a refused leaf still does.
  if affected.allSatisfy(leaves.contains) { leaves.subtract(affected) } else { leaves.formUnion(affected) }

  let states = states(tree, leaves: leaves)
  return tree.keys.filter { key in
    switch strategy {
    case .leaf: leaves.contains(key)
    case .branch, .independent: states[key] == .on
    case .trunk: states[key] == .on && tree.parent(of: key).map { states[$0] != .on } ?? true
    }
  }
}

/// A node with no known children counts as a leaf, so a branch that hasn't loaded checks like one.
private func leavesUnder(_ tree: TreeCollection, _ key: String) -> [String] {
  tree.children(of: key).isEmpty ? [key] : tree.descendants(of: key).filter { tree.children(of: $0).isEmpty }
}

private func checkedLeaves(_ tree: TreeCollection, _ value: [String]) -> Set<String> {
  Set(value.filter(tree.has).flatMap { leavesUnder(tree, $0) })
}

private func states(_ tree: TreeCollection, leaves: Set<String>) -> [String: CheckedState] {
  var states: [String: CheckedState] = [:]
  func count(_ key: String) -> (total: Int, checked: Int) {
    let children = tree.children(of: key)
    var (total, checked) = (0, 0)
    if children.isEmpty {
      (total, checked) = (1, leaves.contains(key) ? 1 : 0)
    }
    for child in children {
      let below = count(child)
      total += below.total
      checked += below.checked
    }
    if checked > 0 { states[key] = checked == total ? .on : .mixed }
    return (total, checked)
  }
  for root in tree.children(of: nil) { _ = count(root) }
  return states
}
