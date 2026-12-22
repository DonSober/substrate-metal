// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/lists/tree-collection.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. A tree's visible keys aren't kept between calls; callers keep them.

import CoreGraphics
import Foundation

/// One node of a tree, as `TreeCollection` reads it.
public struct TreeNode: Hashable, Sendable {
  /// Unique in the tree.
  public var key: String
  /// The node it's nested in, or nil at the top.
  public var parent: String?
  /// Whether it has children, or can load them, even while none are known.
  public var isBranch: Bool
  public init(_ key: String, parent: String? = nil, isBranch: Bool = false) {
    self.key = key
    self.parent = parent
    self.isBranch = isBranch
  }
}

/// A tree's shape as plain data: each node's parent, children, level and place, and which nodes
/// show for a set of expanded branches.
public struct TreeCollection: Sendable {
  private struct Entry {
    var parent: String?
    var children: [String] = []
    var isBranch: Bool
    var place = 0
  }
  private var nodes: [String: Entry] = [:]
  private var roots: [String] = []

  /// Siblings in order. A node whose parent isn't listed sits at the top, and one listed twice
  /// counts once.
  public init(_ list: [TreeNode]) {
    var order: [String] = []
    for node in list where nodes[node.key] == nil {
      nodes[node.key] = Entry(parent: node.parent, isBranch: node.isBranch)
      order.append(node.key)
    }
    for key in order {
      if let parent = nodes[key]?.parent, nodes[parent] != nil {
        nodes[parent]?.children.append(key)
        let place = nodes[parent]?.children.count ?? 0
        nodes[key]?.place = place
      } else {
        roots.append(key)
        nodes[key]?.parent = nil
        nodes[key]?.place = roots.count
      }
    }
  }
  public init(_ items: [TreeItem]) { self.init(treeDataNodes(items)) }

  public var count: Int { nodes.count }
  public func has(_ key: String) -> Bool { nodes[key] != nil }
  public func parent(of key: String) -> String? { nodes[key]?.parent }
  /// A node's children in order, or the top nodes for nil.
  public func children(of key: String?) -> [String] { key.map { nodes[$0]?.children ?? [] } ?? roots }
  /// Whether it has children, or was listed as a branch.
  public func isBranch(_ key: String) -> Bool { nodes[key].map { $0.isBranch || !$0.children.isEmpty } ?? false }
  /// Its depth, 1 at the top.
  public func level(of key: String) -> Int { ancestors(of: key).count + 1 }
  /// Its place among its siblings, from 1, and how many there are. Zeros for an unknown key.
  public func position(of key: String) -> (index: Int, count: Int) {
    nodes[key].map { ($0.place, children(of: $0.parent).count) } ?? (0, 0)
  }

  /// The nodes around it, outermost first.
  public func ancestors(of key: String) -> [String] {
    var found: [String] = []
    var next = parent(of: key)
    while let up = next {
      found.append(up)
      next = parent(of: up)
    }
    return found.reversed()
  }
  /// Every node under it, in order.
  public func descendants(of key: String) -> [String] { walk(key) { _ in true } }
  /// Every node in order, parents before their children.
  public var keys: [String] { walk(nil) { _ in true } }
  /// The nodes that show when only the branches in `expanded` are open, in order.
  public func visible(expanded: Set<String>) -> [String] { walk(nil, into: expanded.contains) }

  private func walk(_ key: String?, into isEntered: (String) -> Bool) -> [String] {
    var found: [String] = []
    func visit(_ key: String?) {
      for child in children(of: key) {
        found.append(child)
        if isEntered(child) { visit(child) }
      }
    }
    visit(key)
    return found
  }
}

/// A node of tree data.
public struct TreeItem: Hashable, Sendable, Identifiable {
  /// Unique in the tree.
  public var key: String
  /// What it shows, and what typing matches.
  public var label: String
  /// Nil for a leaf. Empty for a branch with no children, or one whose children load as it opens.
  public var children: [TreeItem]?
  /// Can't be selected, checked, expanded or run. It can still take focus.
  public var isDisabled: Bool
  public var id: String { key }
  public init(_ key: String, label: String? = nil, children: [TreeItem]? = nil, isDisabled: Bool = false) {
    self.key = key
    self.label = label ?? key
    self.children = children
    self.isDisabled = isDisabled
  }
}

/// Tree data as nodes, parents before children.
public func treeDataNodes(_ items: [TreeItem]) -> [TreeNode] {
  var nodes: [TreeNode] = []
  func add(_ items: [TreeItem], _ parent: String?) {
    for item in items {
      nodes.append(TreeNode(item.key, parent: parent, isBranch: item.children != nil))
      add(item.children ?? [], item.key)
    }
  }
  add(items, nil)
  return nodes
}

/// Tree data from file paths, like `["src/index.ts", "README.md"]`. Each folder becomes a branch
/// whose key is its path. A path ending in "/" is an empty folder. Folders come first, then files,
/// each in the order given.
public func treeFromPaths(_ paths: [String]) -> [TreeItem] {
  var children: [String: [TreeItem]] = ["": []]
  var isListed: Set<String> = []
  for path in paths {
    var segments = path.components(separatedBy: "/")
    let isFolder = segments.last == ""
    if isFolder { segments.removeLast() }
    var parent = ""
    for (index, segment) in segments.enumerated() {
      let key = parent.isEmpty ? segment : "\(parent)/\(segment)"
      if index < segments.count - 1 || isFolder {
        if children[key] == nil {
          children[key] = []
          isListed.insert(key)
          children[parent]?.append(TreeItem(key, label: segment, children: []))
        }
      } else if isListed.insert(key).inserted {
        children[parent]?.append(TreeItem(key, label: segment))
      }
      parent = key
    }
  }
  func build(_ parent: String) -> [TreeItem] {
    let items = children[parent] ?? []
    let folders = items.filter { $0.children != nil }.map { TreeItem($0.key, label: $0.label, children: build($0.key)) }
    return folders + items.filter { $0.children == nil }
  }
  return build("")
}

/// One row of a tree that shows, with what a flat list needs to place it.
public struct TreeRow: Hashable, Sendable, Identifiable {
  public var item: TreeItem
  public var parent: String?
  /// Its depth, 1 at the top.
  public var level: Int
  /// Its place among the rows that show, from 0.
  public var index: Int
  public var id: String { item.key }
}

/// The rows that show when the branches in `expanded` are open, in order, for a flat or
/// virtualized list.
public func visibleTreeRows(_ items: [TreeItem], expanded: Set<String>) -> [TreeRow] {
  var rows: [TreeRow] = []
  func add(_ items: [TreeItem], _ parent: String?, _ level: Int) {
    for item in items {
      rows.append(TreeRow(item: item, parent: parent, level: level, index: rows.count))
      if expanded.contains(item.key) { add(item.children ?? [], item.key, level + 1) }
    }
  }
  add(items, nil, 1)
  return rows
}
