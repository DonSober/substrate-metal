import CoreGraphics
import Metal
import XCTest
import ZeroKitCore
import ZeroKitUIAdapter
@testable import SubstrateCore

/// Static geometry against the deployed web page at 1440 × 900 (`reference/web/rest-boxes.json`).
final class PageLayoutTests: XCTestCase {
  private func assertRect(_ rect: CGRect, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ name: String,
                          file: StaticString = #filePath, line: UInt = #line) {
    for (got, want, part) in [(rect.minX, x, "x"), (rect.minY, y, "y"), (rect.width, w, "w"), (rect.height, h, "h")] {
      XCTAssertEqual(got, want, accuracy: 0.5, "\(name).\(part)", file: file, line: line)
    }
  }

  func testMatchesTheWebAtTheReferenceViewport() {
    let layout = PageLayout(viewport: PageLayout.referenceViewport)
    assertRect(layout.rail, 8, 8, 50, 884, "rail")
    assertRect(layout.panel, 66, 8, 1366, 884, "panel")
    XCTAssertEqual(layout.column.minX, 349)
    XCTAssertEqual(layout.column.width, 800)
    assertRect(layout.periodBar, 349, 32, 800, 32, "period-bar")
    assertRect(layout.newInvoice, 1109, 33, 40, 30, "new-invoice")
    // The design's own: a pill is 36 wide round an icon, and the web's were 38.
    assertRect(layout.viewToggle, 349, 485, 114, 32, "view-toggle")
    assertRect(layout.filter, 471, 485, 42, 32, "filter-button")
    assertRect(layout.search, 521, 485, 628, 32, "search-field")
    // The web's rail has seven items, the first at 306. The Design System's is an eighth, so all sit half a step (21) higher.
    assertRect(layout.railItem(.home), 15, 285, 36, 36, "rail-item 1")
    assertRect(layout.railItem(.products), 15, 537, 36, 36, "rail-item 7")
    assertRect(layout.railItem(.designSystem), 15, 579, 36, 36, "rail-item 8")
    assertRect(layout.avatar, 21, 855, 24, 24, "avatar")
  }

  func testColumnStaysCentredInThePanel() {
    let layout = PageLayout(viewport: CGSize(width: 1200, height: 800))
    XCTAssertEqual(layout.column.midX, layout.panel.midX, accuracy: 0.5)
  }
}

/// Fixed-width text, so width rules can be checked without fonts: every character is 6 pt.
private final class FixedMeasurer: TextMeasuring {
  func width(of text: String, role: FontRole, sizePt: CGFloat, features: TextFeatures) -> CGFloat { CGFloat(text.count) * 6 }
}

final class PeriodBarWidthsTests: XCTestCase {
  func testBothDatesTakeTheWidestTheUnitShows() {
    let labels = PeriodLabels(trigger: "Week", dates: .range(first: "Dec 20", last: "Dec 26"))
    let widths = PeriodBarWidths.resting(for: labels, kind: .week, measurer: FixedMeasurer())
    XCTAssertEqual(widths[.unit], 24 + 20)
    XCTAssertEqual(widths[.first], 36 + 20)
    XCTAssertEqual(widths[.last], 36 + 20)
    XCTAssertEqual(widths[.to], 12 + 12)
  }

  func testMonthHasOnePill() {
    let labels = PeriodLabels(trigger: "Month", dates: .single("Dec"))
    let widths = PeriodBarWidths.resting(for: labels, kind: .month, measurer: FixedMeasurer())
    XCTAssertEqual(widths[.first], 0)
    XCTAssertEqual(widths[.to], 0)
    XCTAssertEqual(widths[.last], 18 + 20)
  }

  /// With Geist and ZeroKit's own atlas, trays come out as the design has them: 87 round Week and its caret, 81
  /// round the pager. “to” is 25, where the design rounds its 13.02 up to 26. A date is as wide as the unit's widest, where the design's fits its own text.
  @MainActor
  func testRealTextMatchesTheDesign() throws {
    let fonts = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Sources/Substrate/Resources/Fonts")
    let urls = try FileManager.default.contentsOfDirectory(at: fonts, includingPropertiesForKeys: nil)
      .filter { $0.pathExtension == "ttf" }
    GeistFonts.register(urls: urls)
    try XCTSkipUnless(GeistFonts.isRegistered, "Geist did not register")
    let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    let atlas = GlyphAtlas(device: device)

    let week = PeriodLabels(trigger: "Week", dates: .range(first: "Dec 20", last: "Dec 26"))
    let widths = PeriodBarWidths.resting(for: week, kind: .week, measurer: atlas)
    XCTAssertEqual(widths[.unit], 55)
    XCTAssertEqual(PeriodSelectScene.trigger(width: widths[.unit]).size.width, 87)
    XCTAssertEqual(widths[.first], 65)
    XCTAssertEqual(widths[.last], 65)
    XCTAssertEqual(widths[.to], 25)
    XCTAssertEqual(Tray([.group([.pill(.chevronLeft), .pill(.chevronRight)])]).size.width, 81)
  }
}

/// What a box works out goes wrong without a sound: everything still draws, somewhere else.
final class BoxTests: XCTestCase {
  private func frames(_ box: Box<String>, in rect: CGRect) -> [String: CGRect] {
    var frames: [String: CGRect] = [:]
    box.place(in: rect) { frames[$0] = $1 }
    return frames
  }

  func testARowHugsPadsAndSharesWhatIsLeft() {
    let row = Box(.row, gap: 4, [
      Box("a", size: CGSize(width: 10, height: 8)).padding(leading: 1, trailing: 3),
      Box("b").sized(width: .fill, height: .fill),
      Box("c").sized(width: .fill, height: .fixed(6)),
      Box("d", size: CGSize(width: 20, height: 10)),
    ], in: "row").padding(x: 5, y: 2)
    XCTAssertEqual(row.size, CGSize(width: 14 + 20 + 12 + 10, height: 14))
    let placed = frames(row, in: CGRect(x: 100, y: 50, width: 96, height: 34))
    XCTAssertEqual(placed["row"], CGRect(x: 100, y: 50, width: 96, height: 34))
    XCTAssertEqual(placed["a"], CGRect(x: 105, y: 63, width: 14, height: 8))
    XCTAssertEqual(placed["b"], CGRect(x: 123, y: 52, width: 20, height: 30))
    XCTAssertEqual(placed["c"], CGRect(x: 147, y: 64, width: 20, height: 6))
    XCTAssertEqual(placed["d"], CGRect(x: 171, y: 62, width: 20, height: 10))
  }

  func testAColumnAlignsAcross() {
    let column = Box(.column, gap: 2, align: .end, [Box("a", size: CGSize(width: 10, height: 5)), Box("b", size: CGSize(width: 30, height: 7))])
    XCTAssertEqual(column.size, CGSize(width: 30, height: 14))
    let placed = frames(column, in: CGRect(x: 0, y: 0, width: 30, height: 14))
    XCTAssertEqual(placed["a"], CGRect(x: 20, y: 0, width: 10, height: 5))
    XCTAssertEqual(placed["b"], CGRect(x: 0, y: 7, width: 30, height: 7))
  }
}
