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

/// Everything the user can ask of the page. Pointer, keyboard and VoiceOver input are translated
/// into these (`InputMap`), and `PageState.apply` is the only place that acts on them.
public enum Action: Equatable, Sendable {
  case choosePeriod(PeriodKind)
  /// M1 stand-in for the period menu (M2): the trigger toggles week and month.
  case cyclePeriod
  case stepPeriod(Int)
  case chooseLayout(LayoutMode)
  case focusSearch
  case blurSearch
  case clearSearch
}
