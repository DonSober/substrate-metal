import CoreGraphics
import SubstrateMotion
import ZeroKitCore

/// A cell's text changing in the Mask style (`letter-morph.ts`, the default of `row-morph.ts`):
/// what the old and new text start with stays still; the old rest leaves upward as one run; the
/// new letters rise from below the line one after another. The cell clips its line (with room for
/// ink above and below, fading over its last 0.15 em), so letters show only while inside it.
///
/// Positions are from the cell's anchor: its start for left-aligned text, its end for
/// right-aligned (whose start moves when the width changes, so nothing stays still there).
struct LetterMorph {
  /// The spring every cell's letters rise on: 301 / 24 / 1, played as a sampled curve.
  private static let springs = SpecCache(AppMotion.letters) { SampledSpring($0) }
  private let spring: SampledSpring
  /// Share of the duration the old text has to leave before the new starts (`MASK_CLEAR`).
  static let clear = 0.1
  /// Delay between letters, as a share of the duration: `stagger`, or less in a long word, whose
  /// letters all start within `staggerSpread`.
  static var stagger: Double { AppTokens.DocRow.letterStagger.value }
  static var staggerSpread: Double { AppTokens.DocRow.letterSpread.value }
  private let step: Double
  /// The curve old text leaves on (torph's mask).
  static let leaveEase = motionCubicBezier(0.4, 0, 0.7, 0.6)
  /// How far a glyph's ink reaches past its line, either side, in em; the mask fades over half.
  static let ink: CGFloat = 0.3
  static let fade: CGFloat = 0.15

  let from: String
  let to: String
  /// The still start (drawn as it rests), the old run with where it starts, and the new letters
  /// with theirs.
  let kept: String
  let old: String
  let oldX: CGFloat
  let letters: [(text: String, x: CGFloat, range: Range<Int>)]
  /// Where the new and old texts start, from the anchor.
  let startX: CGFloat
  let oldStartX: CGFloat
  /// The kept start and the old rest as UTF-16 ranges of `to` and `from`: each piece is drawn as a
  /// slice of its whole shaped string, so its glyphs sit (kerning, pixel snapping and all) exactly
  /// where the resting text puts them and nothing shifts when the morph ends.
  let keptRange: Range<Int>
  let oldRange: Range<Int>
  /// How far a letter travels to be wholly outside the clipped line.
  let travel: CGFloat
  private var elapsed = 0.0
  /// A Web Animation shows its first keyframe on the frame it starts on.
  private var isStarting = true

  /// `boxHeight` is the cell element's height; `rightAligned` cells anchor at their end.
  init(from: String, to: String, style: TextStyle, boxHeight: CGFloat, rightAligned: Bool, measurer: TextMeasuring) {
    self.from = from
    self.to = to
    spring = Self.springs.value
    let was = from.map(String.init), now = to.map(String.init)
    var shared = 0
    while shared < was.count, shared < now.count, was[shared] == now[shared] { shared += 1 }
    func width(_ s: String) -> CGFloat { s.isEmpty ? 0 : style.width(s, measurer) }
    let newWidth = width(to), oldWidth = width(from)
    let newStart = rightAligned ? -newWidth : 0
    let oldStart = rightAligned ? -oldWidth : 0
    // The shared start stays still only where it was.
    let keep = abs(oldStart - newStart) < 0.5 ? shared : 0
    let lefts = (0..<now.count).map { newStart + width(now[0..<$0].joined()) }
    func utf16(_ chars: ArraySlice<String>) -> Int { chars.reduce(0) { $0 + $1.utf16.count } }
    kept = now[0..<keep].joined()
    old = was[keep...].joined()
    oldX = keep > 0 ? oldStart + width(was[0..<keep].joined()) : oldStart
    letters = (keep..<now.count).map { i in
      let start = utf16(now[0..<i])
      return (now[i], lefts[i], start..<(start + now[i].utf16.count))
    }
    startX = newStart
    oldStartX = oldStart
    keptRange = 0..<utf16(now[0..<keep])
    oldRange = utf16(was[0..<keep])..<from.utf16.count
    travel = boxHeight + 2 * Self.ink * style.size
    step = min(Self.stagger, Self.staggerSpread / Double(max(1, now.count - keep - 1)))
  }

  private var duration: Double { spring.durationMs }

  /// The old run's offset (it leaves upward, then stays out of the line).
  var oldOffset: CGFloat {
    let leave = duration * Self.clear * 1.6
    let p = min(1, elapsed / leave)
    return -travel * CGFloat(Self.leaveEase(p))
  }

  /// Letter `i`'s offset: below the line until its delay, then rising on the spring.
  func letterOffset(_ i: Int) -> CGFloat {
    let delay = (Self.clear + Double(i) * step) * duration
    let p = min(1, max(0, (elapsed - delay) / duration))
    return travel * CGFloat(1 - spring.ease(p))
  }

  var isDone: Bool {
    elapsed >= (Self.clear + Double(max(0, letters.count - 1)) * step) * duration + duration
  }

  mutating func advance(dtMs: Double) {
    if isStarting {
      isStarting = false
      return
    }
    elapsed += dtMs
  }
}
