import Foundation
import ZeroKitCore

/// The page's model: everything that is true independent of motion and drawing. It is a value,
/// changed only through `apply(_:)`, so every behaviour can be tested without a window.
public struct PageState: Equatable, Sendable {
  public private(set) var anchor: Date
  public private(set) var period: PeriodKind = .week
  /// The period select's list is showing.
  public private(set) var isPeriodMenuOpen = false
  /// The row the open select previews: the pointer's or the arrow keys'. The unit itself while
  /// closed.
  public private(set) var periodHighlight: PeriodKind = .week
  public private(set) var layout: LayoutMode = .list
  /// The web starts on Home.
  public private(set) var activeNav: NavItem = .home
  public private(set) var isSearchFocused = false
  /// The search field's text and selection. ZeroKit's text input edits it through `editSearch`.
  public private(set) var search = TextEditorState(text: "")
  /// Each table's column sort, by slot; none gives the group's own order. It stays with the
  /// slot when another group moves in.
  public private(set) var sorts: [TableSlot: DocSort] = [:]
  /// How many rows past its limit each table shows, by slot (`doc-table.tsx` `extra`).
  public private(set) var extra: [TableSlot: Int] = [:]
  /// Rows each "Show more" adds and each "Show less" takes away.
  public static var batch: Int { max(1, Int(AppTokens.DocTable.batch.value)) }

  /// A table's rows: how many show before "Show more", and how many there are.
  public struct TableSize: Equatable, Sendable {
    public var limit: Int
    public var total: Int
    public init(limit: Int, total: Int) {
      self.limit = limit
      self.total = total
    }
  }

  /// How many rows a table of `size` in `slot` shows.
  public func shownCount(_ slot: TableSlot, _ size: TableSize) -> Int {
    min(size.total, size.limit + (extra[slot] ?? 0))
  }
  /// The statuses the list is filtered by, in the order they were picked. None shows every invoice.
  public private(set) var statuses: [Doc.Status] = []
  public private(set) var menu: OpenMenu?
  /// The open menu's highlighted row, if any.
  public private(set) var menuHighlight: String?
  /// What's typed in the ⌘ Actions palette. ZeroKit's text input edits it through `editCommandQuery`.
  public private(set) var commandQuery = TextEditorState(text: "")
  /// Selected invoices' ids, in the order they were picked.
  public private(set) var selected: [String] = []

  /// Anything selected puts every table in selecting mode (`app.tsx` `selecting`).
  public var isSelecting: Bool { !selected.isEmpty }

  public init(today: Date) {
    anchor = today
  }

  public var labels: PeriodLabels { PeriodCalendar.labels(of: period, containing: anchor) }

