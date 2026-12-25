import CoreGraphics
import ZeroKitMotion
import ZeroKitCore

/// A status to filter invoices by, or all of them.
enum StatusFilter {
  static let options: [(label: String, status: Doc.Status?)] = [
    ("All", nil), ("Draft", .draft), ("Paid", .paid), ("Unpaid", .unpaid), ("Partial", .partial), ("Void", .void),
  ]

  static func control(_ index: Int) -> StoryControl {
    .slider("status", "Status", Double(index), 0...Double(options.count - 1), help: "Shows only invoices with this status.") {
      options[min(max(0, Int($0.rounded())), options.count - 1)].label
    }
  }

  static func apply(_ index: Int, _ docs: [Doc]) -> [Doc] {
    guard let status = options[index].status else { return docs }
    return docs.filter { $0.status == status }
  }
}

@MainActor
final class TimelineStory: ComponentStory {
  let info = StoryInfo(id: "timelineScrubber", name: "TimelineScrubber", tier: .component,
                       description: "The heat map's timeline. Drag the brush, press anywhere on it, or swipe sideways. It lands on whole weeks.")
  private let env: StoryEnvironment
  private var weeks = 36
  private var width: CGFloat = 640
  private lazy var map = Heatmap(docs: [], days: env.days, measurer: env.measurer)

  init(_ env: StoryEnvironment) { self.env = env }

  var controls: [StoryControl] {
    [
      .slider("weeks", "Weeks", Double(weeks), 4...60, help: "How many weeks the brush covers. On the page it's as many as the map shows."),
      .slider("width", "Width", Double(width), 320...800, step: 4, help: "The timeline's width here.") { "\(Int($0)) pt" },
    ]
  }

  var tokens: [Token] { AppTokens.Timeline.all }
  var paints: [StoryPaint] {
    typealias P = AppTokens.Palette
    typealias H = AppTokens.HeatPalette
    return [
      .color(H.brush), .color(H.brushEdge), .strength(H.brushHatch), .strength(H.tick), .strength(H.year),
      .strength(H.currentYear), .strength(P.card), .strength(P.hairline), .strength(P.group),
    ]
  }
  var styles: [TextToken] { [AppTokens.Text.year] }
  var motions: [MotionPreset] { [AppMotion.brushGrip] }

  /// The brush taken hold of and let go.
  func demo(_ transition: String) -> [DemoStep] {
    [400.0, 1600].flatMap { at in
      [
        DemoStep(at) { [unowned self] in press(at: CGPoint(x: map.brushRect.midX, y: map.brushRect.midY)) },
        DemoStep(at + 600) { [unowned self] in released() },
      ]
    }
  }

  var note: String? {
    let dates = map.windowDates
    return "\(Format.date(dates.first, .short, days: env.days)) to \(Format.date(dates.last, .short, days: env.days))"
  }

  func set(_ key: String, to value: Double) {
    switch key {
    case "weeks": weeks = Int(value)
    case "width": width = CGFloat(value)
    default: break
    }
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    map.reduceMotion = env.reduceMotion()
    let w = min(width, stage.width), h = TimelineGeometry.height
    let box = CGRect(x: (stage.midX - w / 2).rounded(), y: (stage.midY - h / 2).rounded(), width: w, height: h)
    // The map isn't drawn: it's as wide as the weeks asked for need, which sets the brush's width.
    let mapWidth = HeatmapGeometry.width(weeks: weeks, scale: env.scale())
    map.place(body: CGRect(x: 0, y: -10_000, width: mapWidth, height: 1), timeline: box, panel: stage, toolbar: .zero,
              scale: env.scale())
    map.drawTimeline(ctx)
  }

  func press(at point: CGPoint) { _ = map.pressTimeline(at: point) }
  func dragged(to point: CGPoint) { _ = map.dragTimeline(to: point) }
  func released() { _ = map.releaseTimeline() }
  func cursor(at point: CGPoint?) -> Page.HeatmapCursor? { map.cursor(at: point) }

  func swipe(dx: CGFloat, onTimeline: Bool, began: Bool, ended: Bool, cancelled: Bool) -> Bool {
    onTimeline && map.swipe(dx: dx, onTimeline: true, began: began, ended: ended, cancelled: cancelled)
  }

  func advance(dtMs: Double) -> Bool { map.advance(dtMs: dtMs) }
  func tokensChanged() { map.remeasure() }
}

@MainActor
final class HeatmapStory: ComponentStory {
  let info = StoryInfo(id: "heatmap", name: "Heatmap", tier: .composite,
                       description: "Money in and due by day. Swipe or scrub through time; hover a day to see what happened.")
  private let env: StoryEnvironment
  private var status = 0
  private var width: CGFloat = 640
  private lazy var map = makeMap()
  let swaps = Swaps(glass: [.heatmapTooltip],
                    inks: [AppTokens.Inks.mapLabels, AppTokens.Inks.tipNames, AppTokens.Inks.tipAmounts])

  init(_ env: StoryEnvironment) { self.env = env }

  private func makeMap() -> Heatmap {
    Heatmap(docs: StatusFilter.apply(status, env.docs), days: env.days, measurer: env.measurer)
  }

