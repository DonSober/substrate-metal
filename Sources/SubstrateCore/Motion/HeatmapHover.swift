import Foundation
import SubstrateMotion

/// The heat map's hover (`heatmap.css`): the tile under the pointer pops up to 1.5× on a springy
/// curve and eases back when the pointer leaves, and a tooltip opens under it, gliding from tile
/// to tile while it stays open.
struct HeatmapHover {
  /// `--hm-ease-out`.
  static let easeOut = motionCubicBezier(0.23, 1, 0.32, 1)
  /// The tooltip closing: ease-in, gathering speed as it leaves.
  static let easeIn = motionCubicBezier(0.55, 0, 1, 0.45)
  /// Apple's spring (response in seconds, bounce) as CSS's `linear()` samples it.
  static func sampled(_ response: Double, bounce: Double) -> SampledSpring {
    SampledSpring(stiffness: pow(2 * .pi / response, 2), damping: 4 * .pi * (1 - bounce) / response, mass: 1)
  }
  /// `--hm-spring-pop`: 216 ms, bounce 0.3 (351 ms to rest).
  static let pop = sampled(0.216, bounce: 0.3)
  /// `--hm-spring-lift`: 204 ms, bounce 0.2 (276 ms to rest).
  static let lift = sampled(0.204, bounce: 0.2)

  static let hoverScale = 1.5

  /// The hovered strip index.
  private(set) var index: Int?
  /// Each tile's scale that isn't 1, by strip index.
  private var scales: [Int: MotionValue] = [:]

  // The tooltip.
  /// The day it shows: kept while it fades out.
  private(set) var tipIndex: Int?
  private(set) var isOpen = false
  private var opacity = MotionValue(0)
  /// 0 (closed: 3 pt up and 97%) to 1 (open).
  private var raise = MotionValue(0)
  /// Its tile's column and row, gliding between tiles.
  private var column = MotionValue(0)
  private var row = MotionValue(0)

  func scale(_ index: Int) -> Double { scales[index]?.value ?? 1 }
  /// Tiles drawn scaled, the hovered one last.
  var scaled: [Int] {
    scales.keys.filter { $0 != index }.sorted() + (index.map { [$0] } ?? [])
  }

  var tipOpacity: Double { opacity.value }
  var tipRaise: Double { raise.value }
  var tipColumn: Double { column.value }
  var tipRow: Double { row.value }

  /// Puts the hover on strip index `index` (nil: none).
  mutating func hover(_ index: Int?, reduceMotion: Bool) {
    guard index != self.index else { return }
    if let old = self.index {
      animate(&scales[old, default: MotionValue(Self.hoverScale)], to: 1, ms: 160, ease: Self.easeOut, reduceMotion)
    }
    if let index {
      animate(&scales[index, default: MotionValue(1)], to: Self.hoverScale, ms: Self.pop.durationMs,
              ease: Self.pop.ease, reduceMotion)
    }
    let wasOpen = isOpen
    self.index = index
    isOpen = index != nil
    guard let index else {
      animate(&opacity, to: 0, ms: 110, ease: Self.easeIn, reduceMotion)
      animate(&raise, to: 0, ms: 110, ease: Self.easeIn, reduceMotion)
      return
    }
    let col = Double(index / 7), day = Double(index % 7)
    tipIndex = index
    if wasOpen && !reduceMotion {
      // Straight from one tile to the next: it slides there.
      column.animate(to: col, with: .tween(durationMs: 180, ease: Self.easeOut))
      row.animate(to: day, with: .tween(durationMs: 180, ease: Self.easeOut))
    } else {
      // Opening: it appears in place.
      column.snap(to: col)
      row.snap(to: day)
    }
    animate(&opacity, to: 1, ms: 140, ease: Self.easeOut, reduceMotion)
    animate(&raise, to: 1, ms: Self.lift.durationMs, ease: Self.lift.ease, reduceMotion)
  }

  private func animate(_ value: inout MotionValue, to target: Double, ms: Double,
                       ease: @escaping @Sendable (Double) -> Double, _ reduceMotion: Bool) {
    if reduceMotion {
      value.snap(to: target)
    } else {
      value.animate(to: target, with: .tween(durationMs: ms, ease: ease))
    }
  }

  /// Advances every animation. Returns whether any still moves.
  mutating func advance(dtMs: Double) -> Bool {
    var moving = false
    for key in Array(scales.keys) {
      moving = scales[key]!.advance(dtMs: dtMs) || moving
      if !scales[key]!.isAnimating && scales[key]!.value == 1 { scales[key] = nil }
    }
    moving = opacity.advance(dtMs: dtMs) || moving
    moving = raise.advance(dtMs: dtMs) || moving
    moving = column.advance(dtMs: dtMs) || moving
    moving = row.advance(dtMs: dtMs) || moving
    if !isOpen && !opacity.isAnimating && opacity.value == 0 { tipIndex = nil }
    return moving
  }
}
