import Foundation
import ZeroKitCore

/// Hit-region ids the scene registers. Each control has exactly one region.
public enum HitID {
  public static let periodTrigger = "period.trigger"
  public static let periodPrevious = "period.previous"
  public static let periodNext = "period.next"
  public static let newInvoice = "new-invoice"
  public static let filter = "toolbar.filter"
  public static let search = "search"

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
    case HitID.periodTrigger: return .cyclePeriod
    case HitID.periodPrevious: return .stepPeriod(-1)
    case HitID.periodNext: return .stepPeriod(1)
    case HitID.search: return .focusSearch
    case HitID.selectionClear: return .clearSelection
    default:
      if let (group, part) = HitID.table(id) {
        if part == "more" { return .showMore(group) }
        if part == "less" { return .showLess(group) }
        if part.hasPrefix("sort."), let key = SortKey(rawValue: String(part.dropFirst(5))) { return .sort(group, key) }
        for prefix in ["check.", "row."] where part.hasPrefix(prefix) {
          return .toggleSelected(String(part.dropFirst(prefix.count)))
        }
        return nil
      }
      if let item = NavItem.allCases.first(where: { HitID.nav($0) == id }) { return .navigate(item) }
      return LayoutMode.allCases.first { HitID.layout($0) == id }.map(Action.chooseLayout)
    }
  }

  /// macOS virtual key code for Escape.
  static let escapeKeyCode: UInt16 = 53

  /// The action a key press means, or `nil` to let the system have it.
  ///
  /// As the web: in the search field, Escape clears the text if there is any (`search-field.tsx`)
  /// and typing goes to ZeroKit's text input. Elsewhere a bare W or M picks the unit
  /// (`period-bar.tsx` `shortcutKind`; Q and Y arrive with those units in M2). A press with any
  /// modifier, or a key held down, is left alone, so Command-W still closes the window.
  public static func action(forKey event: KeyEvent, in state: PageState) -> Action? {
    if state.isSearchFocused {
      guard event.keyCode == escapeKeyCode, !state.search.text.isEmpty else { return nil }
      return .clearSearch
    }
    guard !event.isRepeat, event.modifiers.isEmpty else { return nil }
    switch event.charactersIgnoringModifiers.lowercased() {
    case "w": return .choosePeriod(.week)
    case "m": return .choosePeriod(.month)
    default: return nil
    }
  }
}
