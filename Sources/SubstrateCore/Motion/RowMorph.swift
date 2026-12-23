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

/// A status icon giving way to another (or to itself, played again): it shrinks away, out 0.1 s
/// `cubic-bezier(0.4, 0, 1, 1)` to half size, then the new one grows in on a 0.25 s spring with 0.2
/// bounce.
struct StatusSwap {
  static var out: MotionTransition { AppMotion.statusOut.transition }
  static var `in`: MotionTransition { AppMotion.statusIn.transition }
  static var hiddenScale: Double { AppTokens.DocRow.statusScale.value }

  /// The icon on show, and the one it's swapping to.
  private(set) var tone: Doc.Tone
  private(set) var target: Doc.Tone
  private(set) var opacity = MotionValue(1)
  private(set) var scale = MotionValue(1)
  /// The old icon is leaving: the new one grows in once it has gone.
  private var growsIn = false

  init(_ tone: Doc.Tone) {
    self.tone = tone
    target = tone
  }

  mutating func show(_ new: Doc.Tone, animate: Bool) {
    target = new
    growsIn = animate
    if animate {
      opacity.animate(to: 0, with: Self.out, holdsFirstFrame: false)
      scale.animate(to: Self.hiddenScale, with: Self.out, holdsFirstFrame: false)
    } else {
      tone = new
      opacity.snap(to: 1)
      scale.snap(to: 1)
    }
  }

  var isMoving: Bool { opacity.isAnimating || scale.isAnimating || growsIn }

  /// Returns whether it still moves.
  @discardableResult
  mutating func advance(dtMs: Double) -> Bool {
    opacity.advance(dtMs: dtMs)
    scale.advance(dtMs: dtMs)
    // The old icon has gone: the new one grows in.
    if growsIn, !opacity.isAnimating {
      growsIn = false
      tone = target
      opacity.animate(to: 1, with: Self.in, holdsFirstFrame: false)
      scale.animate(to: 1, with: Self.in, holdsFirstFrame: false)
    }
    return isMoving
  }
}

/// A table row that stays where it is while the invoice in it changes (`row-morph.ts`,
/// `morph-doc-row.tsx`): its texts morph, the paid ring sweeps to the new share, and the status
/// icon shrinks away and the new one grows in. Everything else shows the new invoice at once.
struct RowMorph {
  /// The ring sweeps over 0.6 s on a curve that overshoots both ways.
  static var ringSweep: MotionTransition { AppMotion.ringSweep.transition }

  /// The invoice it shows, or is morphing to.
  private(set) var doc: Doc
  private(set) var cells: [MorphCell: LetterMorph] = [:]
  /// The share of the amount paid the ring shows, 0 … 1.
  private(set) var ring: MotionValue
  private var ringTarget: Double
  private var status: StatusSwap
  /// The status icon on show.
  var tone: Doc.Tone { status.tone }
  var statusOpacity: MotionValue { status.opacity }
  var statusScale: MotionValue { status.scale }

  init(_ doc: Doc) {
    self.doc = doc
    ring = MotionValue(doc.paidFraction)
    ringTarget = doc.paidFraction
    status = StatusSwap(doc.tone)
  }

  /// The row now shows `doc`, another invoice or this one changed: morphing when `animate`, at once
  /// otherwise.
  mutating func show(_ doc: Doc, animate: Bool, measurer: TextMeasuring) {
    guard doc != self.doc else { return }
    let old = self.doc
    self.doc = doc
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
    if doc.tone != status.target { status.show(doc.tone, animate: animate) }
  }

  var isMoving: Bool { !cells.isEmpty || ring.isAnimating || status.isMoving }

  /// Advances everything. Returns whether anything still moves.
  mutating func advance(dtMs: Double) -> Bool {
    for cell in Array(cells.keys) {
      cells[cell]!.advance(dtMs: dtMs)
      if cells[cell]!.isDone { cells[cell] = nil }
    }
    ring.advance(dtMs: dtMs)
    status.advance(dtMs: dtMs)
    return isMoving
  }
}
