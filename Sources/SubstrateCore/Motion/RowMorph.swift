import CoreGraphics
import SubstrateMotion
import ZeroKitCore

/// The texts in a row that morph letter by letter. Second lines (number, item count, note) and
/// the avatar switch at once (`row-morph.ts` defaults: secondary "instant", avatar "none").
enum MorphCell: CaseIterable {
  case name, amount, paid, status, issued

  func text(_ doc: Doc) -> String {
    switch self {
    case .name: doc.name
    case .amount: doc.cells.amount
    case .paid: doc.cells.paid
    case .status: doc.cells.status
    case .issued: doc.cells.issued
    }
  }

  var style: TextStyle {
    switch self {
    case .name, .amount, .issued: DocTableMetrics.primary
    case .paid, .status: DocTableMetrics.inline
    }
  }

  /// The cell element's height (`.doc-primary` 10 pt; `.doc-name` adds 4 pt above and below;
  /// `.doc-inline` 13 pt).
  var boxHeight: CGFloat {
    switch self {
    case .name: 18
    case .amount, .issued: 10
    case .paid, .status: 13
    }
  }

  var isRightAligned: Bool { self == .issued }
}

/// A table row that stays where it is while the invoice in it changes (`row-morph.ts`,
/// `morph-doc-row.tsx`): its texts morph, the paid ring sweeps to the new share, and the status
/// icon shrinks away and the new one grows in. Everything else shows the new invoice at once.
struct RowMorph {
  /// The status icon's swap: out 0.1 s `cubic-bezier(0.4, 0, 1, 1)` to half size, then in on a
  /// 0.25 s spring with 0.2 bounce.
  static let statusOut = MotionTransition.tween(durationMs: 100, ease: motionCubicBezier(0.4, 0, 1, 1))
  static let statusIn = MotionTransition.springDuration(visual: 0.25, bounce: 0.2)
  static let statusScale = 0.5
  /// The ring sweeps over 0.6 s on a curve that overshoots both ways.
  static let ringSweep = MotionTransition.tween(durationMs: 600, ease: motionCubicBezier(0.41, -0.5, 0.61, 1.46))

  private(set) var docID: String
  private(set) var cells: [MorphCell: LetterMorph] = [:]
  /// The share of the amount paid the ring shows, 0 … 1.
  private(set) var ring: MotionValue
  private var ringTarget: Double
  /// The status icon on show, and the one it's swapping to.
  private(set) var tone: Doc.Tone
  private var toneTarget: Doc.Tone
  private(set) var statusOpacity = MotionValue(1)
  private(set) var statusScale = MotionValue(1)
  /// The old icon is leaving: the new one grows in once it has gone.
  private var growsIn = false

  init(_ doc: Doc) {
    docID = doc.id
    ring = MotionValue(doc.paidFraction)
    ringTarget = doc.paidFraction
    tone = doc.tone
    toneTarget = doc.tone
  }

  /// The row now shows `doc`, coming from `old`: morphing when `animate`, at once otherwise.
  mutating func show(_ doc: Doc, from old: Doc, animate: Bool, measurer: TextMeasuring) {
    guard doc.id != docID else { return }
    docID = doc.id
    for cell in MorphCell.allCases {
      let to = cell.text(doc)
      // A cell mid-morph starts again from the text it was going to.
      let from = cells[cell]?.to ?? cell.text(old)
      if !animate || from == to {
        cells[cell] = nil
      } else {
        cells[cell] = LetterMorph(from: from, to: to, style: cell.style, boxHeight: cell.boxHeight,
                                  rightAligned: cell.isRightAligned, measurer: measurer)
      }
    }
    if doc.paidFraction != ringTarget {
      ringTarget = doc.paidFraction
      if animate {
        ring.animate(to: ringTarget, with: Self.ringSweep, holdsFirstFrame: false)
      } else {
        ring.snap(to: ringTarget)
      }
    }
    if doc.tone != toneTarget {
      toneTarget = doc.tone
      if animate {
        growsIn = true
        statusOpacity.animate(to: 0, with: Self.statusOut, holdsFirstFrame: false)
        statusScale.animate(to: Self.statusScale, with: Self.statusOut, holdsFirstFrame: false)
      } else {
        growsIn = false
        tone = doc.tone
        statusOpacity.snap(to: 1)
        statusScale.snap(to: 1)
      }
    }
  }

  var isMoving: Bool {
    !cells.isEmpty || ring.isAnimating || statusOpacity.isAnimating || statusScale.isAnimating || growsIn
  }

  /// Advances everything. Returns whether anything still moves.
  mutating func advance(dtMs: Double) -> Bool {
    for cell in Array(cells.keys) {
      cells[cell]!.advance(dtMs: dtMs)
      if cells[cell]!.isDone { cells[cell] = nil }
    }
    ring.advance(dtMs: dtMs)
    statusOpacity.advance(dtMs: dtMs)
    statusScale.advance(dtMs: dtMs)
    // The old icon has gone: the new one grows in.
    if growsIn, !statusOpacity.isAnimating {
      growsIn = false
      tone = toneTarget
      statusOpacity.animate(to: 1, with: Self.statusIn, holdsFirstFrame: false)
      statusScale.animate(to: 1, with: Self.statusIn, holdsFirstFrame: false)
    }
    return isMoving
  }
}
