import CoreGraphics
import Metal
import XCTest
import ZeroKitCore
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
    assertRect(layout.viewToggle, 349, 485, 120, 32, "view-toggle")
    assertRect(layout.filter, 477, 485, 44, 32, "filter-button")
    assertRect(layout.search, 529, 485, 620, 32, "search-field")
    assertRect(layout.railItem(.home), 15, 306, 36, 36, "rail-item 1")
    assertRect(layout.railItem(.products), 15, 558, 36, 36, "rail-item 7")
    assertRect(layout.avatar, 21, 855, 24, 24, "avatar")
  }

  func testColumnStaysCentredInThePanel() {
    let layout = PageLayout(viewport: CGSize(width: 1200, height: 800))
    XCTAssertEqual(layout.column.midX, layout.panel.midX, accuracy: 0.5)
  }

  func testPagerMatchesTheWeb() {
    XCTAssertEqual(PeriodBarMetrics.pagerWidth, 81)
  }
}

/// Fixed-width text, so width rules can be checked without fonts: every character is 6 pt.
private final class FixedMeasurer: TextMeasuring {
  func width(of text: String, role: FontRole, sizePt: CGFloat, features: TextFeatures) -> CGFloat { CGFloat(text.count) * 6 }
}

final class PeriodBarWidthsTests: XCTestCase {
  func testWeekWidthsFollowTheWebRules() {
    let labels = PeriodLabels(trigger: "Week", dates: .range(first: "Dec 20", last: "Dec 26"))
    let widths = PeriodBarWidths.resting(for: labels, kind: .week, measurer: FixedMeasurer())
    XCTAssertEqual(widths.trigger, 3 + (24 + 10) + 10 + 26 + 3) // inset, label, row padding, icon slot, inset
    XCTAssertEqual(widths.first, 36 + 22, "sized by the widest sizer, all 6 characters here")
    XCTAssertEqual(widths.to, 12 + 12)
    XCTAssertEqual(widths.tray, 3 + 58 + 24 + 58 + 3)
    XCTAssertEqual(widths.triggerPill, 44)
  }

  func testMonthHasOnePill() {
    let labels = PeriodLabels(trigger: "Month", dates: .single("Dec"))
    let widths = PeriodBarWidths.resting(for: labels, kind: .month, measurer: FixedMeasurer())
    XCTAssertEqual(widths.first, 0)
    XCTAssertEqual(widths.to, 0)
    XCTAssertEqual(widths.last, 18 + 22)
    XCTAssertEqual(widths.tray, 3 + 40 + 3)
  }

  /// With Geist and ZeroKit's own atlas, the bar's resting widths equal the web's boxes
  /// (`reference/web/rest-boxes.json`): period-date 68, "to" 26, period-dates 168. The trigger is
  /// the playground's glass select (`glass-select.css`): its closed Week shell is 87, the pill 55.
  func testRealTextMatchesTheWebBoxes() throws {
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
    XCTAssertEqual(widths.trigger, 87)
    XCTAssertEqual(widths.triggerPill, 55, "glass-select-pill")
    XCTAssertEqual(widths.first, 68)
    XCTAssertEqual(widths.last, 68)
    XCTAssertEqual(widths.to, 26)
    XCTAssertEqual(widths.tray, 168)
  }
}
