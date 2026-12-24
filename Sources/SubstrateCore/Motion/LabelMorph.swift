import CoreGraphics
import Foundation
import ZeroKitCore

/// What a table's section header says: "Overdue | Previous 30 days" and its dates, if any.
struct SectionLabel: Equatable {
  var title: String
  var subtitle: String
  /// Both empty when the group has no dates.
  var start: String
  var end: String

  init(title: String, subtitle: String, start: String = "", end: String = "") {
    self.title = title
    self.subtitle = subtitle
    self.start = start
    self.end = end
  }

  init(_ group: DocGroup, days: Days) {
    title = group.title
    subtitle = group.subtitle
    start = group.range.map { Format.date($0.start, .short, days: days) } ?? ""
    end = group.range.map { Format.date($0.end, .short, days: days) } ?? ""
  }

  enum Part: CaseIterable {
    case title, subtitle, start, to, end

    var style: TextStyle {
      switch self {
      case .title, .subtitle: DocTableMetrics.sectionTitle
      case .start, .to, .end: DocTableMetrics.dateRange
      }
    }
  }

  func text(_ part: Part) -> String {
    switch part {
    case .title: title
    case .subtitle: subtitle
    case .start: start
    case .to: start.isEmpty ? "" : "to"
    case .end: end
    }
  }
}

/// A section header whose slot now holds another group (tables are slots): each of its texts
/// morphs letter by letter as a row's cells do, in the header's 11 pt line. Every part is laid out
/// from its start, where the header puts it. The web has no such
/// change (its sections belong to groups); this follows the slot rule that all text morphs.
struct LabelMorph {
  /// The header's line box.
  static let boxHeight: CGFloat = 11

  private(set) var label: SectionLabel
  private(set) var parts: [SectionLabel.Part: LetterMorph] = [:]

  init(_ label: SectionLabel) { self.label = label }

  mutating func show(_ new: SectionLabel, animate: Bool, measurer: TextMeasuring) {
    guard new != label else { return }
    let old = label
    label = new
    for part in SectionLabel.Part.allCases {
      let to = new.text(part)
      let from = parts[part]?.to ?? old.text(part)
      if !animate || from == to {
        parts[part] = nil
      } else {
        parts[part] = LetterMorph(from: from, to: to, style: part.style, boxHeight: Self.boxHeight,
                                  rightAligned: false, measurer: measurer)
      }
    }
  }

  var isMoving: Bool { !parts.isEmpty }

  mutating func advance(dtMs: Double) -> Bool {
    for part in Array(parts.keys) {
      parts[part]!.advance(dtMs: dtMs)
      if parts[part]!.isDone { parts[part] = nil }
    }
    return isMoving
  }
}
