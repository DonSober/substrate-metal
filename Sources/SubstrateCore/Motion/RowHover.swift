import CoreGraphics
import SubstrateMotion

/// A table's row hover fill (`doc-table.tsx`, "The row hover fill"): one fill per table that
/// glides from row to row rather than a wash on each row. The hovered row's own changes (its
/// stripe goes, its checkbox shows) are row fades the page keeps.
struct RowHover {
  /// `.doc-row-hover`: `transform 180ms cubic-bezier(0.2, 0, 0, 1)`.
  static let glide = MotionTransition.tween(durationMs: 180, ease: motionCubicBezier(0.2, 0, 0, 1))
  /// `opacity 120ms ease` on the fill; the row's `background-color 120ms` and the checkbox's
  /// `opacity 120ms` use the same default `ease`.
  static let fade = MotionTransition.tween(durationMs: 120, ease: HoverFades.cssEase)

  /// The hovered row's doc id.
  private(set) var row: String?
  /// The fill's offset from the first row's top, in points.
  private var fillY = MotionValue(0)
  private var fillOpacity = MotionValue(0)

  var fillOffset: CGFloat { CGFloat(fillY.value) }
  var fillAlpha: Float { Float(fillOpacity.value) }

  /// Moves the hover to the row `id` at `index` (nil: off the table).
  mutating func hover(_ id: String?, index: Int, reduceMotion: Bool) {
    guard id != row else { return }
    let from = row
    row = id
    guard id != nil else {
      animate(&fillOpacity, to: 0, Self.fade, reduceMotion: reduceMotion)
      return
    }
    let y = Double(CGFloat(index) * DocTableMetrics.rowHeight)
    // Reappearing after it was hidden, the fill jumps to its row while invisible (`data-jump`)
    // rather than gliding in from wherever it last was.
    if from == nil || reduceMotion {
      fillY.snap(to: y)
    } else {
      fillY.animate(to: y, with: Self.glide)
    }
    animate(&fillOpacity, to: 1, Self.fade, reduceMotion: reduceMotion)
  }

  private func animate(_ value: inout MotionValue, to target: Double, _ transition: MotionTransition, reduceMotion: Bool) {
    if reduceMotion { value.snap(to: target) } else { value.animate(to: target, with: transition) }
  }

  /// Returns whether anything still moves.
  mutating func advance(dtMs: Double) -> Bool {
    let moving = fillY.advance(dtMs: dtMs)
    return fillOpacity.advance(dtMs: dtMs) || moving
  }
}
