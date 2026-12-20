import CoreGraphics
import SubstrateMotion

/// A table's selection fills (`doc-table.tsx`, "The selection fill"): one per run of adjacent
/// selected rows, so a run grows, shrinks and moves as one block. Each new run takes over the
/// fill of the old run it shares the most rows with, which glides to its new place and height;
/// a run with no fill to take over gets one at once, and a fill left without a run goes at once.
struct SelectionFills {
  /// A run of rows, by index in the table, and the docs in it.
  struct Run: Equatable {
    var first: Int
    var last: Int
    var ids: Set<String>
  }

  struct Fill {
    var ids: Set<String>
    /// Top, from the first row's top, and height, in points.
    var y: MotionValue
    var height: MotionValue
  }

  private(set) var fills: [Fill] = []

  /// The runs of selected rows among `docs` (in display order).
  static func runs(_ docs: [String], selected: Set<String>) -> [Run] {
    var runs: [Run] = []
    for (i, id) in docs.enumerated() where selected.contains(id) {
      if var run = runs.last, run.last == i - 1 {
        run.last = i
        run.ids.insert(id)
        runs[runs.count - 1] = run
      } else {
        runs.append(Run(first: i, last: i, ids: [id]))
      }
    }
    return runs
  }

  mutating func update(_ runs: [Run], reduceMotion: Bool) {
    var free = fills
    var next: [Fill] = []
    for run in runs {
      let y = Double(CGFloat(run.first) * DocTableMetrics.rowHeight)
      let height = Double(CGFloat(run.last - run.first + 1) * DocTableMetrics.rowHeight)
      var best: Int?
      var shared = 0
      for (i, fill) in free.enumerated() {
        let n = fill.ids.intersection(run.ids).count
        if n > shared { (best, shared) = (i, n) }
      }
      if let best {
        var fill = free.remove(at: best)
        fill.ids = run.ids
        if reduceMotion {
          fill.y.snap(to: y)
          fill.height.snap(to: height)
        } else {
          fill.y.animate(to: y, with: RowHover.glide)
          fill.height.animate(to: height, with: RowHover.glide)
        }
        next.append(fill)
      } else {
        next.append(Fill(ids: run.ids, y: MotionValue(y), height: MotionValue(height)))
      }
    }
    fills = next
  }

  /// Each fill's top (from the first row) and height.
  var rects: [(y: CGFloat, height: CGFloat)] {
    fills.map { (CGFloat($0.y.value), CGFloat($0.height.value)) }
  }

  mutating func advance(dtMs: Double) -> Bool {
    var moving = false
    for i in fills.indices {
      moving = fills[i].y.advance(dtMs: dtMs) || moving
      moving = fills[i].height.advance(dtMs: dtMs) || moving
    }
    return moving
  }
}
