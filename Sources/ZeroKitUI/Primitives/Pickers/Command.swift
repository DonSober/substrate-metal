// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/command/{command,command-data,command-parts}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Commands always come from data, and shortcuts run only with a ShortcutRegistry.

import Foundation

/// A command, as data. `key` is unique in the whole palette, pages included.
public struct CommandItem {
  public var key: String
  public var label: String
  /// More words typing finds it by.
  public var keywords: [String]
  /// Like "mod+shift+p".
  public var shortcut: String?
  public var isDisabled: Bool
  /// The commands of the page it opens, in place of running.
  public var page: [CommandEntry]?
  /// Hears first. Canceling keeps its page from opening and `onAction` from hearing of it.
  public var onSelect: (@MainActor (MenuSelection) -> Void)?
  public init(_ key: String, label: String? = nil, keywords: [String] = [], shortcut: String? = nil, isDisabled: Bool = false,
              page: [CommandEntry]? = nil, onSelect: (@MainActor (MenuSelection) -> Void)? = nil) {
    self.key = key
    self.label = label ?? key
    self.keywords = keywords
    self.shortcut = shortcut
    self.isDisabled = isDisabled
    self.page = page
    self.onSelect = onSelect
  }
}

/// Commands under a heading.
public struct CommandGroup {
  public var key: String
  public var label: String?
  public var items: [CommandItem]
  public init(_ key: String, label: String? = nil, items: [CommandItem]) {
    self.key = key
    self.label = label
    self.items = items
  }
}

public enum CommandEntry {
  case item(CommandItem)
  case group(CommandGroup)
  case separator
  var items: [CommandItem] {
    switch self {
    case .item(let item): [item]
    case .group(let group): group.items
    case .separator: []
    }
  }
  var listed: ListEntry {
    func item(_ item: CommandItem) -> ListItem {
      ListItem(item.key, label: item.label, keywords: item.keywords, isDisabled: item.isDisabled)
    }
    return switch self {
    case .item(let command): .item(item(command))
    case .group(let group): .group(ListGroup(group.key, label: group.label, items: group.items.map(item)))
    case .separator: .separator
    }
  }
}

@MainActor public struct CommandOptions {
  public var commands: [CommandEntry]
  /// Shown instead on the first page while the field is empty, like recent commands.
  public var emptyCommands: [CommandEntry]?
  /// The search text.
  public var query = Control(initial: "")
  /// The highlighted command's key, which Enter runs.
  public var highlight = Control<String?>(initial: nil)
  /// The keys of the commands whose pages are open, the last one on top.
  public var pages = Control<[String]>(initial: [])
  public var filter = ListFilter.fuzzy
  /// Whether there's always a command highlighted: the best match, or the first.
  public var autoHighlights = true
  /// Whether arrows go around the ends.
  public var loops = true
  public var status = PickerStatus.idle
  public var label: String?
  public var placeholder: String?
  /// Runs the shortcuts of all commands, whatever page or text hides them.
  public var shortcuts: ShortcutRegistry?
  /// A command without a page was run, by its key.
  public var onAction: (@MainActor (String, MenuSelection) -> Void)?
  public var onLoadMore: (@MainActor () -> Void)?
  /// Runs when the highlight moves, so a virtualized list can scroll to it.
  public var onHighlight: (@MainActor (String?, Listbox.HighlightDetails) -> Void)?
  /// What VoiceOver says once a command has run for a second. Empty says nothing.
  public var pendingAnnouncement = "Loading"
  /// Words what VoiceOver hears, or keeps quiet with nil.
  public var announcement: (@MainActor (PickerAnnouncement) -> String?)?

  public init(_ commands: [CommandEntry], _ configure: (inout CommandOptions) -> Void = { _ in }) {
    self.commands = commands
    configure(&self)
  }
}

public struct CommandState: Equatable {
  public var query: String
  public var highlighted: String?
  public var pages: [String]
  /// The text of each page under the current one, put back on the way there.
  var queries: [String] = []
  /// The commands that are running.
  public internal(set) var pending: Set<String> = []
  /// Why commands failed, by key, until their next run.
  public internal(set) var failures: [String: PopupActionFailure] = [:]
  /// The command whose page shows. Nil on the first.
  public var page: String? { pages.last }
}

@MainActor public struct CommandSlots {
  typealias Parts = PickerParts<CommandState, CommandApi>
  public typealias Part = Slot<CommandState, CommandApi, Void>

  /// Around the field and the list.
  public let root = Part("root", semantics: { part in Semantics { $0.label = part.api.label; $0.isBusy = part.api.status == .loading } })
  /// The search field, where focus stays. The adapter's editor shows `api.text` and sends edits to
  /// `api.setText`.
  public let input = Part(
    "input", role: { _ in .searchField }, focus: { _ in .tabStop },
    semantics: { part in
      Semantics {
        $0.label = part.api.label
        $0.placeholder = part.api.placeholder
        $0.value = part.state.query
        $0.controls = part.shown("list")
        $0.activeDescendant = part.api.listbox.activeDescendant
      }
    },
    onKey: { $0.api.key($1) },
    onAction: { part, action in
      guard case .setValue(let text) = action else { return false }
      return part.api.setText(text, event: .accessibility(action))
    })
  public let list = Part(
    "list", role: { _ in .listbox }, focus: { _ in .programmatic },
    semantics: { part in Semantics { $0.label = part.api.label; $0.isBusy = part.api.status == .loading } },
    // A press on a command leaves focus in the field.
    onFocus: { part, input in if input.isFocused { part.api.focus() } })
  /// A command on the current page, by its key.
  public let item: Part = {
    var slot = Parts.item()
    let semantics = slot.semantics
    slot.semantics = { part in
      var result = semantics(part)
      // Highlighted is what's selected here, since nothing stays chosen.
      result.isSelected = part.api.isHighlighted(part.key)
      result.shortcut = part.api.shortcut(of: part.key)
      if part.state.pending.contains(part.key) {
        result.isBusy = true
        result.isDisabled = true
      }
      return result
    }
    return slot
  }()
  public let group = Parts.group()
  public let groupLabel = Parts.groupLabel()
  public let separator = Parts.separator()
  /// The keys of a command, by its key: `api.shortcut(of:)`. For the eye only, since the item says them.
  public let shortcut = Part("shortcut", present: { $0.api.shortcut(of: $0.key) != nil }, semantics: { _ in Semantics { $0.isHidden = true } })
  public let empty = Parts.empty()
  public let status = Parts.status()
}

/// A field that finds commands and runs them. Render it in a page, or in a dialog's content, where
/// its field takes focus as that opens. A command can open a page of others.
@MainActor public let command = definePrimitive(
  name: "command",
  state: { (options: CommandOptions) in
    CommandState(query: options.query.start, highlighted: options.highlight.start, pages: options.pages.start)
  },
  sync: { (options: CommandOptions, state: inout CommandState) in
    options.query.sync(&state.query)
    options.highlight.sync(&state.highlighted)
    options.pages.sync(&state.pages)
  },
  api: CommandApi.init, slots: CommandSlots())
