import Foundation

/// The doc grid's layouts, in the toggle's order on the deployed web page.
public enum LayoutMode: Int, CaseIterable, Sendable {
  case list
  case grid
  case timeline

  public var accessibilityLabel: String {
    switch self {
    case .list: "List layout"
    case .grid: "Grid layout"
    case .timeline: "Timeline layout"
    }
  }
}

/// The rail's sections (`app.tsx` `nav`). Only the active mark changes in M1.
public enum NavItem: Int, CaseIterable, Sendable {
  case home, inbox, clients, invoices, payments, bills, products, designSystem

  public var label: String {
    switch self {
    case .home: "Home"
    case .inbox: "Inbox"
    case .clients: "Clients"
    case .invoices: "Invoices"
    case .payments: "Payments"
    case .bills: "Bills"
    case .products: "Products"
    case .designSystem: "Design System"
    }
  }

  /// The rail's items. The design system's page is the tooling's, so a build without the tooling has no item for it.
  public static let shown: [NavItem] = allCases.filter { $0 != .designSystem || Page.hasTooling }
}

/// Everything the user can ask of the page. Pointer, keyboard and VoiceOver input are translated
/// into these (`InputMap`), and `PageState.apply` is the only place that acts on them.
public enum Action: Equatable, Sendable {
  /// Picks a unit; closes the period select if it's open.
  case choosePeriod(PeriodKind)
  /// A press on the period select's trigger: opens its list, or closes it.
  case togglePeriodMenu
  /// Closes the period select without changing the unit (Escape, a press outside it).
  case closePeriodMenu
  /// Moves the open select's highlight to a unit (the pointer over a row, Home, End).
  case highlightPeriod(PeriodKind)
  /// Moves the open select's highlight by rows, wrapping (the arrow keys).
  case stepPeriodHighlight(Int)
  case stepPeriod(Int)
  case chooseLayout(LayoutMode)
  case navigate(NavItem)
  case focusSearch
  case blurSearch
  case clearSearch
  /// A press on a table's header: ascending, descending, then the group's own order.
  case sort(TableSlot, SortKey)
  /// "Show more" under a table: the next batch of rows.
  case showMore(TableSlot)
  /// "Show less": back to the end of the batch before.
  case showLess(TableSlot)
  /// A row's checkbox, or a press on the row while anything is selected (`store.ts`).
  case toggleSelected(String)
  /// The selection bar's close button.
  case clearSelection
  /// Filters the list by status: picked from the filter menu, a chip's ×, and Clear all.
  case addStatus(Doc.Status)
  case removeStatus(Doc.Status)
  case clearStatuses
  /// Opens a menu, or closes it if it's the one open.
  case toggleMenu(OpenMenu)
  case closeMenu
  /// Moves the open menu's highlight to a row (the pointer), or to none.
  case highlightMenuItem(String?)
  /// To the first row that can be picked.
  case edgeMenuHighlight
  /// Picks a row: closes the menu, then does what the row says (`Page.apply`).
  case chooseMenuItem(String)
  /// Takes back the last change made to the invoices, or puts back the last one undone (`Page.apply`).
  case undo
  case redo
}
