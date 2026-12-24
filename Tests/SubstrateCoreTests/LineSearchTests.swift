import XCTest
@testable import ZeroKitCore

/// `TextWrap.pretty` breaks lines with a port of Good Rag's search, made faster by skipping what can't win. A mistake
/// in what it skips gives lines that are a little worse and look fine, so this holds it to Good Rag's own answers.
/// The settings and the answers are from Good Rag at `docs/zerokit/LICENSE-GOOD-RAG`.
final class LineSearchTests: XCTestCase {
  private enum Strength { case meticulous, natural }

  private static func settings(_ strength: Strength) -> RagSettings {
    RagSettings {
      let isNatural = strength == .natural
      $0.trackingLimit = isNatural ? 0.01 : 0.02
      $0.wordSpacingLimit = isNatural ? 0.1 : 0.2
      $0.dent = isNatural ? 3 : 8
      $0.spacing = isNatural ? 80 : 24
      $0.jump = isNatural ? 60 : 110
      $0.article = 25
      $0.preposition = isNatural ? 14 : 5
      $0.medium = isNatural ? 4 : 1
      $0.name = isNatural ? 10 : 4
      $0.narrow = 1.5
      $0.matchesLastLine = false
    }
  }

  func testFindsGoodRagsLines() throws {
    let search = LineSearch()
    for item in Self.cases {
      let words = item.text.split(separator: " ").map(String.init)
      XCTAssertEqual(words.count, item.widths.count)
      var pieces = LinePieces()
      for i in words.indices {
        let hasSpace = i + 1 < words.count
        pieces.append(start: i, width: Double(item.widths[i]) / 1000, space: hasSpace ? 3.75 : 0, letters: words[i].unicodeScalars.count,
                      spaces: hasSpace ? 1 : 0, join: LineBonds.after(words, i))
      }
      for answer in item.answers {
        let lines = try XCTUnwrap(search.solve(pieces, width: answer.width - 1, em: 15, settings: Self.settings(answer.strength),
                                               safety: 0.4, countsLastLetter: true))
        let place = "\(answer.strength) at \(answer.width): \(item.text.prefix(40))"
        // Good Rag's own search now and then misses the cheapest lines, so ours may cost less, but never more.
        XCTAssertLessThanOrEqual(search.cost, answer.cost + 1e-5, place)
        if search.cost > answer.cost - 1e-5 { XCTAssertEqual(lines.map(\.to), answer.ends, place) }
      }
    }
  }

  private struct Case {
    let text: String
    /// Each word's width, in thousandths of a point.
    let widths: [Int]
    /// The column's width, what its lines cost, and the word each line ends before.
    let answers: [(strength: Strength, width: Double, cost: Double, ends: [Int])]
    init(_ text: String, _ widths: [Int], _ answers: [(strength: Strength, width: Double, cost: Double, ends: [Int])]) {
      (self.text, self.widths, self.answers) = (text, widths, answers)
    }
  }

