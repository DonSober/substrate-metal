import Foundation
import ZeroKitCore

/// Hit-region ids the scene registers. Each control has exactly one region.
public enum HitID {
  public static let periodTrigger = "period.trigger"
  public static let periodPrevious = "period.previous"
  public static let periodNext = "period.next"
  /// A row of the open period select (the selected unit's row is the trigger).
  public static func periodOption(_ kind: PeriodKind) -> String { "period.option.\(kind.rawValue)" }
  public static let newInvoice = "new-invoice"
  public static let filter = "toolbar.filter"
  public static let search = "search"
  /// The filter bar's Clear all, and a chip's ×.
  public static let filterClear = "toolbar.filter.clear"
  public static func filterRemove(_ status: Doc.Status) -> String { "toolbar.filter.remove.\(status.rawValue)" }
  /// An open menu's panel, its rows, and the ⌘ Actions palette's text field.
  public static let menu = "menu"
  public static func menuItem(_ id: String) -> String { menuItemPrefix + id }
  static let menuItemPrefix = "menu.item."
  public static let commandField = "menu.field"

  public static func layout(_ mode: LayoutMode) -> String { "toolbar.layout.\(mode.rawValue)" }
  public static func nav(_ item: NavItem) -> String { "rail.\(item.rawValue)" }
  public static let account = "rail.account"

  /// A table's sortable header, and its "Show more" / "Show less" button.
  public static func sort(_ slot: TableSlot, _ key: SortKey) -> String { "table.\(slot).sort.\(key.rawValue)" }
  public static func more(_ slot: TableSlot) -> String { "table.\(slot).more" }
  public static func less(_ slot: TableSlot) -> String { "table.\(slot).less" }
  /// A row's checkbox; the row itself, which toggles too while anything is selected; and the
  /// row's menu button, which keeps a press from reaching the row.
  public static func check(_ slot: TableSlot, _ doc: String) -> String { "table.\(slot).check.\(doc)" }
  public static func row(_ slot: TableSlot, _ doc: String) -> String { "table.\(slot).row.\(doc)" }
  public static func rowMenu(_ slot: TableSlot, _ doc: String) -> String { "table.\(slot).menu.\(doc)" }

  /// The selection bar's buttons, and the bar itself (it takes presses so they don't reach the rows).
  public static let selectionBar = "selection"
  public static let selectionActions = "selection.actions"
  public static let selectionAgent = "selection.agent"
  public static let selectionClear = "selection.clear"
  /// The sticky toolbar's box, over rows scrolling under it.
  public static let toolbar = "toolbar"

  /// Parses a table hit id back into its slot and part.
  static func table(_ id: String) -> (slot: TableSlot, part: Substring)? {
    let parts = id.split(separator: ".", maxSplits: 2)
    guard parts.count == 3, parts[0] == "table", let slot = TableSlot(parts[1]) else { return nil }
    return (slot, parts[2])
  }
}

/// Translates input into `Action`s. Pure, so the keyboard and pointer contract is testable.
public enum InputMap {
  /// The action a press on a hit region means (pointer click or VoiceOver press).
  public static func action(forHit id: String) -> Action? {
    switch id {
    case HitID.periodTrigger: return .togglePeriodMenu
    case HitID.periodPrevious: return .stepPeriod(-1)
    case HitID.periodNext: return .stepPeriod(1)
    case HitID.search: return .focusSearch
    case HitID.selectionClear: return .clearSelection
    case HitID.selectionActions: return .toggleMenu(.commands)
    case HitID.filter: return .toggleMenu(.filter)
    case HitID.filterClear: return .clearStatuses
    default:
      if id.hasPrefix(HitID.menuItemPrefix) { return .chooseMenuItem(String(id.dropFirst(HitID.menuItemPrefix.count))) }
      if let status = Doc.Status.filterable.first(where: { HitID.filterRemove($0) == id }) { return .removeStatus(status) }
      if let (group, part) = HitID.table(id) {
        if part == "more" { return .showMore(group) }
        if part == "less" { return .showLess(group) }
        if part.hasPrefix("sort."), let key = SortKey(rawValue: String(part.dropFirst(5))) { return .sort(group, key) }
        for prefix in ["check.", "row."] where part.hasPrefix(prefix) {
          return .toggleSelected(String(part.dropFirst(prefix.count)))
        }
        if part.hasPrefix("menu.") { return .toggleMenu(.row(group, String(part.dropFirst(5)))) }
        return nil
      }
      if let item = NavItem.allCases.first(where: { HitID.nav($0) == id }) { return .navigate(item) }
      if let kind = periodOption(id) { return .choosePeriod(kind) }
      return LayoutMode.allCases.first { HitID.layout($0) == id }.map(Action.chooseLayout)
    }
  }