  var controls: [StoryControl] {
    [
      StatusFilter.control(status),
      .slider("width", "Width", Double(width), 240...800, step: 4,
              help: "The map's width here. Fewer weeks fit in a narrower one.") { "\(Int($0)) pt" },
    ]
  }

  var tokens: [Token] { AppTokens.Heatmap.all }
  var parts: [String] { ["timelineScrubber"] }
  var paints: [StoryPaint] {
    typealias P = AppTokens.Palette
    typealias H = AppTokens.HeatPalette
    return [
      .color(H.quiet), .color(H.busy), .strength(H.empty), .strength(H.edge), .strength(H.outline),
      .strength(H.hatch), .color(P.ink), .strength(P.muted), .strength(P.secondary),
    ]
  }
  var styles: [TextToken] { [AppTokens.Text.mapLabel, AppTokens.Text.tipTitle, AppTokens.Text.tipLabel, AppTokens.Text.tipValue] }
  var motions: [MotionPreset] {
    [AppMotion.tilePop, AppMotion.tileRest, AppMotion.tipIn, AppMotion.tipOut, AppMotion.tipLift, AppMotion.tipGlide]
  }

  /// The pointer over a few days, then away.
  func demo(_ transition: String) -> [DemoStep] {
    let days: [(Double, CGFloat, CGFloat)] = [(300, 0.3, 0.45), (800, 0.34, 0.6), (1300, 0.6, 0.45), (2300, 0.72, 0.3)]
    let visits: [DemoStep] = days.map { at, x, y in
      DemoStep(at) { [unowned self] in
        pointerMoved(to: CGPoint(x: map.body.minX + map.body.width * x, y: map.body.minY + map.body.height * y))
      }
    }
    return visits + [DemoStep(3100) { [unowned self] in pointerMoved(to: nil) }]
  }

  func set(_ key: String, to value: Double) {
    switch key {
    case "status":
      guard Int(value) != status else { return }
      status = Int(value)
      map = makeMap()
    case "width": width = CGFloat(value)
    default: break
    }
  }

  /// Between the map and its timeline.
  private static let gap: CGFloat = 20

  func contentBounds(in stage: CGRect) -> CGRect? {
    let w = min(width, stage.width), h = HeatmapGeometry.restingHeight + Self.gap + TimelineGeometry.height
    return CGRect(x: stage.midX - w / 2, y: stage.midY - h / 2, width: w, height: h)
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    map.reduceMotion = env.reduceMotion()
    let w = min(width, stage.width), h = HeatmapGeometry.restingHeight
    let gap = Self.gap
    let top = (stage.midY - (h + gap + TimelineGeometry.height) / 2).rounded()
    let x = (stage.midX - w / 2).rounded()
    map.place(body: CGRect(x: x, y: top, width: w, height: h),
              timeline: CGRect(x: x, y: top + h + gap, width: w, height: TimelineGeometry.height),
              panel: stage, toolbar: .zero, scale: env.scale())
    map.draw(in: ctx)
  }

  func pointerMoved(to point: CGPoint?) { _ = map.pointerMoved(to: point) }
  func press(at point: CGPoint) { if !map.pressTimeline(at: point) { _ = map.press(at: point) } }
  func dragged(to point: CGPoint) { _ = map.dragTimeline(to: point) }
  func released() { _ = map.releaseTimeline() }
  func cursor(at point: CGPoint?) -> Page.HeatmapCursor? { map.cursor(at: point) }

  func swipe(dx: CGFloat, onTimeline: Bool, began: Bool, ended: Bool, cancelled: Bool) -> Bool {
    map.swipe(dx: dx, onTimeline: onTimeline, began: began, ended: ended, cancelled: cancelled)
  }

  func advance(dtMs: Double) -> Bool { map.advance(dtMs: dtMs) }
  func tokensChanged() { map.remeasure() }
  func leave() { _ = map.pointerMoved(to: nil) }
}

/// The heat map's tooltip on its own, for the canvas: the busiest day of the fortnight before today.
@MainActor
final class TooltipPiece: ComponentStory {
  let info = StoryInfo(id: "tooltipPiece", name: "Tooltip", tier: .component, description: "The heat map's tooltip, held up.")
  let swaps = Swaps(glass: [.heatmapTooltip])
  private let map: Heatmap

  init(_ env: StoryEnvironment) {
    map = Heatmap(docs: env.docs, days: env.days, measurer: env.measurer)
  }

  var controls: [StoryControl] { [] }

  private var day: Int? {
    map.strip.days.indices.filter { (-14...0).contains(map.strip.days[$0].offset) }
      .max { activity(map.strip.days[$0]) < activity(map.strip.days[$1]) }
  }

  private func activity(_ day: HeatDay) -> Int { day.collected.count + day.due.count + day.drafts.count }

  func contentBounds(in stage: CGRect) -> CGRect? {
    guard let day else { return nil }
    let size = map.tip(for: day).size
    return CGRect(x: (stage.midX - size.width / 2).rounded(), y: (stage.midY - size.height / 2).rounded(),
                  width: size.width, height: size.height)
  }

  func set(_ key: String, to value: Double) {}

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    guard let day, let box = contentBounds(in: stage) else { return }
    map.drawTip(ctx, map.tip(for: day), in: box)
  }
}
