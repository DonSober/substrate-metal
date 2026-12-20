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
    default:
      return LayoutMode.allCases.first { HitID.layout($0) == id }.map(Action.chooseLayout)
    }
  }

  /// macOS virtual key code for Escape.
  static let escapeKeyCode: UInt16 = 53

  /// The action a key press means, or `nil` to let the system have it.
  ///
  /// In the search field, Escape clears the text if there is any (as the web's `search-field.tsx`);
  /// typing itself goes to ZeroKit's text input. Elsewhere, unmodified letters are the app's own
  /// shortcuts. Any press with Command, Control or Option is left alone, so Command-W and
  /// Command-M still close and minimise the window.
  public static func action(forKey event: KeyEvent, in state: PageState) -> Action? {
    if state.isSearchFocused {
      guard event.keyCode == escapeKeyCode, !state.search.text.isEmpty else { return nil }
      return .clearSearch
    }
    guard event.modifiers.isDisjoint(with: [.command, .control, .option]) else { return nil }
    switch event.charactersIgnoringModifiers.lowercased() {
    case "w": return .choosePeriod(.week)
    case "m": return .choosePeriod(.month)
    case "[": return .stepPeriod(-1)
    case "]": return .stepPeriod(1)
    case "/": return .focusSearch
    default: return nil
    }
  }
}
