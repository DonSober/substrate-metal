import CoreGraphics
import SubstrateMotion

/// A "Show more" or "Show less" under way (`doc-table.tsx` `step`, `doc-table-motion.ts`): the
/// batch of rows coming in, top first, or going out, bottom first, each on its own spring a step
/// after the last, fading and growing from (or shrinking to) 96%. The card's height isn't a curve
/// of its own: it's the rows that stay plus each moving row's progress, clamped so a spring's
/// overshoot never opens a gap under the last row.
struct RowBatch {
  /// A full batch's starts spread linearly over 0.2 s.
  static var staggerMs: Double { AppTokens.DocTable.stagger.value }
  /// A hidden row's scale.
  static var hiddenScale: Double { AppTokens.DocTable.batchScale.value }

  /// Rows shown before the change, and after.
  let from: Int
  let to: Int
  /// What the rows going out showed, top first: they're drawn as they were until they've gone.
  let leaving: [Doc]
  /// Rows going out leave top first (a reflow) rather than bottom first (a "Show less").
  let leavesTopFirst: Bool
  /// When each moving row starts, in ms, in the order they move.
  private let starts: [Double]
  private let curve: Curve
  /// From the press until the last row settles.
  let durationMs: Double
  private(set) var elapsed = 0.0

  var expanding: Bool { to > from }

  /// `batch`: a full batch's size, which the stagger covers (a reflow passes at least the number
  /// moving, so however many move it takes no longer than one batch).
  init(from: Int, to: Int, batch: Int, leaving: [Doc] = [], leavesTopFirst: Bool = false) {
    self.from = from
    self.to = to
    self.leaving = leaving
    self.leavesTopFirst = leavesTopFirst
    let count = abs(to - from)
    let curve = Self.curves.value
    self.curve = curve
    let stagger = Self.staggerMs
    // `startTimes`: the stagger covers a full batch; a smaller one takes proportionally less.
    starts = count <= 1 ? Array(repeating: 0, count: count) : (0..<count).map { i in
      stagger * Double(i) / Double(max(1, batch - 1))
    }
    durationMs = (starts.last ?? 0) + curve.durationMs
  }

  /// The row spring's progress, sampled at 240 Hz as the card's path is (`curveOf`).
  private struct Curve: Sendable {
    var samples: [Double]
    var durationMs: Double { Double(samples.count - 1) * 1000 / 240 }
  }
  private static let curves = SpecCache(AppMotion.rowBatch) { spec -> Curve in
    switch spec.kind {
    case .spring(let p):
      let s = MotionSpring(p.springOptions(from: 0, to: 1, velocity: 0))
      var values: [Double] = []
      for i in 0...(5 * 240) {
        let state = s.next(Double(i) * 1000 / 240)
        values.append(state.value)
        if state.done { break }
      }
      return Curve(samples: values)
    case .tween(let duration, let ease):
      let count = max(1, Int((duration * 240 / 1000).rounded(.up)))
      return Curve(samples: (0...count).map { ease.function(Double($0) / Double(count)) })
    case .inertia, .instant:
      return Curve(samples: [0, 1])
    }
  }

  /// The spring's progress `ms` after a row starts: 0 before it, and it may overshoot 1.
  private func progress(_ ms: Double) -> Double {
    guard ms > 0 else { return 0 }
    let x = ms / 1000 * 240
    let i = Int(x)
    let v = curve.samples
    guard i < v.count - 1 else { return v.last ?? 1 }
    return v[i] + (v[i + 1] - v[i]) * (x - Double(i))
  }

  /// How many rows' height the card holds now.
  var rows: CGFloat {
    let moved = starts.reduce(0) { $0 + min(1, max(0, progress(elapsed - $1))) }
    return CGFloat(from) + (expanding ? 1 : -1) * CGFloat(moved)
  }

  /// Rows to draw: the ones leaving stay until they've gone.
  var drawn: Int { max(from, to) }

  /// Row `i`'s progress toward where it's going, if it's moving.
  private func moving(_ i: Int) -> Double? {
    guard i >= min(from, to), i < max(from, to) else { return nil }
    // In the order they move: top first coming in; going out, bottom first after "Show less"
    // and top first in a reflow.
    let k = expanding || leavesTopFirst ? i - min(from, to) : from - 1 - i
    return progress(elapsed - starts[k])
  }

  /// Row `i`'s opacity and scale.
  func look(_ i: Int) -> (opacity: Float, scale: Float) {
    guard let p = moving(i) else { return (1, 1) }
    let shown = expanding ? p : 1 - p
    return (Float(min(1, max(0, shown))), Float(Self.hiddenScale + (1 - Self.hiddenScale) * shown))
  }

  var isDone: Bool { elapsed >= durationMs }

  /// Returns whether it still moves.
  mutating func advance(dtMs: Double) -> Bool {
    elapsed += dtMs
    return !isDone
  }
}
