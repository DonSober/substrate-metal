// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/tree/tree.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Rows render flat, so there is no group part; forms, links and find in page are left out.

import CoreGraphics
import Foundation

/// How many items can be selected. Checkboxes are apart from it, with `isCheckable`.
public enum TreeSelectionMode: Sendable, Hashable { case none, single, multiple }

/// What `TreeOptions.announcement` puts into words.
public enum TreeAnnouncement: Sendable, Hashable {
  case expanded, collapsed, loading, loadFailed
}

public struct TreeOptions {
  /// The whole tree. Keep the array rather than building it on each render, since it's compared to
  /// know what changed. `treeFromPaths` makes one from file paths.
  public var items: [TreeItem]
  public var mode = TreeSelectionMode.single
  /// The selected keys. At most one in `.single` mode.
  public var selection: Control<[String]>
  /// With one item selectable, whether moving focus with the keyboard selects.
  public var activation = ListActivation.manual
  /// The open branches.
  public var expanded: Control<[String]>
  /// Whether pressing a branch's row opens or closes it. Its indicator always does.
  public var expandsOnPress = true
  /// Gives every item a checkbox, which Space presses. Checking a branch checks what's in it.
  public var isCheckable = false
  /// The checked keys, as `checkStrategy` reports them.
  public var checked: Control<[String]>
  public var checkStrategy = TreeCheckStrategy.leaf
  /// Runs when an item is pressed, or Enter is pressed on it, apart from selecting it.
  public var onAction: (@MainActor (String, InputEvent?) -> Void)?
  /// Items whose action is still running. They read as busy and ignore presses.
  public var pending: Set<String> = []
  /// Loads a branch's children the first time it opens with none. Put them in `items` before it
  /// returns; the branch opens then. One that throws is marked failed and tries again next time.
  /// Opening it again while it loads cancels the task.
  public var loadChildren: (@MainActor (String) async throws -> Void)?
  /// The current page's item. It takes the tab stop first, and what's around it opens.
  public var current: String?
  public var isDisabled = false
  /// Whether disabled items take focus, so VoiceOver still finds them.
  public var focusesDisabled = true
  public var label: String?
  public var labelledBy: PartRef?
  /// Runs when a key or code moves focus to an item, with its row, so a virtualized list can
  /// scroll to it. It takes focus once it renders.
  public var onHighlight: (@MainActor (String, Listbox.HighlightDetails) -> Void)?
  /// What VoiceOver says, given the branch's label. Nil says nothing.
  public var announcement: @MainActor (TreeAnnouncement, _ label: String) -> String? = { change, label in
    switch change {
    case .expanded: "Expanded"
    case .collapsed: "Collapsed"
    case .loading: "Loading"
    case .loadFailed: "Couldn't load \(label)."
    }
  }
  public init(
    items: [TreeItem], selection: Control<[String]> = Control(initial: []),
    expanded: Control<[String]> = Control(initial: []), checked: Control<[String]> = Control(initial: [])
  ) {
    self.items = items
    self.selection = selection
    self.expanded = expanded
    self.checked = checked
  }
}

public struct TreeState: Equatable {
  public var selected: [String]
  public var expanded: [String]
  public var checked: [String]
  /// The item focused last, which keeps the tab stop.
  public var active: String?
  /// Branches loading their children, and those whose last load failed.
  public var loading: Set<String> = []
  public var failed: Set<String> = []
}

/// What an item's parts draw from.
public struct TreeItemState: Equatable, Sendable {
  public var level: Int
  public var isBranch: Bool
  public var isExpanded: Bool
  public var isSelected: Bool
  public var checked: CheckedState
  public var isDisabled: Bool
  public var isCurrent: Bool
  public var isLoading: Bool
  public var hasFailed: Bool
  public var isPending: Bool
}

@MainActor public struct TreeSlots {
  public typealias Part = Slot<TreeState, TreeApi, Void>

  /// The tree. Render a flat `item` inside it for each of `api.rows`, or those in view.
  public let root = Part(
    "root", role: { _ in .tree },
    // Holds focus while the focused row is scrolled out of a virtualized tree.
    focus: { _ in .programmatic },
    semantics: { part in
      let options = part.api.options
      return Semantics {
        $0.label = options.label
        $0.labelledBy = options.labelledBy
        $0.isMultiselectable = options.mode == .multiple
        $0.isDisabled = options.isDisabled
      }
    },
    // An item passes on what it doesn't take, which mustn't be typed twice.
    onKey: { part, input in
      guard part.host.focused == part.ref, let key = part.api.stop else { return false }
      return part.api.key(input, on: key)
    },
    onFocus: { part, input in input.isFocused ? part.api.focusedRoot() : part.api.blurred(to: input.other) })

  /// A row, by its item's key. Render its indicator and checkbox inside it.
  public let item = Part(
    "item", role: { _ in .treeItem },
    focus: { part in
      if part.api.isDisabled(part.key), !part.api.options.focusesDisabled { return .none }
      return part.key == part.api.stop ? .tabStop : .programmatic
    },
    semantics: { $0.api.semantics(for: $0.key) },
    press: { part, event in part.api.press(part.key, event) },
    onKey: { part, input in part.host.focused == part.ref && part.api.key(input, on: part.key) },
    onFocus: { part, input in input.isFocused ? part.api.focusedItem(part.key) : part.api.blurred(to: input.other) },
    bind: { $0.api.bindItem($0.key) })

  /// The arrow that opens and closes a branch, by the item's key. With Option it does so to
  /// everything in it. VoiceOver uses the item.
  public let indicator = Part(
    "indicator", present: { $0.api.itemState($0.key).isBranch },
    semantics: { part in Semantics { $0.isHidden = true; $0.isDisabled = part.api.isDisabled(part.key) } },
    press: { part, event in part.api.pressIndicator(part.key, event) })

  /// An item's checkbox, by the item's key. VoiceOver hears the item's own checked state.
  public let checkbox = Part(
    "checkbox", present: { $0.api.options.isCheckable },
    semantics: { part in Semantics { $0.isHidden = true; $0.isDisabled = part.api.isDisabled(part.key) } },
    press: { part, event in part.api.pressCheckbox(part.key, event) })
}

/// A tree of items that open, select and check, rendered as flat rows.
@MainActor public let tree = definePrimitive(
  name: "tree",
  state: { (options: TreeOptions) in
    var state = TreeState(selected: options.selection.start, expanded: options.expanded.start, checked: options.checked.start)
    if let current = options.current, !options.expanded.isControlled {
      state.expanded += TreeCollection(options.items).ancestors(of: current).filter { !state.expanded.contains($0) }
    }
    return state
  },
  sync: { options, state in
    options.selection.sync(&state.selected)
    options.expanded.sync(&state.expanded)
    options.checked.sync(&state.checked)
    // A tree that stops selecting several keeps the first.
    if options.mode == .single, !options.selection.isControlled { state.selected = Array(state.selected.prefix(1)) }
  },
  api: TreeApi.init, slots: TreeSlots())
