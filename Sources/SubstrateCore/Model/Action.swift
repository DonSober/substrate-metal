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
  case home, inbox, clients, invoices, payments, bills, products

  public var label: String {
    switch self {
    case .home: "Home"
    case .inbox: "Inbox"
    case .clients: "Clients"
    case .invoices: "Invoices"
    case .payments: "Payments"
    case .bills: "Bills"
    case .products: "Products"
    }
  }
}

/// Everything the user can ask of the page. Pointer, keyboard and VoiceOver input are translated
/// into these (`InputMap`), and `PageState.apply` is the only place that acts on them.
public enum Action: Equatable, Sendable {
  case choosePeriod(PeriodKind)
  /// M1 stand-in for the period menu (M2): the trigger toggles week and month.
  case cyclePeriod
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
}
