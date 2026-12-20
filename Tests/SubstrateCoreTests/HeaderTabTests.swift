import XCTest
@testable import SubstrateCore

final class HeaderTabTests: XCTestCase {
  private let columns: [DocColumn] = [.client, .amount, .paid, .status, .issued]
  private func spot(_ c: DocColumn) -> HeaderTab.Spot? {
    let i = CGFloat(columns.firstIndex(of: c)!)
    return HeaderTab.Spot(x: i * 100, width: 100, rowWidth: 500)
  }

  func testSpotRoundsOutAtTheRowsEnds() {
    XCTAssertEqual(spot(.client)?.startRadius, 12)
    XCTAssertEqual(spot(.client)?.endRadius, 8)
    XCTAssertEqual(spot(.issued)?.endRadius, 12)
    XCTAssertEqual(spot(.paid)?.startRadius, 8)
  }

  func testTabRestsOnTheSortAndFollowsThePointer() {
    var header = HeaderMotion()
    let sort = DocSort(key: .amount, direction: .ascending)
    header.update(.init(sort: sort), columns: columns, spot: spot, reduceMotion: false)
    XCTAssertEqual(header.tab.key, .amount)
    XCTAssertFalse(header.tab.hot)
    XCTAssertEqual(header.dividerOpacity(.amount), 0)
    XCTAssertEqual(header.dividerOpacity(.paid), 0)
    XCTAssertEqual(header.dividerOpacity(.status), 1)
    XCTAssertEqual(header.labelInk(.amount), 0.8)

    header.update(.init(hovered: .status, sort: sort), columns: columns, spot: spot, reduceMotion: true)
    XCTAssertEqual(header.tab.key, .status)
    XCTAssertTrue(header.tab.hot)
    XCTAssertEqual(header.tab.frame.x, 300)
    XCTAssertEqual(header.labelInk(.status), 1)
    XCTAssertTrue(header.input.dimmed(.amount))
  }

  func testGlyphPreviewsWhatAPressWouldDo() {
    let none = HeaderMotion.Input(hovered: .paid)
    XCTAssertEqual(none.glyph(.paid), .ascending)
    let up = HeaderMotion.Input(hovered: .paid, sort: DocSort(key: .paid, direction: .ascending))
    XCTAssertEqual(up.glyph(.paid), .descending)
    let down = HeaderMotion.Input(hovered: .paid, sort: DocSort(key: .paid, direction: .descending))
    XCTAssertEqual(down.glyph(.paid), .clear)
    var cleared = HeaderMotion.Input(hovered: .paid)
    cleared.cleared = .paid
    XCTAssertFalse(cleared.previewing(.paid))
  }

  func testNothingToMarkFadesTheTabOut() {
    var header = HeaderMotion()
    header.update(.init(hovered: .client), columns: columns, spot: spot, reduceMotion: true)
    XCTAssertEqual(header.tab.opacity, 1)
    header.update(.init(), columns: columns, spot: spot, reduceMotion: true)
    XCTAssertEqual(header.tab.opacity, 0)
    XCTAssertFalse(header.tab.isPlaced)
  }
}
