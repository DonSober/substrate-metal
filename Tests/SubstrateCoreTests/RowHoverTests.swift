import XCTest
@testable import SubstrateCore

/// The row hover's motion rules (`doc-table.tsx`, `.doc-row-hover` in styles.css).
final class RowHoverTests: XCTestCase {
  private let frame = 1000.0 / 120

  private func run(_ hover: inout RowHover, frames: Int) {
    for _ in 0..<frames { hover.advance(dtMs: frame) }
  }

  func testAppearingJumpsToItsRowAndFadesIn() {
    var hover = RowHover()
    hover.hover("a", index: 3, reduceMotion: false)
    XCTAssertEqual(hover.fillOffset, 156, "the fill jumps while invisible")
    run(&hover, frames: 1)
    XCTAssertEqual(hover.fillAlpha, 0, "a new animation holds its origin for a frame, as the web's do")
    run(&hover, frames: 15)
    XCTAssertEqual(hover.fillAlpha, 1)
    XCTAssertEqual(hover.progress("a"), 1)
  }

  func testMovingGlidesOn180msAndHandsOverTheRowFades() {
    var hover = RowHover()
    hover.hover("a", index: 1, reduceMotion: false)
    run(&hover, frames: 30)
    hover.hover("b", index: 2, reduceMotion: false)
    // Ten frames in (the eleventh frame since the move), cubic-bezier(0.2, 0, 0, 1) is at 85.3%.
    run(&hover, frames: 11)
    XCTAssertEqual(hover.fillOffset, 52 + 52 * 0.8533, accuracy: 0.05)
    XCTAssertEqual(hover.fillAlpha, 1, "moving between rows keeps the fill shown")
    run(&hover, frames: 12)
    XCTAssertEqual(hover.fillOffset, 104)
    XCTAssertEqual(hover.progress("a"), 0)
    XCTAssertEqual(hover.progress("b"), 1)
  }

  func testLeavingFadesOutInPlace() {
    var hover = RowHover()
    hover.hover("a", index: 2, reduceMotion: false)
    run(&hover, frames: 30)
    hover.hover(nil, index: 0, reduceMotion: false)
    run(&hover, frames: 30)
    XCTAssertEqual(hover.fillAlpha, 0)
    XCTAssertEqual(hover.fillOffset, 104)
  }

  func testReducedMotionSnaps() {
    var hover = RowHover()
    hover.hover("a", index: 1, reduceMotion: true)
    hover.hover("b", index: 4, reduceMotion: true)
    XCTAssertEqual(hover.fillOffset, 208)
    XCTAssertEqual(hover.fillAlpha, 1)
    XCTAssertEqual(hover.progress("a"), 0)
  }
}
