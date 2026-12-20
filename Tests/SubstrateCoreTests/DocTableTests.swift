import Metal
import XCTest
import ZeroKitCore
@testable import SubstrateCore

/// The list's data, groups and geometry against the web reference (`reference/web/rest-boxes.json`,
/// captured on the reference clock: Dec 20, 2026, 12:00 local).
final class DocTableTests: XCTestCase {
  private let now: Date = {
    PeriodCalendar.calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 12))!
  }()

  private func referenceGroups() -> (Days, [DocGroup]) {
    let days = Days(now: now)
    let docs = DocSeed.load(days: days)
    return (days, DocGrouping.groups(docs, period: .week, anchor: now, search: "", days: days))
  }

  func testGroupsMatchTheWeb() {
    let (days, groups) = referenceGroups()
    XCTAssertEqual(groups.map(\.title), ["Overdue", "Week", "Due"])
    XCTAssertEqual(groups.map(\.subtitle), ["Previous 30 days", "7 days", "Following 3 weeks"])
    XCTAssertEqual(groups.map(\.limit), [3, 5, 5])
    let overdue = groups[0]
    XCTAssertEqual(overdue.range, DayRange(start: "2026-11-20", end: "2026-12-19"))
    XCTAssertEqual(Format.date(groups[2].range!.end, .short, days: days), "Jan 16, 2027")

    let rows = overdue.docs.prefix(3)
    XCTAssertEqual(rows.map(\.name), ["Juniper Supply", "Redwood Partners", "Wildflower Studio"])
    XCTAssertEqual(rows.map(\.number), ["26-0417", "26-0158", "26-0473"])
    XCTAssertEqual(rows.map(\.cells.amount), ["$620.00", "$1,480.00", "$480.00"])
    XCTAssertEqual(rows.map(\.cells.items), ["3 Items", "5 Items", "4 Items"])
    XCTAssertEqual(rows.map(\.cells.paid), ["0%", "0%", "0%"])
    XCTAssertEqual(rows.map(\.cells.status), ["Overdue", "Overdue", "Overdue"])
    XCTAssertEqual(rows.map(\.cells.issued), ["Nov 20th", "Dec 15th", "Dec 12th"])
    XCTAssertEqual(rows.map(\.cells.note), ["Reminded yesterday", "Edited 2 hours ago", "2 days overdue"])
  }

  func testSortCyclesAndKeepsTies() {
    XCTAssertEqual(DocSort.next(after: nil, pressing: .amount), DocSort(key: .amount, direction: .ascending))
    let up = DocSort(key: .amount, direction: .ascending)
    XCTAssertEqual(DocSort.next(after: up, pressing: .amount), DocSort(key: .amount, direction: .descending))
    XCTAssertNil(DocSort.next(after: DocSort(key: .amount, direction: .descending), pressing: .amount))
    let docs = referenceGroups().1[0].docs
    let ascending = docs.sorted(by: up).map(\.amount)
    XCTAssertEqual(ascending, ascending.sorted())
  }

  func testGroupFramesMatchTheWeb() {
    let layout = PageLayout(viewport: PageLayout.referenceViewport)
    let top = ListLayout.top(layout)
    XCTAssertEqual(top, 549)
    let first = GroupFrame(top: top, width: layout.column.width, x: layout.column.minX, rows: 3, hasMore: true)
    XCTAssertEqual(first.label, CGRect(x: 349, y: 549, width: 800, height: 19))
    XCTAssertEqual(first.headerRow, CGRect(x: 352, y: 583, width: 794, height: 30))
    XCTAssertEqual(first.card, CGRect(x: 352, y: 615, width: 794, height: 160))
    XCTAssertEqual(first.row(0), CGRect(x: 354, y: 617, width: 790, height: 52))
    XCTAssertEqual(first.more, CGRect(x: 352, y: 778, width: 794, height: 28))
    XCTAssertEqual(first.tray, CGRect(x: 349, y: 580, width: 800, height: 229))
    XCTAssertEqual(first.height, 292)
    XCTAssertEqual(first.tracksX, 384)
    XCTAssertEqual(first.available, 790)
  }

  func testToolbarSticksAndSectionsPin() {
    let viewport = PageLayout.referenceViewport
    XCTAssertEqual(PageLayout(viewport: viewport, scrollY: 300).toolbarControlsY, 185)
    // The toolbar reaches the panel's top edge at 453 and the first section's pin with it.
    let stuck = PageLayout(viewport: viewport, scrollY: 520)
    XCTAssertEqual(stuck.toolbarControlsY, 32)
    XCTAssertEqual(stuck.toolbar, CGRect(x: 349, y: 8, width: 800, height: 88))
    XCTAssertEqual(stuck.pinLine, 96)
    XCTAssertEqual(stuck.periodBar.minY, 32 - 520)

    let top = ListLayout.top(stuck)
    XCTAssertEqual(top, 29)
    let frame = GroupFrame(top: top, width: 800, x: 349, rows: 3, hasMore: true, pinLine: stuck.pinLine)
    XCTAssertEqual(frame.pinOffset, 67)
    XCTAssertEqual(frame.label.minY, 96)
    XCTAssertEqual(frame.headerRow.minY, 130)
    XCTAssertEqual(frame.card.minY, 162)
    XCTAssertEqual(frame.card.maxY, top + 66 + 160, "the card's foot scrolls")
    XCTAssertEqual(frame.row(1).minY, top + 66 + 2 + 52, "rows scroll freely")
    // With only the last row left the section lets go.
    let gone = GroupFrame(top: -200, width: 800, x: 349, rows: 3, hasMore: true, pinLine: 96)
    XCTAssertEqual(gone.pinOffset, 104)
    XCTAssertEqual(gone.label.minY, -96)
  }

  func testFittingDropsColumnsByPriority() throws {
    let content: [DocColumn: CGFloat] = [.client: 173, .amount: 94, .paid: 73, .status: 100, .issued: 132]
    let roomy = try XCTUnwrap(TableTracks(content: content, available: 790))
    XCTAssertEqual(roomy.gap, 36)
    XCTAssertTrue(roomy.hidden.isEmpty)
    // 716 of room needs 572 + 32; at 600 Paid (priority 5) goes first, then Issued.
    let tight = try XCTUnwrap(TableTracks(content: content, available: 600))
    XCTAssertEqual(tight.hidden, [.paid])
    let tighter = try XCTUnwrap(TableTracks(content: content, available: 480))
    XCTAssertEqual(tighter.hidden, [.paid, .issued])
    XCTAssertEqual(tighter.shown.reduce(0) { $0 + tighter.widths[$1]! }, 480 - 30 - 44)
  }

  func testRealTextFitsColumnsLikeTheWeb() throws {
    let fonts = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Sources/Substrate/Resources/Fonts")
    let urls = try FileManager.default.contentsOfDirectory(at: fonts, includingPropertiesForKeys: nil)
      .filter { $0.pathExtension == "ttf" }
    GeistFonts.register(urls: urls)
    try XCTSkipUnless(GeistFonts.isRegistered, "Geist did not register")
    let atlas = GlyphAtlas(device: try XCTUnwrap(MTLCreateSystemDefaultDevice()))

    let groups = referenceGroups().1
    func tracks(_ group: DocGroup) throws -> [CGFloat] {
      let shown = Array(group.docs.prefix(group.limit ?? .max))
      let fit = try XCTUnwrap(TableTracks(content: DocTableMetrics.contentWidths(shown, measurer: atlas), available: 790))
      return DocColumn.allCases.map { fit.widths[$0] ?? 0 }
    }
    // The `.doc-th` boxes, less the end headers' reach (32 before Client, 46 after Issued).
    XCTAssertEqual(try tracks(groups[0]), [209, 130, 109, 136, 132])
    XCTAssertEqual(try tracks(groups[1]), [205, 128, 120, 133, 130])
  }
}