  private static let cases = [
    Case(
      "Invoices move through four states, and each one asks something different of you. A draft can still be changed by anyone on the team, so nothing is final until you send it. Once it is sent, the client sees exactly what you see, and any change after that becomes a new version with its own date.",
      [56055, 37260, 53460, 28020, 45315, 25665, 33405, 25395, 31725, 72495, 56775, 14070, 27750, 10020, 33360, 25170, 24360, 17190, 59295, 16605, 49470, 17160, 22590, 38490, 16245, 52140, 11310, 29760, 29895, 24735, 33375, 12330, 36075, 8940, 11310, 33300, 22590, 37770, 31980, 49275, 34095, 24735, 27345, 25665, 24465, 50520, 32970, 27600, 62565, 8265, 28860, 49320, 29550, 16500, 28860, 33360],
      [
        (.meticulous, 240, 1088.548524, [5, 10, 17, 23, 30, 38, 44, 50, 56]),
        (.natural, 240, 1280.063790, [5, 10, 18, 24, 31, 39, 45, 51, 56]),
        (.meticulous, 440, 61.251562, [10, 24, 39, 51, 56]),
        (.natural, 440, 126.987565, [10, 23, 38, 49, 56]),
      ]),
    Case(
      "When a payment arrives we match it to the oldest open invoice for that client. If the amount covers more than one invoice, the rest is carried over and applied in the order they were due. You can undo a match at any time, and the client is never told about it.",
      [39360, 8265, 59820, 45750, 20310, 42915, 8940, 14235, 22590, 42705, 34200, 48015, 19395, 27600, 41160, 9270, 22590, 52245, 45060, 34920, 31125, 25395, 51030, 22590, 26580, 11310, 47475, 29820, 25665, 50415, 12465, 22590, 36255, 30270, 33660, 28530, 24660, 25170, 34530, 8265, 42915, 13395, 24465, 33795, 25665, 22590, 37770, 11310, 38175, 27000, 39450, 12330],
      [
        (.meticulous, 270, 300.134208, [6, 14, 20, 27, 34, 41, 49, 52]),
        (.natural, 270, 320.703141, [6, 14, 20, 27, 34, 41, 49, 52]),
        (.meticulous, 470, 23.525354, [14, 27, 42, 52]),
        (.natural, 470, 36.895488, [14, 27, 41, 52]),
      ]),
    Case(
      "The heat map shows money in and money due for every day of the year. Darker days moved more money. Hover over a day to see what happened, or swipe sideways to travel through the months. Days with nothing on them stay empty, because an empty day is worth noticing too.",
      [24780, 30405, 30135, 44100, 46050, 12465, 25665, 46050, 25515, 19395, 37320, 24735, 14070, 22590, 32145, 46050, 32145, 46035, 34920, 48165, 40365, 29820, 8265, 24735, 14235, 24330, 34095, 71325, 14130, 40500, 63300, 14235, 38940, 53460, 22590, 54525, 33930, 29550, 52140, 17160, 35595, 29040, 45495, 57945, 16920, 43380, 24735, 11310, 39630, 55065, 25695],
      [
        (.meticulous, 300, 106.053897, [8, 17, 26, 33, 40, 48, 51]),
        (.natural, 300, 119.990967, [8, 17, 26, 33, 40, 48, 51]),
        (.meticulous, 500, 29.218127, [15, 28, 41, 51]),
        (.natural, 500, 41.364227, [15, 28, 40, 51]),
      ]),
    Case(
      "Everything you change here is saved on this Mac first and then sent to the rest of your team. If you lose the connection you can keep working, and the changes will be sent when it comes back. Nobody will see half of an edit, and nothing is ever lost because two people were typing at once.",
      [73125, 24735, 50520, 30300, 11310, 40605, 17160, 25575, 29370, 27390, 25665, 31155, 29910, 14235, 22590, 26580, 14070, 30420, 38490, 9270, 24735, 28425, 22590, 75750, 24735, 25170, 33555, 57885, 25665, 22590, 58170, 23505, 17190, 29910, 37650, 8940, 45525, 36765, 53490, 23505, 24330, 26400, 14070, 16920, 29220, 25665, 52140, 11310, 29640, 25590, 57945, 26220, 46665, 33660, 43395, 13395, 36450],
      [
        (.meticulous, 330, 108.580730, [9, 21, 29, 38, 48, 57]),
        (.natural, 330, 252.847664, [8, 18, 27, 35, 45, 53, 57]),
        (.meticulous, 530, 19.635184, [16, 31, 48, 57]),
        (.natural, 530, 43.281397, [16, 31, 47, 57]),
      ]),
    Case(
      "Reminders are sent on the morning they are due, in the time zone of the person who receives them. We will never send more than one in a single day, and we stop as soon as the invoice is paid. If a client answers a reminder, the answer goes to you and not to us.",
      [73440, 21705, 29910, 17160, 22590, 56325, 30270, 21705, 28530, 12465, 22590, 30780, 33000, 14070, 22590, 46935, 29265, 56880, 38610, 21990, 23505, 38175, 33375, 34920, 31125, 25395, 12465, 8265, 41175, 26850, 25665, 20310, 30360, 15975, 33255, 15975, 22590, 48015, 11310, 32580, 9270, 8265, 37770, 57210, 8265, 63540, 22590, 50010, 33270, 14235, 24735, 25665, 22560, 14235, 19290],
      [
        (.meticulous, 360, 56.784750, [10, 20, 32, 44, 55]),
        (.natural, 360, 76.454459, [10, 20, 32, 44, 55]),
        (.meticulous, 560, 28.595081, [16, 32, 48, 55]),
        (.natural, 560, 39.186704, [16, 32, 48, 55]),
      ]),
    Case(
      "Deleting a client removes their contact details, but it keeps the invoices you have already sent, since most countries ask you to hold on to them for several years. You can export all of them as a single file before you go ahead. This cannot be undone after 30 days.",
      [57675, 8265, 37770, 58260, 31875, 52125, 48855, 22860, 8940, 41205, 22590, 55665, 24735, 32535, 50625, 33300, 36390, 34650, 63990, 24675, 24735, 14235, 29895, 17160, 14235, 35595, 19395, 48810, 40245, 24660, 25170, 43845, 15975, 14070, 35595, 15975, 8265, 41175, 21165, 43950, 24735, 17355, 45270, 27765, 47430, 17190, 51330, 32970, 19140, 35160],
      [
        (.meticulous, 390, 54.934104, [9, 18, 29, 41, 50]),
        (.natural, 390, 71.954150, [9, 18, 29, 41, 50]),
        (.meticulous, 590, 18.629144, [15, 33, 50]),
        (.natural, 590, 77.579741, [14, 29, 46, 50]),
      ]),
    Case(
      "She left the studio with a box of letters, and the keys to the house on the hill. Nobody had been inside since the spring, and the rooms still smelled of paint and oranges. In the kitchen there was a table for twelve, a map of the coast, and a note that said only that the water was good.",
      [26730, 23085, 22590, 42345, 29550, 8265, 25395, 14070, 46200, 25665, 22590, 31605, 14235, 22590, 41520, 17160, 22590, 23310, 53490, 25665, 34020, 40635, 36390, 22590, 45870, 25665, 22590, 42750, 24360, 53925, 14070, 34875, 25665, 58110, 12855, 22590, 50355, 35940, 27930, 8265, 35055, 19395, 48690, 8265, 30135, 14070, 22590, 41490, 25665, 8265, 30735, 27600, 28440, 28635, 27600, 22590, 39060, 27930, 37590],
      [
        (.meticulous, 420, 128.036263, [14, 25, 37, 51, 59]),
        (.natural, 420, 114.724525, [14, 25, 37, 51, 59]),
        (.meticulous, 620, 32.881300, [19, 35, 54, 59]),
        (.natural, 620, 52.281376, [19, 35, 54, 59]),
      ]),
    Case(
      "Designers spend a surprising amount of time getting this right. A little less space here, a different line break there. Moving one word can throw off an entire paragraph. Multiply that by a few hundred pages, and what seems like a minor detail becomes hours of meticulous work.",
      [68640, 42150, 8265, 67725, 52245, 14070, 30780, 48075, 25575, 34815, 10020, 29670, 27630, 41265, 33315, 8265, 56775, 24585, 39330, 38955, 50310, 25395, 34350, 25170, 39645, 18390, 16920, 39270, 73155, 54675, 27600, 16605, 8265, 25590, 56940, 45000, 25665, 34095, 44955, 23760, 8265, 39480, 38130, 62565, 38490, 14070, 75390, 37140],
      [
        (.meticulous, 450, 47.165227, [10, 22, 34, 44, 48]),
        (.natural, 450, 54.226443, [10, 22, 34, 44, 48]),
        (.meticulous, 240, 1215.980494, [4, 9, 16, 21, 28, 34, 39, 45, 48]),
        (.natural, 240, 2186.387572, [4, 10, 17, 23, 29, 35, 41, 46, 48]),
      ]),
    Case(
      "Your subscription renews on December 16 and the price stays the same for another year. You can change the plan, add people, or cancel at any time from this page, and we will only charge you for the days you used. Receipts are sent to the address on your account.",
      [30345, 84285, 49620, 17160, 70980, 14505, 25665, 22590, 33975, 36450, 22590, 37455, 19395, 53010, 32145, 24660, 25170, 50520, 22590, 32790, 25875, 49680, 14130, 45375, 13395, 24465, 30780, 32160, 25575, 37350, 25665, 20310, 23505, 28635, 47070, 24735, 19395, 22590, 32145, 24735, 36330, 60135, 21705, 29910, 14235, 22590, 54765, 17160, 30420, 58710],
      [
        (.meticulous, 480, 14.975153, [12, 26, 41, 50]),
        (.natural, 480, 26.690690, [12, 26, 41, 50]),
        (.meticulous, 270, 384.071870, [5, 13, 20, 28, 36, 44, 50]),
        (.natural, 270, 510.531889, [5, 13, 20, 28, 36, 44, 50]),
      ]),
    Case(
      "A good interface disappears when you use it. The type is easy to read, the controls are where your hand expects them, and nothing moves unless it has a reason to. Most of the work that goes into it is invisible, and that is the point. You only notice it when some of it is missing.",
      [10020, 34575, 60660, 75315, 37650, 24735, 24540, 12330, 24780, 30615, 11310, 32130, 14235, 33675, 22590, 55875, 21705, 42435, 30420, 34230, 54030, 38610, 25665, 52140, 44910, 44745, 8940, 24540, 8265, 46545, 17250, 34680, 14070, 22590, 34425, 27600, 33270, 26100, 8940, 11310, 58560, 25665, 27600, 11310, 22590, 38355, 24660, 28635, 42285, 8940, 37650, 37485, 14070, 8940, 11310, 56085],
      [
        (.meticulous, 510, 37.472782, [15, 27, 44, 56]),
        (.natural, 510, 43.356454, [15, 27, 44, 56]),
        (.meticulous, 300, 125.215601, [7, 17, 24, 34, 44, 53, 56]),
        (.natural, 300, 137.412632, [7, 17, 24, 34, 44, 53, 56]),
      ]),
  ]
}
