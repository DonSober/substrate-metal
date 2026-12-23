import CoreGraphics
import Foundation

/// The heat map's sizes for a width (`heatmap.tsx` `geometry`). Tiles are always 18 pt, so the
/// map's height never changes with its width: as many week columns fit as can with at least a
/// row's gap between them, and what's left of the width is shared out between the column gaps.
public struct HeatmapGeometry: Equatable, Sendable {
  /// `TILE`: the tile, the row gap (the least column gap) and the corner radius, before snapping.
  static var tileSize: CGFloat { AppTokens.Heatmap.tile.cg }
  static var tileGap: CGFloat { AppTokens.Heatmap.gap.cg }
  static var tileRadius: CGFloat { AppTokens.Heatmap.radius.cg }
  /// `LABEL_W`: the day-label column. `--months-h`: the month row over the tiles.
  public static let labelWidth: CGFloat = 21
  public static let monthsHeight: CGFloat = 20
  /// `FUTURE_WEEKS`: weeks still to come at the map's right end.
  static var futureWeeks: Int { Int(AppTokens.Heatmap.futureWeeks.value) }
  /// The browser lays out in 1/64 px.
  static let layoutUnit: CGFloat = 64

  public let cell: CGFloat
  /// Between rows.
  public let gap: CGFloat
  /// Between columns: the row gap and a share of the leftover width.
  public let colGap: CGFloat
  public let cols: Int
  /// Columns after today's week.
  public let future: Int
  public let radius: CGFloat

  /// `width`: the map's whole width, day labels included. `scale`: device pixels per point; the
  /// tile and gap snap to them (`toPx`).
  public init(width: CGFloat, scale: CGFloat) {
    let toPx = { (v: CGFloat) in (v * scale).rounded() / scale }
    let avail = max(0, width.rounded(.down) - Self.labelWidth)
    cell = toPx(Self.tileSize)
    gap = toPx(Self.tileGap)
    cols = max(2, Int(((avail + gap) / (cell + gap)).rounded(.down)))
    let spread = (avail - CGFloat(cols) * cell) / CGFloat(cols - 1)
    colGap = max(0, (spread * Self.layoutUnit).rounded(.down) / Self.layoutUnit)
    future = min(Self.futureWeeks, cols - 1)
    radius = min(Self.tileRadius, cell / 2)
  }

  /// A map's width with room for exactly `weeks` columns.
  static func width(weeks: Int, scale: CGFloat) -> CGFloat {
    let toPx = { (v: CGFloat) in (v * scale).rounded() / scale }
    let cell = toPx(tileSize), gap = toPx(tileGap)
    return (labelWidth + CGFloat(weeks) * (cell + gap) - gap + 1).rounded(.up)
  }

  /// The map's height at 2x, for laying out the page around it.
  static var restingHeight: CGFloat {
    let snap = { (v: CGFloat) in (v * 2).rounded() / 2 }
    return monthsHeight + 7 * snap(tileSize) + 6 * snap(tileGap)
  }

  /// One week across: a tile and a column gap.
  public var week: CGFloat { cell + colGap }
  /// One day down.
  public var rowPitch: CGFloat { cell + gap }
  /// The visible columns' width.
  public var mapWidth: CGFloat { CGFloat(cols) * cell + CGFloat(cols - 1) * colGap }
  /// The map's height: the month row and seven rows of tiles.
  public var height: CGFloat { Self.monthsHeight + 7 * cell + 6 * gap }
}

/// Every week the map can show, as one long strip of days (Sunday on top), with the months
/// labelled along it. Built once from the invoices; moving through time only moves the window onto
/// it.
public struct HeatStrip: Sendable {
  /// Weeks rendered past each end of the timeline, for the rubber band.
  static let marginWeeks = 8
  /// A month's label needs this many columns from the last one, or it's left out.
  static let monthSpacing = 3

  public struct Month: Equatable, Sendable {
    /// The strip column it starts at.
    public let col: Int
    public let label: String
  }

  /// The strip's first day, a Sunday.
  public let start: Date
  public let weeks: Int
  /// `weeks × 7` days, column by column.
  public let days: [HeatDay]
  public let months: [Month]
  /// The timeline's ends (`timelineBounds`): October 1st three years back to April 1st two years
  /// on.
  public let first: Date
  public let last: Date
  /// Today's index in `days`.
  public let todayIndex: Int
  let calendar: Calendar

  private static let monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

  public init(_ heat: HeatDays, days: Days) {
    let calendar = days.calendar
    self.calendar = calendar
    let year = days.year(days.today)
    first = calendar.date(from: DateComponents(year: year - 3, month: 10, day: 1))!
    last = calendar.date(from: DateComponents(year: year + 2, month: 4, day: 1))!
    let weekday = calendar.component(.weekday, from: first) - 1
    start = days.add(-weekday - Self.marginWeeks * 7, to: first)
    weeks = Int((Double(days.between(start, last)) / 7).rounded(.up)) + Self.marginWeeks
    var list: [HeatDay] = []
    list.reserveCapacity(weeks * 7)
    var months: [Month] = []
    var lastMonth = -1
    for i in 0..<(weeks * 7) {
      let date = days.add(i, to: start)
      let parts = calendar.dateComponents([.year, .month, .day], from: date)
      let iso = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
      list.append(heat[iso])
      guard i % 7 == 0, parts.month! != lastMonth else { continue }
      lastMonth = parts.month!
      let col = i / 7
      if months.last.map({ col - $0.col >= Self.monthSpacing }) ?? true {
        months.append(Month(col: col, label: Self.monthNames[parts.month! - 1]))
      }
    }
    self.days = list
    self.months = months
    todayIndex = days.between(start, days.today)
  }

