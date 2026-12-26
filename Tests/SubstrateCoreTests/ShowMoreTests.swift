import CoreGraphics
import Foundation
import XCTest
@testable import SubstrateCore

final class ShowMoreTests: XCTestCase {
  private let size = PageState.TableSize(limit: 3, total: 12, batch: 5)

  private func press(_ state: inout PageState, _ action: Action) {
    state.apply(action, sizes: { [size] _ in size })
  }

  func testShowMoreAddsABatchAndShowLessGoesBackToTheBatchBefore() {
    var state = PageState(today: Date())
    XCTAssertEqual(state.shownCount(0, size), 3)
    press(&state, .showMore(0))
    XCTAssertEqual(state.shownCount(0, size), 8)
    press(&state, .showMore(0))
    XCTAssertEqual(state.shownCount(0, size), 12, "the last batch is what's left")
    press(&state, .showMore(0))
    XCTAssertEqual(state.shownCount(0, size), 12)
    press(&state, .showLess(0))
    XCTAssertEqual(state.shownCount(0, size), 8, "back to the end of the batch before, not 5 fewer")
    press(&state, .showLess(0))
    XCTAssertEqual(state.shownCount(0, size), 3)
    press(&state, .showLess(0))
    XCTAssertEqual(state.shownCount(0, size), 3)
  }

  func testTheCardFollowsTheRowsAndStopsAtTheNewCount() {
    var batch = RowBatch(from: 3, to: 8, batch: 5)
    XCTAssertEqual(batch.rows, 3)
    XCTAssertEqual(batch.look(5).opacity, 0, "a row not started is hidden")
    XCTAssertEqual(Double(batch.look(5).scale), RowBatch.hiddenScale, accuracy: 1e-6)
    // The rows' spring overshoots and comes back, so the card can ease back a hair near the
    // end; clamped, it never opens past the new count.
    while batch.advance(dtMs: 1000 / 120) {
      XCTAssertGreaterThanOrEqual(batch.rows, 3)
      XCTAssertLessThanOrEqual(batch.rows, 8)
    }
    XCTAssertEqual(batch.rows, 8, accuracy: 0.01)
    XCTAssertEqual(batch.look(7).opacity, 1, accuracy: 0.01)
  }

  func testShowLessTakesTheBottomRowFirst() {
    var batch = RowBatch(from: 8, to: 3, batch: 5)
    XCTAssertEqual(batch.drawn, 8)
    for _ in 0..<6 { _ = batch.advance(dtMs: 1000 / 120) }
    XCTAssertLessThan(batch.look(7).opacity, batch.look(3).opacity)
  }
}
