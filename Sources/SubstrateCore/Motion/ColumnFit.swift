import CoreGraphics
import SubstrateMotion

/// The columns as they are on screen: each shown column's track (gap included) and how much of it
/// shows. Between two fits a column that is coming or going has a narrowing or widening track and
/// fades with it.
struct ColumnLayout: Equatable {
  var widths: [DocColumn: CGFloat]
  var gap: CGFloat
  /// 0 … 1 for columns coming or going; 1 otherwise.
  var fade: [DocColumn: CGFloat] = [:]

  init(_ tracks: TableTracks) {
    widths = tracks.widths
    gap = tracks.gap
  }

  init(widths: [DocColumn: CGFloat], gap: CGFloat, fade: [DocColumn: CGFloat]) {
    self.widths = widths
    self.gap = gap
    self.fade = fade
  }

  /// Columns with a track, in order.
  var shown: [DocColumn] { DocColumn.allCases.filter { widths[$0] != nil } }

  func opacity(_ c: DocColumn) -> CGFloat { fade[c] ?? 1 }

  /// Each track as an x range, the first starting at `x` (after the checkbox track).
  func tracks(from x: CGFloat) -> [(column: DocColumn, minX: CGFloat, width: CGFloat)] {
    var cursor = x
    return shown.map { c in
      let w = widths[c] ?? 0
      defer { cursor += w }
      return (c, cursor, w)
    }
  }
}

/// A table's columns settling on a new fit (`table-fit.ts` `settle`): every track and the gap go
/// from where they are to the fit for the rows now, over 0.3 s on `cubic-bezier(0.25, 1, 0.5, 1)`
/// (0.25 s when a resize brings a column in or takes one out). The target is read again every
/// frame, so a change mid-way lands in the right place, and the starting tracks are scaled to the
/// room there is now, so the rows never stick out past the header.
struct ColumnFit {
  static let ease = motionCubicBezier(0.25, 1, 0.5, 1)
  static let settle = MotionTransition.tween(durationMs: 300, ease: ease)
  static let columnSettle = MotionTransition.tween(durationMs: 250, ease: motionCubicBezier(0.25, 1, 0.5, 1))

  private(set) var target: TableTracks?
  private(set) var applied: ColumnLayout?
  private var start: ColumnLayout?
  private var progress = MotionValue(1)

  var isSettling: Bool { progress.isAnimating }

  /// The rows changed: settles on `target` (at once the first time, or under reduced motion),
  /// over `durationMs` when given (a batch of rows moving: the columns move with it).
  mutating func settle(on target: TableTracks?, reduceMotion: Bool, durationMs: Double? = nil) {
    guard target != self.target else { return }
    self.target = target
    guard let target else { return }
    guard let applied, !reduceMotion, ColumnLayout(target) != applied else {
      fit(target)
      return
    }
    let transition = durationMs.map { MotionTransition.tween(durationMs: $0, ease: Self.ease) } ?? Self.settle
    begin(from: applied, with: transition)
  }

  /// The room changed (a resize): the columns follow it at once, except that one coming or going
  /// slides. A settle already running follows the new room.
  mutating func refit(to target: TableTracks?, reduceMotion: Bool) {
    guard target != self.target else { return }
    self.target = target
    guard let target else { return }
    if isSettling {
      step()
      return
    }
    if let applied, !reduceMotion, Set(applied.shown) != Set(target.shown) {
      begin(from: applied, with: Self.columnSettle)
      return
    }
    fit(target)
  }

  private mutating func fit(_ target: TableTracks) {
    progress.snap(to: 1)
    start = nil
    applied = ColumnLayout(target)
  }

  private mutating func begin(from layout: ColumnLayout, with transition: MotionTransition) {
    start = layout
    progress.snap(to: 0)
    // Motion's `animate`, called from the measure's frame: it moves on the next.
    progress.animate(to: 1, with: transition, holdsFirstFrame: false)
    step()
  }

  /// Where the tracks are at the current progress, toward the target as it is now.
  private mutating func step() {
    guard let start, let target else { return }
    let p = CGFloat(progress.value)
    let k: CGFloat = {
      let was = start.widths.values.reduce(0, +)
      return was > 0 ? target.widths.values.reduce(0, +) / was : 1
    }()
    var widths: [DocColumn: CGFloat] = [:]
    var fade: [DocColumn: CGFloat] = [:]
    for c in DocColumn.allCases {
      let was = start.widths[c].map { $0 * k }
      let will = target.widths[c]
      switch (was, will) {
      case (nil, nil):
        continue
      case (let was?, nil):
        let w = was + (0 - was) * p
        widths[c] = w
        fade[c] = was > 0 ? min(1, w / was) : 0
      case (nil, let will?):
        let w = will * p
        widths[c] = w
        fade[c] = will > 0 ? min(1, w / will) : 1
      case (let was?, let will?):
        widths[c] = was + (will - was) * p
      }
    }
    applied = ColumnLayout(widths: widths, gap: start.gap * k + (target.gap - start.gap * k) * p, fade: fade)
  }

  /// Advances the settle. Returns whether it still moves.
  mutating func advance(dtMs: Double) -> Bool {
    guard progress.isAnimating else { return false }
    let moving = progress.advance(dtMs: dtMs)
    if moving {
      step()
    } else if let target {
      fit(target)
    }
    return moving
  }
}