  /// Where the window rests unmoved, in strip columns: today's week `future` columns from its
  /// right end.
  public func home(_ geometry: HeatmapGeometry) -> Int {
    todayIndex / 7 - (geometry.cols - 1 - geometry.future)
  }

  /// How far the window may move, in weeks from home. Rounded outward: the ends rarely fall on a
  /// week boundary, so the window may reach a few days past them.
  public func limits(_ geometry: HeatmapGeometry) -> ClosedRange<Double> {
    let home = Double(self.home(geometry) * 7)
    let toFirst = Double(Self.dayIndex(first, start, calendar))
    let toLast = Double(Self.dayIndex(last, start, calendar))
    let lo = ((toFirst - home) / 7).rounded(.down)
    let hi = ((toLast - home) / 7 - Double(geometry.cols)).rounded(.up)
    return lo...max(lo, hi)
  }

  /// The timeline's ends as strip day indices: `first`, and the day after the last (`last`).
  public var firstDay: Int { Self.dayIndex(first, start, calendar) }
  public var endDay: Int { Self.dayIndex(last, start, calendar) }

  /// The year strip day `index` falls in.
  public func year(ofDay index: Int) -> Int {
    calendar.component(.year, from: calendar.date(byAdding: .day, value: index, to: start)!)
  }

  /// The first year the timeline labels: the one after `first`'s.
  public var firstYear: Int { calendar.component(.year, from: first) + 1 }

  private static func dayIndex(_ date: Date, _ start: Date, _ calendar: Calendar) -> Int {
    calendar.dateComponents([.day], from: start, to: date).day ?? 0
  }
}

/// The timeline under the heat map (`.hm-timeline`, `scrubber.tsx`): a tray holding the track of
/// quarter ticks with the brush, and a row of years below it.
public struct TimelineGeometry: Equatable, Sendable {
  /// 3 + the 32 pt track + 3 + the 20 pt years row + 3.
  public static var height: CGFloat { 3 * inset + trackHeight + yearsHeight }
  /// Ticks fall on quarters, the first and last at the track's ends.
  public static let quarters = 18
  static let inset: CGFloat = 3
  static var radius: CGFloat { AppTokens.Timeline.radius.cg }
  static var trackHeight: CGFloat { AppTokens.Timeline.trackHeight.cg }
  static var trackRadius: CGFloat { AppTokens.Timeline.trackRadius.cg }
  /// `.hm-timeline-track` padding: 8 / 10.
  static let trackPadding = CGSize(width: 10, height: 8)
  static var yearsHeight: CGFloat { AppTokens.Timeline.yearsHeight.cg }
  /// The brush's frame sits this far outside the weeks it marks (`.hm-brush` padding and inset).
  static var brushOutset: CGSize {
    CGSize(width: AppTokens.Timeline.brushOutsetX.cg, height: AppTokens.Timeline.brushOutsetY.cg)
  }
  static var brushRadius: CGFloat { AppTokens.Timeline.brushRadius.cg }

  /// `.hm-timeline`.
  public let box: CGRect
  public let scale: CGFloat

  public init(box: CGRect, scale: CGFloat) {
    self.box = box
    self.scale = scale
  }

  func toPx(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }

  /// `.hm-timeline-track`: the raised strip the brush moves along.
  public var track: CGRect {
    CGRect(x: box.minX + Self.inset, y: box.minY + Self.inset, width: box.width - 2 * Self.inset,
           height: Self.trackHeight)
  }

  /// `.hm-ticks`: the span the timeline's dates map onto.
  public var ticks: CGRect {
    track.insetBy(dx: Self.trackPadding.width, dy: Self.trackPadding.height)
  }

  /// `.hm-years`.
  public var years: CGRect {
    CGRect(x: track.minX, y: track.maxY + Self.inset, width: track.width, height: Self.yearsHeight)
  }

  /// Tick `i` (0 … quarters): spread evenly on whole pixels, tall at January and July (the odd
  /// ones: the timeline starts in October).
  public func tick(_ i: Int) -> CGRect {
    let x = ticks.minX + toPx(CGFloat(i) / CGFloat(Self.quarters) * max(0, ticks.width - 1))
    return i % 2 == 1
      ? CGRect(x: x, y: ticks.minY, width: 1, height: ticks.height)
      : CGRect(x: x, y: ticks.midY - 4, width: 1, height: 8)
  }

  /// The years row's column `i` of `quarters / 2`: each spans two quarters, between tall ticks.
  public func yearColumn(_ i: Int) -> CGRect {
    let inner = years.insetBy(dx: Self.trackPadding.width, dy: 0)
    let width = inner.width / CGFloat(Self.quarters / 2)
    return CGRect(x: inner.minX + CGFloat(i) * width, y: years.minY, width: width, height: years.height)
  }

  /// The brush's frame for the weeks from `left` to `left + width`, as fractions of the timeline.
  /// Both edges on device pixels, so its border stays sharp.
  public func brush(left: Double, width: Double) -> CGRect {
    let x0 = toPx(CGFloat(left) * ticks.width), x1 = toPx(CGFloat(left + width) * ticks.width)
    return CGRect(x: ticks.minX + x0 - Self.brushOutset.width, y: ticks.minY - Self.brushOutset.height,
                  width: x1 - x0 + 2 * Self.brushOutset.width, height: ticks.height + 2 * Self.brushOutset.height)
  }
}
