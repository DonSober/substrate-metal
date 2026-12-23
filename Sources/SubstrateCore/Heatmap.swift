import CoreGraphics
import Foundation
import SubstrateMotion
import ZeroKitCore

/// The pointer the heat map's timeline wants: an open hand over the brush, a closed one while held.
public enum TimelineCursor: Sendable { case grab, grabbing }

/// The heat map in the hero (`heroes/heatmap/heatmap.tsx`): one tile per day, Sunday on top, one
/// column per week, coloured by how much happened. Two-finger swipes move it through time and it
/// settles on a week; the tile under the pointer pops and a tooltip says what happened that day.
///
/// Under it, the timeline (`scrubber.tsx`): five and a half years of quarter ticks, with a brush
/// over the weeks the map shows. Drag the brush, press the track to jump there, or swipe sideways
/// on the timeline to move the map through time.
///
/// The stats row and click / drag to filter the list are still to come.
@MainActor
final class Heatmap {
  /// The canvas's id for sideways swipes over the map.
  static let zoneID = "heatmap"
  /// The canvas's id for sideways swipes over the timeline.
  static let timelineZoneID = "heatmap-timeline"
  /// Swipes on the timeline move the brush this share of the fingers' travel: it squeezes ~5½
  /// years into its width, so at full scale a swipe would throw the map months at a time.
  /// Dragging the brush stays 1:1, so it stays under the pointer.
  static var timelineSwipeScale: CGFloat { AppTokens.Timeline.swipeSpeed.cg }
  /// A press on the timeline becomes a drag once the pointer has moved this far.
  static let dragThreshold: CGFloat = 3
  /// How close the tooltip may come to the panel's edges.
  static let tipEdge: CGFloat = 8
  /// The least room between the pinned month and the next month's label.
  static let monthSpace: CGFloat = 6
  /// Under the fingers, faster than this (points per ms) the map counts as moving: a press brakes
  /// it rather than landing on a day.
  static let movingSpeed = 0.1
  static let dayLabels = ["S", "M", "T", "W", "T", "F", "S"]
  /// `.hm-months span`, `.hm-rows span`: 500 11px, 0.022em, ink at 50%.
  static var label: TextStyle { AppTokens.Text.mapLabel.value }

  private(set) var strip: HeatStrip
  /// Each strip day's fill.
  private(set) var fills: [SIMD4<Float>]
  let days: Days
  let measurer: TextMeasuring
  let hatch = HatchTexture()
  private(set) var geometry: HeatmapGeometry
  private(set) var motion = MapMotion()
  private(set) var hover = HeatmapHover()
  private(set) var scale: CGFloat = 2
  var reduceMotion = false {
    didSet { motion.reduceMotion = reduceMotion }
  }

  /// The map's box (`.hm-body`: day labels, month row and tiles), the panel it's in and the stuck
  /// toolbar over it, from the page's last layout.
  private(set) var body: CGRect = .zero
  private(set) var panel: CGRect = .zero
  private(set) var toolbar: CGRect = .zero
  private var pointer: CGPoint?
  /// The track offset the tooltip follows while open; held while it closes.
  private var tipTrackX: CGFloat = 0
  private var monthWidths: [String: CGFloat] = [:]

  /// `.hm-timeline`, from the page's last layout.
  private(set) var timeline = TimelineGeometry(box: .zero, scale: 2)
  /// A press on the timeline's track, held: where it began and how much of it the map has
  /// followed.
  private struct TimelinePress {
    let start: CGPoint
    var followed: CGFloat = 0
    var isDrag = false
  }
  private var timelinePress: TimelinePress?
  /// The brush held: 0 → 1 as it grows a hair taller (`.hm-timeline-track[data-dragging]`).
  private var grip = MotionValue(0)

  init(docs: [Doc], days: Days, measurer: TextMeasuring) {
    self.days = days
    self.measurer = measurer
    strip = HeatStrip(HeatDays(docs, days: days), days: days)
    fills = strip.days.map { HeatColors.fill($0.heat) }
    geometry = HeatmapGeometry(width: PageLayout.columnMaxWidth, scale: 2)
    refreshLimits()
  }

  /// The invoices changed: their days show the new totals at once. The strip covers the same days, so
  /// the map stays where it is.
  func show(_ docs: [Doc]) {
    strip = HeatStrip(HeatDays(docs, days: days), days: days)
    fills = strip.days.map { HeatColors.fill($0.heat) }
    refreshHover()
  }

  // MARK: Layout

  /// Moves the map to the page's layout. A new width or pixel scale re-fits the columns.
  func place(body: CGRect, timeline: CGRect, panel: CGRect, toolbar: CGRect, scale: CGFloat) {
    self.body = body
    self.panel = panel
    self.toolbar = toolbar
    self.timeline = TimelineGeometry(box: timeline, scale: scale)
    guard scale != self.scale || HeatmapGeometry(width: body.width, scale: scale) != geometry else { return }
    self.scale = scale
    geometry = HeatmapGeometry(width: body.width, scale: scale)
    refreshLimits()
    motion.jump(to: min(motion.limits.upperBound, max(motion.limits.lowerBound, motion.destination.rounded())))
  }

