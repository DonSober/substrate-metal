import CoreGraphics
import SubstrateMotion

/// A table's row hover (`doc-table.tsx`, "The row hover fill"): one fill per table that glides
/// from row to row rather than a wash on each row, plus each row's own fade as it gains or loses
/// the hover (its stripe goes, its checkbox shows).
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
  /// Each row's hover, 0 (rest) … 1 (hovered), by doc id. Rows at rest are dropped.
  private var rows: [String: MotionValue] = [:]

  var fillOffset: CGFloat { CGFloat(fillY.value) }
  var fillAlpha: Float { Float(fillOpacity.value) }
  func progress(_ id: String) -> Float { Float(rows[id]?.value ?? 0) }

  /// Moves the hover to the row `id` at `index` (nil: off the table).
  mutating func hover(_ id: String?, index: Int, reduceMotion: Bool) {
    guard id != row else { return }
    let from = row
    row = id
    if let from { fadeRow(from, to: 0, reduceMotion: reduceMotion) }
    guard let id else {
      animate(&fillOpacity, to: 0, Self.fade, reduceMotion: reduceMotion)
      return
    }
    fadeRow(id, to: 1, reduceMotion: reduceMotion)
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

  private mutating func fadeRow(_ id: String, to target: Double, reduceMotion: Bool) {
    var value = rows[id] ?? MotionValue(0)
    animate(&value, to: target, Self.fade, reduceMotion: reduceMotion)
    rows[id] = value
  }

  private func animate(_ value: inout MotionValue, to target: Double, _ transition: MotionTransition, reduceMotion: Bool) {
    if reduceMotion { value.snap(to: target) } else { value.animate(to: target, with: transition) }
  }

  /// Returns whether anything still moves.
  mutating func advance(dtMs: Double) -> Bool {
    var moving = fillY.advance(dtMs: dtMs)
    moving = fillOpacity.advance(dtMs: dtMs) || moving
    for id in Array(rows.keys) {
      guard var value = rows[id] else { continue }
      moving = value.advance(dtMs: dtMs) || moving
      rows[id] = (!value.isAnimating && value.value == 0) ? nil : value
    }
    return moving
  }
}
