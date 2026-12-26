import CoreGraphics
import XCTest
import ZeroKitMotion
import ZeroKitCore
@testable import SubstrateCore

/// Every character is 6 pt wide.
private final class SixPoint: TextMeasuring {
  func width(of text: String, role: FontRole, sizePt: CGFloat, features: TextFeatures) -> CGFloat {
    CGFloat(text.count) * 6
  }
}

final class LetterMorphTests: XCTestCase {
  func testTheSharedStartStaysStill() {
    let m = LetterMorph(from: "Dec 18th", to: "Dec 15th", style: DocTableMetrics.primary, boxHeight: 10,
                        rightAligned: false, measurer: SixPoint())
    XCTAssertEqual(m.kept, "Dec 1")
    XCTAssertEqual(m.old, "8th")
    XCTAssertEqual(m.oldX, 30)
    XCTAssertEqual(m.letters.map(\.text), ["5", "t", "h"])
    XCTAssertEqual(m.letters.first?.x, 30)
  }

  func testEndAlignedTextMorphsWholeWhenItsWidthChanges() {
    let m = LetterMorph(from: "Dec 8th", to: "Dec 18th", style: DocTableMetrics.primary, boxHeight: 10,
                        rightAligned: true, measurer: SixPoint())
    XCTAssertEqual(m.kept, "")
    XCTAssertEqual(m.oldX, -42)
    XCTAssertEqual(m.startX, -48)
    XCTAssertEqual(m.letters.count, 8)
  }

  func testLettersRiseIntoPlaceAndTheOldLeaves() {
    var m = LetterMorph(from: "$620.00", to: "$180.00", style: DocTableMetrics.primary, boxHeight: 10,
                        rightAligned: false, measurer: SixPoint())
    XCTAssertEqual(m.letterOffset(0), m.travel, "new letters start below the line")
    XCTAssertEqual(m.oldOffset, 0)
    var frames = 0
    while !m.isDone, frames < 1000 {
      m.advance(dtMs: 1000 / 120)
      frames += 1
    }
    XCTAssertTrue(m.isDone)
    XCTAssertEqual(m.oldOffset, -m.travel)
    for i in m.letters.indices { XCTAssertEqual(m.letterOffset(i), 0, accuracy: 0.01) }
  }
}

final class ColumnFitTests: XCTestCase {
  /// The app's own values, which are in its file.
  override func setUpWithError() throws { try MotionLibrary.shared.loadDefaultFile() }

  private func tracks(_ client: CGFloat) -> TableTracks? {
    TableTracks(content: [.client: client, .amount: 60, .paid: 50, .status: 80, .issued: 90], available: 800)
  }

  func testTheFirstFitIsAtOnceAndANewOneSettles() {
    var fit = ColumnFit()
    fit.settle(on: tracks(200), reduceMotion: false)
    XCTAssertEqual(fit.applied, ColumnLayout(tracks(200)!))
    XCTAssertFalse(fit.isSettling)
    fit.settle(on: tracks(120), reduceMotion: false)
    XCTAssertTrue(fit.isSettling)
    XCTAssertEqual(fit.applied?.widths[.client], tracks(200)!.widths[.client], "moves from the next frame")
    var t = 0.0
    while fit.advance(dtMs: 1000 / 120) { t += 1000 / 120 }
    XCTAssertEqual(t, 300, accuracy: 17)
    XCTAssertEqual(fit.applied, ColumnLayout(tracks(120)!))
  }

  func testReducedMotionFitsAtOnce() {
    var fit = ColumnFit()
    fit.settle(on: tracks(200), reduceMotion: true)
    fit.settle(on: tracks(120), reduceMotion: true)
    XCTAssertFalse(fit.isSettling)
    XCTAssertEqual(fit.applied, ColumnLayout(tracks(120)!))
  }
}