  private func refreshLimits() {
    motion.limits = strip.limits(geometry)
    motion.span = Double(geometry.cols)
    motion.weekPt = Double(geometry.week)
  }

  func toPx(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }

  /// The strip column at the window's left edge when unmoved.
  var home: Int { strip.home(geometry) }

  /// The strip's offset in the window, on device pixels.
  var trackX: CGFloat { toPx(-CGFloat(motion.value + Double(home)) * geometry.week) }

  /// `.hm-viewport`: exactly the visible columns, month row included.
  var viewport: CGRect {
    CGRect(x: body.minX + HeatmapGeometry.labelWidth, y: body.minY, width: geometry.mapWidth, height: geometry.height)
  }

  var tilesTop: CGFloat { body.minY + HeatmapGeometry.monthsHeight }

  /// Strip column `col`'s left edge, at `trackX`.
  func columnX(_ col: Int, trackX: CGFloat) -> CGFloat {
    toPx(viewport.minX + trackX + CGFloat(col) * geometry.week)
  }

  func tile(_ index: Int, trackX: CGFloat) -> CGRect {
    CGRect(x: columnX(index / 7, trackX: trackX), y: tilesTop + CGFloat(index % 7) * geometry.rowPitch,
           width: geometry.cell, height: geometry.cell)
  }

  /// Where sideways swipes move the map: its viewport, where it shows.
  var swipeZone: CGRect? { visible(viewport) }

  /// Where sideways swipes move the brush: the whole timeline, where it shows.
  var timelineSwipeZone: CGRect? { visible(timeline.box) }

  /// The part of `rect` that shows: inside the panel, below the stuck toolbar.
  private func visible(_ rect: CGRect) -> CGRect? {
    var zone = rect.intersection(panel)
    if zone.minY < toolbar.maxY && toolbar.minY <= zone.minY {
      zone = CGRect(x: zone.minX, y: toolbar.maxY, width: zone.width, height: max(0, zone.maxY - toolbar.maxY))
    }
    return zone.isNull || zone.isEmpty || zone.height < 1 ? nil : zone
  }

  // MARK: Timeline

  /// The timeline's length in days, and the map's window in days from the timeline's start.
  private var timelineDays: Double { Double(max(1, strip.endDay - strip.firstDay)) }
  private var windowStartDay: Double { (Double(home) + motion.value) * 7 - Double(strip.firstDay) }
  private var windowDays: Double { Double(geometry.cols * 7) }

  /// The weeks the map shows right now, mid-glide included, as fractions of the timeline. The
  /// window can reach a few days past either end (it moves in whole weeks): there the brush keeps
  /// its width and stops flush with the end.
  var brushSpan: (left: Double, width: Double) {
    let width = min(1, windowDays / timelineDays)
    return (max(0, min(1 - width, windowStartDay / timelineDays)), width)
  }

  /// The brush's frame, before the held stretch.
  var brushRect: CGRect { timeline.brush(left: brushSpan.left, width: brushSpan.width) }

  /// How tall the brush stands: 1, and 1.05 while held.
  var brushScaleY: CGFloat { 1 + (AppTokens.Timeline.heldStretch.cg - 1) * CGFloat(grip.value) }

  /// The years the map shows right now: one, or two when the window straddles New Year.
  var windowYears: ClosedRange<Int> {
    let start = Int(((Double(home) + motion.value) * 7).rounded(.down))
    return strip.year(ofDay: start)...strip.year(ofDay: start + geometry.cols * 7 - 1)
  }

  /// Weeks of map per point of track: a point of drag moves the brush a point.
  private var weeksPerPoint: Double { timelineDays / 7 / Double(max(1, timeline.ticks.width)) }

  /// The first and last day the map shows right now.
  var windowDates: (first: String, last: String) {
    let start = Int(((Double(home) + motion.value) * 7).rounded())
    let first = min(max(0, start), strip.days.count - 1)
    return (strip.days[first].iso, strip.days[min(strip.days.count - 1, first + geometry.cols * 7 - 1)].iso)
  }

  func cursor(at point: CGPoint?) -> TimelineCursor? {
    if timelinePress != nil { return .grabbing }
    guard let point, let track = visible(timeline.track), track.contains(point),
          brushRect.contains(point) else { return nil }
    return .grab
  }

