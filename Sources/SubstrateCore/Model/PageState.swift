import Foundation
import ZeroKitCore

/// The page's model: everything that is true independent of motion and drawing. It is a value,
/// changed only through `apply(_:)`, so every behaviour can be tested without a window.
public struct PageState: Equatable, Sendable {
  public private(set) var anchor: Date
  public private(set) var period: PeriodKind = .week
  public private(set) var layout: LayoutMode = .list
  /// The web starts on Home.
  public private(set) var activeNav: NavItem = .home
  public private(set) var isSearchFocused = false
  /// The search field's text and selection. ZeroKit's text input edits it through `editSearch`.
  public private(set) var search = TextEditorState(text: "")
  /// Each table's column sort, by slot; none gives the group's own order. It stays with the
  /// slot when another group moves in.
  public private(set) var sorts: [TableSlot: DocSort] = [:]
  /// Tables showing all their rows, by slot.
  public private(set) var expanded: Set<TableSlot> = []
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
  }

  @discardableResult
  public mutating func apply(_ action: Action) -> Changes {
    switch action {
    case .choosePeriod(let next):
      guard next != period else { return [] }
      period = next
      return .period
    case .cyclePeriod:
      period = period == .week ? .month : .week
      return .period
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
      return .nav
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
    case .toggleMore(let group):
      if expanded.remove(group) == nil { expanded.insert(group) }
      return .table
    case .toggleSelected(let id):
      if let i = selected.firstIndex(of: id) { selected.remove(at: i) } else { selected.append(id) }
      return .selection
    case .clearSelection:
      guard !selected.isEmpty else { return [] }
      selected = []
      return .selection
    }
  }

  /// Text input's edits to the focused field. Ignored while the field is not focused.
  public mutating func editSearch(_ mutate: (inout TextEditorState) -> Void) {
    guard isSearchFocused else { return }
    mutate(&search)
  }
}