final class DustTests: XCTestCase {
  private func clearLine(seed: UInt64 = 1) -> Dust {
    Dust(strokes: Dust.clearLine.strokes, width: Dust.clearLine.width, scale: 2, duration: Dust.clearDuration,
         seed: seed)
  }

  func testItStartsAsTheLineAndIsGoneWithinItsDuration() {
    var dust = clearLine()
    var specks = 0
    dust.forEachSpeck { p, opacity in
      specks += 1
      XCTAssertEqual(opacity, 1)
      XCTAssertLessThanOrEqual(abs(p.y), 0.75)
    }
    XCTAssertEqual(specks, 18 * 3, "one per device pixel: 8.5 pt long, 1.5 pt thick at 2x")
    var t = 0.0
    while dust.advance(dtMs: 1000 / 120) { t += 1000 / 120 }
    XCTAssertLessThanOrEqual(t, Dust.clearDuration)
    XCTAssertFalse(dust.isAlive)
  }

  func testTheSameSeedDrawsTheSameDust() {
    var a = clearLine(), b = clearLine()
    for _ in 0..<30 {
      a.advance(dtMs: 8)
      b.advance(dtMs: 8)
    }
    var pa: [CGPoint] = [], pb: [CGPoint] = []
    a.forEachSpeck { p, _ in pa.append(p) }
    b.forEachSpeck { p, _ in pb.append(p) }
    XCTAssertEqual(pa, pb)
  }
}

final class ColumnFadeTests: XCTestCase {
  func testAColumnLeavingOnAResizeNarrowsAndFades() throws {
    let content: [DocColumn: CGFloat] = [.client: 200, .amount: 60, .paid: 50, .status: 80, .issued: 90]
    let wide = try XCTUnwrap(TableTracks(content: content, available: 800))
    let narrow = try XCTUnwrap(TableTracks(content: content, available: 520))
    XCTAssertNotEqual(Set(wide.shown), Set(narrow.shown), "the narrow room drops a column")
    let leaving = try XCTUnwrap(Set(wide.shown).subtracting(narrow.shown).first)
    var fit = ColumnFit()
    fit.settle(on: wide, reduceMotion: false)
    fit.refit(to: narrow, reduceMotion: false)
    XCTAssertTrue(fit.isSettling)
    for _ in 0..<12 { _ = fit.advance(dtMs: 1000 / 120) }
    let mid = try XCTUnwrap(fit.applied)
    let fade = mid.opacity(leaving)
    XCTAssertGreaterThan(fade, 0)
    XCTAssertLessThan(fade, 1)
    while fit.advance(dtMs: 1000 / 120) {}
    XCTAssertNil(fit.applied?.widths[leaving])
  }
}

final class LabelMorphTests: XCTestCase {
  private let overdue = SectionLabel(title: "Overdue", subtitle: "Previous 30 days", start: "Nov 20", end: "Dec 19")
  private let results = SectionLabel(title: "Results", subtitle: "5 matches")

  func testEveryChangedTextMorphsAndTheDatesLeave() {
    var morph = LabelMorph(overdue)
    morph.show(results, animate: true, measurer: SixPoint())
    XCTAssertEqual(Set(morph.parts.keys), [.title, .subtitle, .start, .to, .end])
    XCTAssertEqual(morph.parts[.to]?.from, "to")
    XCTAssertEqual(morph.parts[.end]?.to, "")
    var t = 0.0
    while morph.advance(dtMs: 1000 / 120) { t += 1000 / 120 }
    XCTAssertLessThan(t, 1500)
    XCTAssertEqual(morph.label, results)
  }

  func testUnchangedOrStillSwitchesAtOnce() {
    var morph = LabelMorph(overdue)
    morph.show(overdue, animate: true, measurer: SixPoint())
    XCTAssertFalse(morph.isMoving)
    morph.show(results, animate: false, measurer: SixPoint())
    XCTAssertFalse(morph.isMoving)
    XCTAssertEqual(morph.label, results)
  }
}