  /// A press at `point`. On the brush it grabs it, mid-glide included; elsewhere on the track it
  /// jumps the window there (centred on the pointer), and dragging on builds on the jump.
  /// Returns whether the timeline took it.
  func pressTimeline(at point: CGPoint) -> Bool {
    guard let track = visible(timeline.track), track.contains(point) else { return false }
    timelinePress = TimelinePress(start: point)
    setGrip(1)
    if brushRect.contains(point) {
      motion.grab()
    } else {
      let f = Double(min(1, max(0, (point.x - timeline.ticks.minX) / timeline.ticks.width)))
      let startDay = f * timelineDays - (windowDays / 2).rounded() + Double(strip.firstDay)
      motion.seek(to: startDay / 7 - Double(home))
    }
    refreshHover()
    return true
  }

  /// The held press moved to `point`. Returns whether to draw.
  func dragTimeline(to point: CGPoint) -> Bool {
    guard var press = timelinePress else { return false }
    let dx = point.x - press.start.x
    if !press.isDrag {
      guard hypot(dx, point.y - press.start.y) >= Self.dragThreshold else { return false }
      press.isDrag = true
    }
    motion.track(Double(dx - press.followed) * weeksPerPoint)
    press.followed = dx
    timelinePress = press
    refreshHover()
    return true
  }

  /// The press let go: a dragged brush is thrown from its speed onto a week. A click on the track
  /// carries on with its jump. Returns whether to draw.
  func releaseTimeline() -> Bool {
    guard timelinePress != nil else { return false }
    timelinePress = nil
    setGrip(0)
    motion.release()
    refreshHover()
    return true
  }

  var isHoldingTimeline: Bool { timelinePress != nil }

  private func setGrip(_ to: Double) {
    if reduceMotion {
      grip.snap(to: to)
    } else {
      grip.animate(to: to, with: HeatmapHover.grip)
    }
  }

  /// The strip index under `point`, by arithmetic: each tile owns its slot, the tile and half the
  /// gaps around it, so a hovered tile's scale never changes which day the pointer is on.
  func index(at point: CGPoint?) -> Int? {
    guard let point, panel.contains(point), !toolbar.contains(point),
          point.x >= viewport.minX, point.x < viewport.maxX else { return nil }
    let col = Int(((point.x - (viewport.minX + trackX - geometry.colGap / 2)) / geometry.week).rounded(.down))
    let row = Int(((point.y - (tilesTop - geometry.gap / 2)) / geometry.rowPitch).rounded(.down))
    guard (0..<7).contains(row), col >= 0 else { return nil }
    let i = col * 7 + row
    return i < strip.days.count ? i : nil
  }

  // MARK: Input

  /// A sideways swipe over the map (or, `onTimeline`, the timeline) moved `dx` points (positive:
  /// toward the future), once per frame. `ended`: the fingers lifted. Returns whether to draw.
  func swipe(dx: CGFloat, onTimeline: Bool = false, began: Bool, ended: Bool, cancelled: Bool) -> Bool {
    guard timelinePress == nil else { return false }
    if began || (dx != 0 && !motion.isTracking) { motion.touch() }
    if dx != 0 {
      motion.feed(onTimeline ? Double(dx * Self.timelineSwipeScale) * weeksPerPoint : Double(dx / geometry.week))
    }
    if ended || cancelled { motion.lift() }
    refreshHover()
    return true
  }

  /// A press at `point`: on the moving map it brakes it. Returns whether it did.
  func press(at point: CGPoint) -> Bool {
    guard viewport.contains(point), panel.contains(point), !toolbar.contains(point) else { return false }
    let inMotion = motion.isTracking ? abs(motion.velocity) * Double(geometry.week) > Self.movingSpeed : !motion.isSlow
    guard inMotion else { return false }
    motion.brake()
    return true
  }

  /// The pointer moved to `point` (nil: off the page). Returns whether to draw.
  func pointerMoved(to point: CGPoint?) -> Bool {
    pointer = point
    return refreshHover()
  }

  /// Puts the hover on the day under the pointer. It hides while the map moves fast, and comes
  /// back once it slows, finding the day again as tiles slide under a still pointer.
  @discardableResult
  func refreshHover() -> Bool {
    let target = motion.isSlow ? index(at: pointer) : nil
    guard target != hover.index else { return false }
    hover.hover(target, reduceMotion: reduceMotion)
    return true
  }

  // MARK: Frames

  func advance(dtMs: Double) -> Bool {
    var moving = motion.advance(dtMs: dtMs)
    if moving || motion.isSlow { refreshHover() }
    if hover.isOpen { tipTrackX = trackX }
    moving = hover.advance(dtMs: dtMs) || moving
    moving = grip.advance(dtMs: dtMs) || moving
    return moving
  }

  func monthWidth(_ label: String) -> CGFloat {
    if let width = monthWidths[label] { return width }
    let width = Self.label.width(label, measurer)
    monthWidths[label] = width
    return width
  }

  /// Where the tooltip's track sits: following the map while it's open.
  var tooltipTrackX: CGFloat { hover.isOpen ? trackX : tipTrackX }

  /// Fonts changed: measure the month labels again.
  func remeasure() {
    monthWidths = [:]
    fills = strip.days.map { HeatColors.fill($0.heat) }
  }
}
