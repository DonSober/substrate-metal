import XCTest
@testable import SubstrateCore

final class SectionFoldTests: XCTestCase {
  private func run(_ fold: inout SectionFold, ms: Double) {
    var t = 0.0
    while t < ms { _ = fold.advance(dtMs: 1000 / 120); t += 1000 / 120 }
  }

  func testWaitsOpenUntilTold() {
    var fold = SectionFold.closing()
    run(&fold, ms: 500)
    XCTAssertEqual(fold.height, 1)
    XCTAssertFalse(fold.isFolded)
  }

  func testFoldsToNothingFromTheTop() {
    var fold = SectionFold.closing()
    fold.fold()
    run(&fold, ms: 150)
    XCTAssertGreaterThan(fold.height, 0)
    XCTAssertLessThan(fold.height, 1)
    XCTAssertGreaterThan(fold.scale, 0.98)
    run(&fold, ms: 1500)
    XCTAssertTrue(fold.isFolded)
    XCTAssertEqual(fold.height, 0, accuracy: 0.001)
    XCTAssertEqual(fold.opacity, 0, accuracy: 0.001)
    XCTAssertEqual(fold.scale, 0.98, accuracy: 0.0001)
  }

  func testOpensAndCanReverse() {
    var fold = SectionFold.opening()
    XCTAssertEqual(fold.height, 0)
    run(&fold, ms: 120)
    fold.fold()
    run(&fold, ms: 1500)
    XCTAssertTrue(fold.isFolded)
    fold.unfold()
    run(&fold, ms: 1500)
    XCTAssertTrue(fold.isOpen)
    XCTAssertEqual(fold.opacity, 1, accuracy: 0.001)
    XCTAssertLessThanOrEqual(fold.height, 1.0001, "no bounce")
  }
}
