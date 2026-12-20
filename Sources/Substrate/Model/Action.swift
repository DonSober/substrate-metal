import Foundation

/// Everything the user can ask of the page. Input is translated into these, and the controller
/// applies them; nothing in the scene reads raw clicks or keys.
enum Action: Equatable {
  case choosePeriod(PeriodKind)
  case cyclePeriod
  case stepPeriod(Int)
  case focusSearch
  case blurSearch
  case clearSearch
}

/// Hit-region ids the scene registers, mapped to the action each one means.
enum HitID {
  static let periodTrigger = "period.trigger"
  static let periodPrev = "period.prev"
  static let periodNext = "period.next"
  static let newInvoice = "new-invoice"
  static let search = "search"
  static let layoutList = "toolbar.layout.list"
  static let layoutGrid = "toolbar.layout.grid"
  static let layoutTimeline = "toolbar.layout.timeline"
  static let filter = "toolbar.filter"

  static func action(for id: String) -> Action? {
    switch id {
    case periodTrigger: .cyclePeriod // M1 stand-in: the menu lands in M2
    case periodPrev: .stepPeriod(-1)
    case periodNext: .stepPeriod(1)
    case search: .focusSearch
    default: nil
    }
  }
}