  /// The unit a period select row's hit id names.
  public static func periodOption(_ id: String) -> PeriodKind? {
    PeriodKind.allCases.first { HitID.periodOption($0) == id }
  }

  /// macOS virtual key codes.
  public static let escapeKeyCode: UInt16 = 53
  static let returnKeyCode: UInt16 = 36
  static let enterKeyCode: UInt16 = 76
  static let spaceKeyCode: UInt16 = 49
  static let tabKeyCode: UInt16 = 48
  static let upKeyCode: UInt16 = 126
  static let downKeyCode: UInt16 = 125
  static let homeKeyCode: UInt16 = 115
  static let endKeyCode: UInt16 = 119

  /// The action a key press means, or `nil` to let the system have it.
  ///
  /// As the web: in the search field, Escape clears the text if there is any (`search-field.tsx`)
  /// and typing goes to ZeroKit's text input. While the period select is open (`glass-select.tsx`)
  /// the arrow keys move its highlight (held, they repeat), Home and End jump to the ends, Return,
  /// Enter or Space picks the highlighted unit and Escape closes it. Elsewhere a bare W, M, Q or Y
  /// picks the unit (`period-bar.tsx` `shortcutKind`). A press with any modifier, or a key held
  /// down, is left alone, so Command-W still closes the window.
  ///
  /// Command-K opens the ⌘ Actions palette from anywhere on the page. In an open menu the arrow keys
  /// move the highlight over the rows that can be picked, Return picks it and Escape closes the
  /// menu; the palette leaves every other key to its text field, and the other menus take Home, End
  /// and Space too and let nothing else through to the page.
  ///
  /// Command-Z undoes the last change to the invoices and Shift-Command-Z puts it back, except while
  /// typing, when they are the text's.
  public static func action(forKey event: KeyEvent, in state: PageState) -> Action? {
    if event.modifiers == .command, event.charactersIgnoringModifiers.lowercased() == "k", state.activeNav != .clients {
      return event.isRepeat ? nil : .toggleMenu(.commands)
    }
    if event.modifiers.subtracting(.shift) == .command, event.charactersIgnoringModifiers.lowercased() == "z",
       state.activeNav != .clients, !state.isSearchFocused, state.menu != .commands {
      return event.modifiers.contains(.shift) ? .redo : .undo
    }
    if let menu = state.menu, event.modifiers.isEmpty { return menuAction(event, in: menu, highlight: state.menuHighlight) }
    if state.isSearchFocused {
      guard event.keyCode == escapeKeyCode, !state.search.text.isEmpty else { return nil }
      return .clearSearch
    }
    if state.isPeriodMenuOpen, event.modifiers.isEmpty {
      switch event.keyCode {
      case upKeyCode: return .stepPeriodHighlight(-1)
      case downKeyCode: return .stepPeriodHighlight(1)
      case homeKeyCode: return PeriodKind.allCases.first.map(Action.highlightPeriod)
      case endKeyCode: return PeriodKind.allCases.last.map(Action.highlightPeriod)
      case escapeKeyCode: return .closePeriodMenu
      case returnKeyCode, enterKeyCode, spaceKeyCode:
        return event.isRepeat ? nil : .choosePeriod(state.periodHighlight)
      default: break
      }
    }
    guard !event.isRepeat, event.modifiers.isEmpty else { return nil }
    let key = event.charactersIgnoringModifiers.lowercased()
    return PeriodKind.allCases.first { $0.shortcut == key }.map(Action.choosePeriod)
  }

  private static func menuAction(_ event: KeyEvent, in menu: OpenMenu, highlight: String?) -> Action? {
    // Held down, a key that picks or closes acts once; taking it does nothing more.
    let nothing = Action.highlightMenuItem(highlight)
    switch event.keyCode {
    case upKeyCode: return .stepMenuHighlight(-1)
    case downKeyCode: return .stepMenuHighlight(1)
    case escapeKeyCode: return .closeMenu
    case returnKeyCode, enterKeyCode: return event.isRepeat ? nothing : highlight.map(Action.chooseMenuItem) ?? nothing
    default: break
    }
    if menu == .commands { return event.keyCode == tabKeyCode ? nothing : nil }
    switch event.keyCode {
    case homeKeyCode: return .edgeMenuHighlight(last: false)
    case endKeyCode: return .edgeMenuHighlight(last: true)
    case spaceKeyCode: return event.isRepeat ? nothing : highlight.map(Action.chooseMenuItem) ?? nothing
    default: return nothing
    }
  }
}
