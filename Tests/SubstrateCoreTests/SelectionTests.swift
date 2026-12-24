import XCTest
import ZeroKitCore
@testable import SubstrateCore

/// Selection: the store's rules, the fills' runs and hand-over, and the bar's coming and going.
final class SelectionTests: XCTestCase {
  private let frame = 1000.0 / 120

  func testToggleKeepsPickOrderAndClearEmpties() {
    var state = PageState(today: Date())
    state.apply(.toggleSelected("d2"))
    state.apply(.toggleSelected("d1"))
    XCTAssertEqual(state.selected, ["d2", "d1"])
    XCTAssertTrue(state.isSelecting)
    state.apply(.toggleSelected("d2"))
    XCTAssertEqual(state.selected, ["d1"])
    XCTAssertEqual(state.apply(.clearSelection), .selection)
    XCTAssertFalse(state.isSelecting)
    XCTAssertEqual(state.apply(.clearSelection), [])
  }

  func testPointerAndKeyboardMapToSelection() {
    XCTAssertEqual(InputMap.action(forHit: HitID.check(0, "d7")), .toggleSelected("d7"))
    XCTAssertEqual(InputMap.action(forHit: HitID.row(0, "d7")), .toggleSelected("d7"))
    XCTAssertEqual(InputMap.action(forHit: HitID.rowMenu(0, "d7")), .toggleMenu(.row(0, "d7")))
    XCTAssertEqual(InputMap.action(forHit: HitID.selectionClear), .clearSelection)
  }

  func testRunsJoinAdjacentRows() {
    let runs = SelectionFills.runs(["a", "b", "c", "d", "e"], selected: ["a", "b", "d"])
    XCTAssertEqual(runs, [.init(first: 0, last: 1, ids: ["a", "b"]), .init(first: 3, last: 3, ids: ["d"])])
  }

  func testAFillGrowsIntoTheRowBelowAndANewRunAppearsAtOnce() {
    var fills = SelectionFills()
    fills.update(SelectionFills.runs(["a", "b", "c"], selected: ["a"]), reduceMotion: false)
    XCTAssertEqual(fills.rects.first?.height, 52, "a new fill is there at once")
    fills.update(SelectionFills.runs(["a", "b", "c"], selected: ["a", "b"]), reduceMotion: false)
    XCTAssertEqual(fills.rects.count, 1, "the run that shares rows takes over the fill")
    for _ in 0..<30 { _ = fills.advance(dtMs: frame) }
    XCTAssertEqual(fills.rects.first?.height, 104)
    fills.update(SelectionFills.runs(["a", "b", "c"], selected: ["a", "c"]), reduceMotion: false)
    XCTAssertEqual(fills.rects.map(\.y), [0, 104])
    XCTAssertEqual(fills.rects.last?.height, 52)
  }

  func testTheBarAppearsAtOnceFirstAndRisesInAfterLeaving() {
    var bar = SelectionBarMotion()
    bar.update(count: 1, reduceMotion: false)
    XCTAssertTrue(bar.isDocked)
    XCTAssertEqual(bar.opacity, 1, "Chrome shows the first appearance with no entrance")
    bar.update(count: 0, reduceMotion: false)
    for _ in 0..<30 { _ = bar.advance(dtMs: frame) }
    XCTAssertFalse(bar.isDocked, "undocked once it has gone")
    XCTAssertEqual(bar.count, 1, "the count holds while it leaves")
    bar.update(count: 2, reduceMotion: false)
    XCTAssertEqual(bar.offsetY, 12)
    _ = bar.advance(dtMs: frame)
    XCTAssertLessThan(bar.offsetY, 12, "Motion moves on the first frame")
    XCTAssertGreaterThan(bar.opacity, 0)
    for _ in 0..<120 { _ = bar.advance(dtMs: frame) }
    XCTAssertEqual(bar.offsetY, 0, accuracy: 0.01)
    XCTAssertEqual(bar.scale, 1, accuracy: 0.001)
  }

  func testTheBarSizesToItsCount() {
    let panel = CGRect(x: 66, y: 8, width: 1366, height: 884)
    let layout = SelectionBarLayout(count: "2 selected", panel: panel, measurer: FixedWidth(60))
    XCTAssertEqual(layout.bar, CGRect(x: 588, y: 830, width: 322, height: 46), "8, the count's 80, Actions' 150, 8, 30, 8, 30, 8")
    XCTAssertEqual(layout.frame(HitID.selectionActions), CGRect(x: 676, y: 838, width: 150, height: 30))
    XCTAssertEqual(layout.frame(HitID.selectionAgent), CGRect(x: 834, y: 838, width: 30, height: 30))
    XCTAssertEqual(layout.frame(HitID.selectionClear).minX, 872)
  }
}

/// Measures every string at one width.
private final class FixedWidth: TextMeasuring {
  let value: CGFloat
  init(_ value: CGFloat) { self.value = value }
  func width(of text: String, role: FontRole, sizePt: CGFloat, features: TextFeatures) -> CGFloat { value }
}