  /// What an action changed, so the page knows which motion to start.
  public struct Changes: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let period = Changes(rawValue: 1 << 0)
    public static let layout = Changes(rawValue: 1 << 1)
    public static let search = Changes(rawValue: 1 << 2)
    public static let nav = Changes(rawValue: 1 << 3)
    public static let table = Changes(rawValue: 1 << 4)
    public static let selection = Changes(rawValue: 1 << 5)
    /// The period select opened, closed or moved its highlight.
    public static let periodMenu = Changes(rawValue: 1 << 6)
    /// A menu opened, closed or moved its highlight.
    public static let menu = Changes(rawValue: 1 << 7)
    /// The status filters.
    public static let filter = Changes(rawValue: 1 << 8)
  }

  /// `menuItems`: the open menu's rows, for the keys that move through them.
  @discardableResult
  public mutating func apply(_ action: Action, sizes: (TableSlot) -> TableSize? = { _ in nil },
                             menuItems: [MenuItem] = []) -> Changes {
    switch action {
    case .choosePeriod(let next):
      var changes: Changes = closePeriodMenu()
      guard next != period else { return changes }
      period = next
      periodHighlight = next
      changes.insert(.period)
      return changes
    case .togglePeriodMenu:
      if isPeriodMenuOpen { return closePeriodMenu() }
      isPeriodMenuOpen = true
      periodHighlight = period
      return closeMenu().union(.periodMenu)
    case .closePeriodMenu:
      return closePeriodMenu()
    case .highlightPeriod(let kind):
      guard isPeriodMenuOpen, kind != periodHighlight else { return [] }
      periodHighlight = kind
      return .periodMenu
    case .stepPeriodHighlight(let delta):
      guard isPeriodMenuOpen, delta != 0 else { return [] }
      let all = PeriodKind.allCases
      periodHighlight = all[((periodHighlight.index + delta) % all.count + all.count) % all.count]
      return .periodMenu
    case .stepPeriod(let delta):
      guard delta != 0 else { return [] }
      anchor = PeriodCalendar.stepped(period, from: anchor, by: delta)
      return .period
    case .chooseLayout(let next):
      guard next != layout else { return [] }
      layout = next
      return .layout
    case .navigate(let item):
      guard item != activeNav else { return [] }
      activeNav = item
      return closePeriodMenu().union(closeMenu()).union(.nav)
    case .focusSearch:
      guard !isSearchFocused else { return [] }
      isSearchFocused = true
      search.setSelection(utf16Range: search.utf16Length..<search.utf16Length)
      return .search
    case .blurSearch:
      guard isSearchFocused else { return [] }
      isSearchFocused = false
      return .search
    case .clearSearch:
      guard !search.text.isEmpty else { return [] }
      search.setText("")
      return .search
    case .sort(let group, let key):
      sorts[group] = DocSort.next(after: sorts[group], pressing: key)
      return .table
    case .showMore(let slot), .showLess(let slot):
      guard let size = sizes(slot) else { return [] }
      let from = shownCount(slot, size)
      let to: Int
      if case .showMore = action {
        to = min(size.total, from + Self.batch)
      } else {
        // Back to the end of the batch before.
        let batches = Int((Double(from - size.limit) / Double(Self.batch)).rounded(.up))
        to = size.limit + max(0, batches - 1) * Self.batch
      }
      guard to != from else { return [] }
      extra[slot] = to - size.limit
      return .table
    case .toggleSelected(let id):
      if let i = selected.firstIndex(of: id) { selected.remove(at: i) } else { selected.append(id) }
      return .selection
    case .clearSelection:
      guard !selected.isEmpty else { return [] }
      selected = []
      return .selection
    case .addStatus(let status):
      guard !statuses.contains(status) else { return [] }
      statuses.append(status)
      return .filter
    case .removeStatus(let status):
      guard statuses.contains(status) else { return [] }
      statuses.removeAll { $0 == status }
      return .filter
    case .clearStatuses:
      guard !statuses.isEmpty else { return [] }
      statuses = []
      return .filter
    case .toggleMenu(let next):
      if menu == next { return closeMenu() }
      var changes = closePeriodMenu().union(.menu)
      menu = next
      menuHighlight = nil
      if next == .commands { commandQuery = TextEditorState(text: "") }
      if isSearchFocused {
        isSearchFocused = false
        changes.insert(.search)
      }
      return changes
    case .closeMenu:
      return closeMenu()
    case .highlightMenuItem(let id):
      guard menu != nil, id != menuHighlight else { return [] }
      menuHighlight = id
      return .menu
    case .stepMenuHighlight(let delta):
      let ids = menuItems.filter(\.isEnabled).map(\.id)
      guard menu != nil, delta != 0, !ids.isEmpty else { return [] }
      // From no highlight, down starts at the first row and up at the last.
      let from = menuHighlight.flatMap(ids.firstIndex) ?? (delta > 0 ? -1 : ids.count)
      menuHighlight = ids[((from + delta) % ids.count + ids.count) % ids.count]
      return .menu
    case .edgeMenuHighlight(let last):
      let ids = menuItems.filter(\.isEnabled).map(\.id)
      guard menu != nil, let id = last ? ids.last : ids.first else { return [] }
      menuHighlight = id
      return .menu
    case .chooseMenuItem, .undo, .redo:
      // The page does what the row says, and has the invoices; there is nothing to change here.
      return []
    }
  }

  /// Drops invoices that are gone from the selection.
  mutating func keepSelected(_ exists: (String) -> Bool) { selected.removeAll { !exists($0) } }

  private mutating func closeMenu() -> Changes {
    guard menu != nil else { return [] }
    menu = nil
    menuHighlight = nil
    return .menu
  }

  /// Text input's edits to the ⌘ Actions palette's field.
  public mutating func editCommandQuery(_ mutate: (inout TextEditorState) -> Void) {
    guard menu == .commands else { return }
    mutate(&commandQuery)
  }

  private mutating func closePeriodMenu() -> Changes {
    guard isPeriodMenuOpen else { return [] }
    isPeriodMenuOpen = false
    periodHighlight = period
    return .periodMenu
  }

  /// Text input's edits to the focused field. Ignored while the field is not focused.
  public mutating func editSearch(_ mutate: (inout TextEditorState) -> Void) {
    guard isSearchFocused else { return }
    mutate(&search)
  }
}
