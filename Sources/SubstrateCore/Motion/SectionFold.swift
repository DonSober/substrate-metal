import CoreGraphics
import SubstrateMotion

/// A table's section folding away or opening up (`doc-table.tsx`, "Folding"): its height (the
/// 32 pt under it included) closes to nothing, clipping what it holds, while it fades and shrinks
/// to 98% from its top, on a 0.35 s spring without bounce. A table folds once its rows have
/// reflowed down to one, and opens with one row before the rest reflow in.
struct SectionFold {
  static var transition: MotionTransition { AppMotion.sectionFold.transition }
  static var foldedScale: Double { AppTokens.DocTable.foldScale.value }

  enum Phase: Equatable {
    /// Its rows are reflowing down to one; it folds when they settle.
    case waiting
    case folding
    /// Opening with one row; the rest reflow in once it's open.
    case unfolding
  }

  private(set) var phase: Phase
  /// 1 open … 0 folded.
  private var openness: MotionValue

  /// A table about to fold, open.
  static func closing() -> SectionFold { SectionFold(phase: .waiting, openness: MotionValue(1)) }

  /// A table opening from folded.
  static func opening() -> SectionFold {
    var fold = SectionFold(phase: .unfolding, openness: MotionValue(0))
    fold.openness.animate(to: 1, with: transition, holdsFirstFrame: false)
    return fold
  }

  /// Starts folding (its rows have settled at one).
  mutating func fold() {
    phase = .folding
    openness.animate(to: 0, with: Self.transition, holdsFirstFrame: false)
  }

  /// Opens again from wherever it is.
  mutating func unfold() {
    phase = .unfolding
    openness.animate(to: 1, with: Self.transition, holdsFirstFrame: false)
  }

  /// The share of its height it takes; its opacity; its scale.
  var height: CGFloat { CGFloat(max(0, openness.value)) }
  var opacity: Float { Float(min(1, max(0, openness.value))) }
  var scale: Float { Float(Self.foldedScale + (1 - Self.foldedScale) * openness.value) }

  var isFolded: Bool { phase == .folding && !openness.isAnimating }
  var isOpen: Bool { phase == .unfolding && !openness.isAnimating }

  /// Returns whether it still moves.
  mutating func advance(dtMs: Double) -> Bool { openness.advance(dtMs: dtMs) }
}
