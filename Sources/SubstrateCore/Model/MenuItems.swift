import Foundation

/// Which menu is open. One at a time.
public enum OpenMenu: Equatable, Sendable {
  /// The toolbar's filter menu.
  case filter
  /// The "…" menu of an invoice's row.
  case row(TableSlot, String)
  /// The ⌘ Actions palette: what the selection can do, and the page's own commands.
  case commands
}

extension Doc.Status {
  /// `data.ts` `filters`, in its order.
  public static let filterable: [Doc.Status] = [.draft, .paid, .unpaid, .partial, .void]

  public var filterLabel: String {
    switch self {
    case .draft: "Drafts"
    case .paid: "Paid"
    case .unpaid: "Unpaid"
    case .partial: "Partial"
    case .void: "Void"
    }
  }
}

/// What can be done to an invoice (`doc-actions.ts`).
public enum DocAction: String, CaseIterable, Sendable {
  case edit, send, recordPayment, remind, download, copyLink, copyNumber, duplicate, void, delete

  /// The ones that work (`Invoices.perform`, and the page for those that hand something over). The
  /// rest are listed, dimmed: Edit needs an editor, Copy link a page for the client to open.
  public static let built: Set<DocAction> = [.send, .recordPayment, .remind, .download, .copyNumber, .duplicate, .void, .delete]

  public func label(count: Int = 1) -> String {
    switch self {
    case .edit: "Edit"
    case .send: "Send"
    case .recordPayment: "Record payment"
    case .remind: count == 1 ? "Send reminder" : "Send reminders"
    case .download: count == 1 ? "Download PDF" : "Download PDFs"
    case .copyLink: count == 1 ? "Copy link" : "Copy links"
    case .copyNumber: count == 1 ? "Copy number" : "Copy numbers"
    case .duplicate: "Duplicate"
    case .void: "Void"
    case .delete: count == 1 ? "Delete draft" : "Delete drafts"
    }
  }

  /// What makes sense for this invoice right now, most likely first (`actionsFor`, with Copy number added).
  public static func actions(for doc: Doc) -> [DocAction] {
    switch doc.status {
    case .draft: [.edit, .send, .copyNumber, .duplicate, .delete]
    case .void: [.download, .copyNumber, .duplicate]
    case .unpaid, .partial: [.recordPayment, .remind, .copyLink, .copyNumber, .download, .duplicate, .void]
    case .paid: [.download, .copyLink, .copyNumber, .duplicate]
    }
  }
}

/// What picking a menu's row does.
public enum MenuCommand: Equatable, Sendable {
  case page(Action)
  case docs(DocAction, [String])
}

/// One row of a menu.
public struct MenuItem: Equatable, Identifiable, Sendable {
  /// Unique in its menu; its hit region is `menu.item.<id>`.
  public let id: String
  public let title: String
  /// At the row's end, quieter: a count or a key.
  public var detail: String?
  /// The heading it sits under. A menu shows one wherever it changes.
  public var section: String?
  public var isEnabled = true
  public let command: MenuCommand
}

/// The rows each menu lists. Pure, so stories and the page share them.
public enum MenuItems {
  /// Statuses not filtering yet, each with how many invoices have it.
  static func filter(_ statuses: [Doc.Status], docs: [Doc]) -> [MenuItem] {
    Doc.Status.filterable.filter { !statuses.contains($0) }.map { status in
      MenuItem(id: "status.\(status.rawValue)", title: status.filterLabel,
               detail: "\(docs.count { $0.status == status })", command: .page(.addStatus(status)))
    }
  }

  /// `works`: the actions that can be picked.
  static func row(_ doc: Doc, works: Set<DocAction>) -> [MenuItem] {
    DocAction.actions(for: doc).map {
      MenuItem(id: $0.rawValue, title: $0.label(), isEnabled: works.contains($0), command: .docs($0, [doc.id]))
    }
  }

  /// The palette's: the selected invoices' actions, then the page's commands, cut to those that hold
  /// every word of `query`. `undo`, `redo`: what those would take or put back.
  static func commands(selected: [Doc], state: PageState, works: Set<DocAction>, undo: String? = nil, redo: String? = nil,
                       query: String) -> [MenuItem] {
    var items: [MenuItem] = []
    if !selected.isEmpty {
      let section = selected.count == 1 ? "\(selected[0].name), \(selected[0].number)" : "\(selected.count) invoices"
      for action in DocAction.allCases where action != .edit || selected.count == 1 {
        let ids = selected.filter { DocAction.actions(for: $0).contains(action) }.map(\.id)
        guard !ids.isEmpty else { continue }
        items.append(MenuItem(id: action.rawValue, title: action.label(count: ids.count),
                              detail: ids.count == selected.count ? nil : "\(ids.count) of \(selected.count)",
                              section: section, isEnabled: works.contains(action), command: .docs(action, ids)))
      }
      items.append(MenuItem(id: "clearSelection", title: "Clear selection", section: section, command: .page(.clearSelection)))
    }
    func page(_ id: String, _ title: String, key detail: String? = nil, _ action: Action) {
      items.append(MenuItem(id: id, title: title, detail: detail, section: "Page", command: .page(action)))
    }
    if let undo { page("undo", "Undo: \(undo)", key: "⌘Z", .undo) }
    if let redo { page("redo", "Redo: \(redo)", key: "⇧⌘Z", .redo) }
    page("search", "Search invoices", .focusSearch)
    for kind in PeriodKind.allCases where kind != state.period {
      page("period.\(kind.rawValue)", "Show by \(kind.title.lowercased())", key: kind.shortcut.uppercased(), .choosePeriod(kind))
    }
    page("next", "Next \(state.period.title.lowercased())", .stepPeriod(1))
    page("previous", "Previous \(state.period.title.lowercased())", .stepPeriod(-1))
    for status in Doc.Status.filterable where !state.statuses.contains(status) {
      page("filter.\(status.rawValue)", "Filter: \(status.filterLabel)", .addStatus(status))
    }
    if !state.statuses.isEmpty { page("clearFilters", "Clear filters", .clearStatuses) }
    let words = query.lowercased().split(separator: " ")
    return words.isEmpty ? items : items.filter { item in
      let text = item.title.lowercased()
      return words.allSatisfy { text.contains($0) }
    }
  }
}
