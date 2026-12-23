import Foundation
import SubstrateMotion

/// The heat map's hover (`heatmap.css`): the tile under the pointer pops up to 1.5× on a springy
/// curve and eases back when the pointer leaves, and a tooltip opens under it, gliding from tile
/// to tile while it stays open.
struct HeatmapHover {
  /// A preset's spring as CSS's `linear()` samples it.
  private static func sampled(_ preset: MotionPreset) -> SpecCache<SampledSpring> { SpecCache(preset) { SampledSpring($0) } }
  private static let pops = sampled(AppMotion.tilePop), lifts = sampled(AppMotion.tipLift), grips = sampled(AppMotion.brushGrip)
  private static func transition(_ s: SampledSpring) -> MotionTransition { .tween(durationMs: s.durationMs, ease: { s.ease($0) }) }
  /// `--hm-spring-pop`: 216 ms, bounce 0.3 (351 ms to rest).
  static var pop: MotionTransition { transition(pops.value) }
  /// `--hm-spring-lift`: 204 ms, bounce 0.2 (276 ms to rest).
  static var lift: MotionTransition { transition(lifts.value) }
  /// The timeline's brush as it's held, on the same spring.
  static var grip: MotionTransition { transition(grips.value) }

  static var hoverScale: Double { AppTokens.Heatmap.hoverScale.value }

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
      animate(&scales[old, default: MotionValue(Self.hoverScale)], to: 1, AppMotion.tileRest.transition, reduceMotion)
    }
    if let index {
      animate(&scales[index, default: MotionValue(1)], to: Self.hoverScale, Self.pop, reduceMotion)
    }
    let wasOpen = isOpen
    self.index = index
    isOpen = index != nil
    guard let index else {
      animate(&opacity, to: 0, AppMotion.tipOut.transition, reduceMotion)
      animate(&raise, to: 0, AppMotion.tipOut.transition, reduceMotion)
      return
    }
    let col = Double(index / 7), day = Double(index % 7)
    tipIndex = index
    if wasOpen && !reduceMotion {
      // Straight from one tile to the next: it slides there.
      column.animate(to: col, with: AppMotion.tipGlide.transition)
      row.animate(to: day, with: AppMotion.tipGlide.transition)
    } else {
      // Opening: it appears in place.
      column.snap(to: col)
      row.snap(to: day)
    }
    animate(&opacity, to: 1, AppMotion.tipIn.transition, reduceMotion)
    animate(&raise, to: 1, Self.lift, reduceMotion)
  }

  private func animate(_ value: inout MotionValue, to target: Double, _ transition: MotionTransition,
                       _ reduceMotion: Bool) {
    if reduceMotion {
      value.snap(to: target)
    } else {
      value.animate(to: target, with: transition)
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
