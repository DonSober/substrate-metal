import XCTest
import ZeroKitCore
@testable import SubstrateCore

final class PageStateTests: XCTestCase {
  private let today = PeriodCalendar.calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 12))!

  func testPeriodActionsReportChangesOnlyWhenSomethingChanges() {
    var state = PageState(today: today)
    XCTAssertEqual(state.apply(.choosePeriod(.week)), [])
    XCTAssertEqual(state.apply(.choosePeriod(.month)), .period)
    XCTAssertEqual(state.period, .month)
    XCTAssertEqual(state.apply(.choosePeriod(.week)), .period)
    XCTAssertEqual(state.period, .week)
    XCTAssertEqual(state.apply(.stepPeriod(0)), [])
    XCTAssertEqual(state.apply(.stepPeriod(-1)), .period)
    XCTAssertEqual(state.labels.dates, .range(first: "Dec 13", last: "Dec 19"))
  }

  func testLayout() {
    var state = PageState(today: today)
    XCTAssertEqual(state.layout, .list, "the web starts in the list layout")
    XCTAssertEqual(state.apply(.chooseLayout(.list)), [])
    XCTAssertEqual(state.apply(.chooseLayout(.grid)), .layout)
  }

  func testSearchEditsOnlyWhileFocused() {
    var state = PageState(today: today)
    state.editSearch { $0.setText("jun") }
    XCTAssertEqual(state.search.text, "", "an unfocused field ignores input")
    state.apply(.focusSearch)
    state.editSearch { $0.setText("jun") }
    XCTAssertEqual(state.search.text, "jun")
    XCTAssertEqual(state.apply(.clearSearch), .search)
    XCTAssertEqual(state.search.text, "")
    XCTAssertEqual(state.apply(.clearSearch), [], "clearing an empty field changes nothing")
  }
}

final class InputMapTests: XCTestCase {
  private let today = Date(timeIntervalSinceReferenceDate: 0)

  private func key(_ characters: String, code: UInt16 = 0, _ modifiers: KeyModifiers = []) -> KeyEvent {
    KeyEvent(keyCode: code, characters: characters, charactersIgnoringModifiers: characters, modifiers: modifiers)
  }

  func testShortcutsAreTheWebs() {
    let state = PageState(today: today)
    XCTAssertEqual(InputMap.action(forKey: key("m"), in: state), .choosePeriod(.month))
    XCTAssertEqual(InputMap.action(forKey: key("W"), in: state), .choosePeriod(.week))
    XCTAssertNil(InputMap.action(forKey: key("]"), in: state), "not a web shortcut")
  }

  func testModifiedOrHeldKeysPassThrough() {
    let state = PageState(today: today)
    XCTAssertNil(InputMap.action(forKey: key("w", [.command]), in: state), "Command-W closes the window")
    XCTAssertNil(InputMap.action(forKey: key("m", [.shift]), in: state), "the web ignores Shift too")
    let held = KeyEvent(keyCode: 0, characters: "m", charactersIgnoringModifiers: "m", isRepeat: true)
    XCTAssertNil(InputMap.action(forKey: held, in: state))
  }

  func testEscapeInSearchClearsTextAsTheWebDoes() {
    var state = PageState(today: today)
    state.apply(.focusSearch)
    let escape = key("\u{1b}", code: 53)
    XCTAssertNil(InputMap.action(forKey: escape, in: state), "nothing to clear")
    state.editSearch { $0.setText("jun") }
    XCTAssertEqual(InputMap.action(forKey: escape, in: state), .clearSearch)
    XCTAssertNil(InputMap.action(forKey: key("m"), in: state), "letters type into the field")
  }

  func testHits() {
    XCTAssertEqual(InputMap.action(forHit: HitID.periodPrevious), .stepPeriod(-1))
    XCTAssertEqual(InputMap.action(forHit: HitID.layout(.timeline)), .chooseLayout(.timeline))
    XCTAssertEqual(InputMap.action(forHit: HitID.filter), .toggleMenu(.filter))
  }
}

final class TableSlotTests: XCTestCase {
  /// Groups fill the tables from the top: a search's one group takes the first, and the period's
  /// groups number from 0 whichever of them are empty.
  func testGroupsFillSlotsFromTheTop() {
    let days = Days(now: Date(timeIntervalSince1970: 1_797_710_400))
    let docs = DocSeed.load(days: days)
    let groups = DocGrouping.groups(docs, period: .week, anchor: days.now, search: "", days: days)
    XCTAssertEqual(groups.map(\.slot), Array(groups.indices))
    let search = DocGrouping.groups(docs, period: .week, anchor: days.now, search: "jun", days: days)
    XCTAssertEqual(search.map(\.slot), [0])
  }

  /// A table's sort belongs to its slot, so it holds when another group moves in.
  func testSortStaysWithItsSlot() {
    var state = PageState(today: Date(timeIntervalSince1970: 1_797_710_400))
    state.apply(.sort(1, .amount))
    state.apply(.choosePeriod(.month))
    XCTAssertEqual(state.sorts[1], DocSort(key: .amount, direction: .ascending))
  }
}
