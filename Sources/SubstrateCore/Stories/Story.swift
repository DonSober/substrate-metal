import CoreGraphics
import Foundation
import ZeroKitMotion
import ZeroKitCore
import ZeroKitUIAdapter

/// The playground's tiers, in the sidebar's order (`playground/registry.ts`).
enum StoryTier: String, CaseIterable {
  case system = "System"
  case primitive = "Primitive"
  case component = "Component"
  case composite = "Composite"
  case prototype = "Prototype"
}

/// A story's place in the sidebar and its heading.
struct StoryInfo {
  /// Stable key: the sidebar row is `cb.story.<id>`.
  let id: String
  let name: String
  let tier: StoryTier
  /// One line on what it is, shown above the stage.
  let description: String
  /// The app's scenes it shows besides the one it's named after, so they aren't listed as missing a
  /// story. Searching finds it by these too.
  var covers: [String] = []
}

/// How every story's stage is set up: the panel's Stage folder. Nothing here is saved.
@MainActor
final class StageSettings {
  static let widths: [CGFloat] = [360, 520, 680]

  /// The stage's width, or nil for all there is.
  var width: CGFloat?
  /// Set here, or nil to follow the system's setting.
  var reduceMotion: Bool?
  var reduceTransparency: Bool?

  /// The part of the canvas a story draws in.
  func stage(in canvas: CGRect) -> CGRect {
    guard let width, width < canvas.width else { return canvas }
    return CGRect(x: (canvas.midX - width / 2).rounded(), y: canvas.minY, width: width, height: canvas.height)
  }

  /// Draws `body` with glass see-through or not, as set here.
  func draw(_ ctx: RenderContext, _ body: () -> Void) {
    ctx.withAccessibilityOverrides(increaseContrast: ctx.increaseContrast,
                                   reduceTransparency: reduceTransparency ?? ctx.reduceTransparency, body)
  }
}

/// One control in a story's Content folder. Its panel row is `cb.<key>`.
struct StoryControl {
  enum Kind {
    case slider(ClosedRange<Double>, step: Double, format: (Double) -> String)
    /// Options side by side; the value is the chosen one's index. `showsLabel` off gives them the
    /// whole row.
    case choice([String], showsLabel: Bool)
    /// A button. Neighbours share a row; a press sets it to 1.
    case button
  }

  let key: String
  let label: String
  let kind: Kind
  let value: Double
  /// What it does, for the panel's help mode and VoiceOver.
  let help: String

  static func slider(_ key: String, _ label: String, _ value: Double, _ range: ClosedRange<Double>, step: Double = 1,
                     help: String, format: @escaping (Double) -> String = { "\(Int($0.rounded()))" }) -> StoryControl {
    StoryControl(key: key, label: label, kind: .slider(range, step: step, format: format), value: value, help: help)
  }

  static func choice(_ key: String, _ label: String, _ options: [String], _ selected: Int, showsLabel: Bool = true,
                     help: String) -> StoryControl {
    StoryControl(key: key, label: label, kind: .choice(options, showsLabel: showsLabel), value: Double(selected), help: help)
  }

  static func button(_ key: String, _ label: String, help: String) -> StoryControl {
    StoryControl(key: key, label: label, kind: .button, value: 0, help: help)
  }

  static func toggle(_ key: String, _ label: String, _ on: Bool, help: String) -> StoryControl {
    choice(key, label, ["Off", "On"], on ? 1 : 0, help: help)
  }
}

/// What stories draw with, owned by the page.
@MainActor
struct StoryEnvironment {
  let docs: [Doc]
  let days: Days
  let avatars: Avatars
  let measurer: TextMeasuring
  let appearance: Appearance
  var reduceMotion: () -> Bool
  /// Device pixels per point, unzoomed.
  let scale: () -> CGFloat
  /// Draws a table of invoices centred on a rect with the list's own scene; returns each row's rect.
  /// With `controls` the rows' checkboxes and menus are live; without, they're only drawn.
  let drawRows: (RenderContext, CGRect, DocRowStoryState, PageControls?) -> [CGRect]
  /// The renderer the stories' parts go through.
  let ui: ZeroKitRenderer
  /// Before every `HitID` a story makes, so a second copy of it (on a view's canvas) has
  /// its own parts.
  var idPrefix = ""
}

extension StoryEnvironment {
  /// The page's controls for one story, whose presses go to `press` by `HitID`.
  @MainActor
  func pageControls(_ story: String, press: @escaping (String) -> Void) -> PageControls {
    let controls = PageControls(ui: ui, prefix: "\(idPrefix)story.\(story).", isModal: false)
    controls.activate = press
    return controls
  }
}

/// One moment of the run that makes a story play a transition.
struct DemoStep {
  /// From the start of the run.
  let atMs: Double
  let run: @MainActor () -> Void

  init(_ atMs: Double, _ run: @escaping @MainActor () -> Void) {
    self.atMs = atMs
    self.run = run
  }
}

/// The pointer going over controls, by hit id, and off again, or pressing each: what plays the fades of
/// hovers and presses. Nil for any other transition.
@MainActor
func fadeDemo(_ transition: String, _ ids: [String], _ controls: @escaping @MainActor () -> PageControls) -> [DemoStep]? {
  switch transition {
  case AppMotion.hoverFade.name:
    return (ids + [nil]).enumerated().map { i, id in DemoStep(400 + Double(i) * 700) { controls().point(at: id) } }
  case AppMotion.pressFade.name:
    return ids.enumerated().flatMap { i, id in
      let at = 400 + Double(i) * 900
      return [DemoStep(at) { controls().point(at: id) }, DemoStep(at + 300) { controls().point(at: id, .pressed) },
              DemoStep(at + 600) { controls().point(at: id) }]
    } + [DemoStep(400 + Double(ids.count) * 900) { controls().point(at: nil) }]
  default: return nil
  }
}

/// What a story's States folder has picked: one of its controls, and the state that control is held in, or
/// nil while it answers to the pointer.
struct StatePick: Equatable {
  var style: String
  var phase: PartPhase?
}

/// A page of the component browser: usually one component on its own, drawn by the app's own code.
/// Such a story declares its controls, tokens and transitions, and its panel and stage come from
/// them (`StoryPanel.swift`); one that lays itself out is a `LaidOutStory`. Points are in the stage's
/// own space (as at 100% zoom), except in the `canvas…` calls.
///
/// To add one: write it in `Stories/`, list it in `ComponentBrowser.init`, and put its design values
/// in `AppTokens` (see docs/PLAYGROUND.md). List any other scene it shows in its info's `covers`.
@MainActor
protocol ComponentStory: AnyObject {
  var info: StoryInfo { get }
  var controls: [StoryControl] { get }
  /// The design values it's made of, tuned here and read by the app.
  var tokens: [Token] { get }
  /// The colours it's drawn in, and the strengths of its inks.
  var paints: [StoryPaint] { get }
  /// The text styles it sets.
  var styles: [TextToken] { get }
  /// The transitions it plays.
  var motions: [MotionPreset] { get }
  /// The controls it's the home of, whose looks its panel tunes state by state.
  var states: [StateStyle] { get }
  /// Where the state of those controls comes from, for the panel to hold one in a state.
  var stateSources: [ControlStates] { get }
  /// A state was picked: brings the control into view, if it's somewhere that opens.
  func prepare(for style: StateStyle)
  /// The stories of the components inside it, by id, where their own values are tuned.
  var parts: [String] { get }
  /// A quiet line under the stage.
  var note: String? { get }
  /// What it chooses among named things.
  var swaps: Swaps { get }
  /// The values it's the home of, for the finder (`ValueFind.swift`).
  var values: [FoundValue] { get }
  /// The part of a stage it draws in, for a canvas to place it and take hold of it.
  func contentBounds(in stage: CGRect) -> CGRect?

  // The browser's side. A component on a stage takes all of these from `StoryPanel.swift`.

  /// Which scroll position its panel keeps.
  var panelID: String { get }
  var followsPlaybackSpeed: Bool { get }
  /// The panel's control held down, for one that keeps its own.
  var pressedControl: String? { get }
  /// What of it is being edited, so undo can go back there.
  var selection: String? { get }
  var hasUnsaved: Bool { get }
  func restore(selection: String, _ host: StoryHost)
  /// The finder picked one of its `values`: opens it, with something that uses it in view. `story`
  /// is a component that does.
  func open(value name: String, usedBy story: String?, _ host: StoryHost)
  /// It was just picked.
  func shown()
  func endTextEditing()
  /// ⌘-clicked: returns whether it picked something, or let go of what was picked.
  func select(at point: CGPoint) -> Bool
  /// A number key let go.
  func releaseKeys()
  /// Controls outside its panel that the panel's help mode explains.
  var stripControls: [DialControl] { get }
  /// Option held: returns whether the press took hold of something to move.
  func beginMove(at point: CGPoint, zoom: StageZoom) -> Bool
  /// Draws everything but the panel. Returns what there is to press.
  func drawStage(_ ctx: RenderContext, _ frame: StoryFrame, _ host: StoryHost) -> [DialHit]
  func canvasPointerMoved(to point: CGPoint?, overSidebar: Bool, zoom: StageZoom)
  func canvasPress(at point: CGPoint, in area: CGRect, zoom: StageZoom, hits: [DialHit]) -> Bool
  func canvasDragged(to point: CGPoint, held: Bool, zoom: StageZoom, hits: [DialHit])
  func canvasReleased(at point: CGPoint, held: Bool)
  func sections(_ ctx: RenderContext, _ host: StoryHost) -> [PanelSection]
  func help(_ id: String, _ host: StoryHost) -> String?
  func handle(_ event: PanelEvent, _ host: StoryHost)

  /// A control changed: a slider's value, or a choice's index.
  func set(_ key: String, to value: Double)
  /// `pointer`: where it is on the stage, if it's there.
  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?)
  func pointerMoved(to point: CGPoint?)
  func press(at point: CGPoint)
  /// The press moved, still held: anywhere, off the stage too. Then it let go.
  func dragged(to point: CGPoint)
  func released()
  /// The pointer the story wants at `point`.
  func cursor(at point: CGPoint?) -> Page.HeatmapCursor?
  /// A sideways swipe over a scroll zone the story registered. Returns whether it moved anything.
  func swipe(dx: CGFloat, onTimeline: Bool, began: Bool, ended: Bool, cancelled: Bool) -> Bool
  /// A vertical scroll over the stage at 100% (zoomed, it pans). Returns whether it moved anything.
  func scroll(by dy: CGFloat) -> Bool
  /// Returns whether the story used the key.
  func key(_ event: KeyEvent) -> Bool
  /// Returns whether anything still moves.
  func advance(dtMs: Double) -> Bool
  /// A token changed: anything resting on the old values moves to the new ones.
  func tokensChanged()
  /// What to do to it, and when, for it to play one of its `motions`. Motion runs this.
  func demo(_ transition: String) -> [DemoStep]
  /// Another story was picked.
  func leave()
}

extension ComponentStory {
  func demo(_ transition: String) -> [DemoStep] { [] }
  var tokens: [Token] { [] }
  var paints: [StoryPaint] { [] }
  var styles: [TextToken] { [] }
  var motions: [MotionPreset] { [] }
  var states: [StateStyle] { [] }
  var stateSources: [ControlStates] { [] }
  func prepare(for style: StateStyle) {}
  var parts: [String] { [] }
  var note: String? { nil }
  var swaps: Swaps { Swaps() }
  func contentBounds(in stage: CGRect) -> CGRect? { nil }
  func select(at point: CGPoint) -> Bool { false }
  func releaseKeys() {}
  var stripControls: [DialControl] { [] }
  func pointerMoved(to point: CGPoint?) {}
  func press(at point: CGPoint) {}
  func dragged(to point: CGPoint) {}
  func released() {}
  func cursor(at point: CGPoint?) -> Page.HeatmapCursor? { nil }
  func swipe(dx: CGFloat, onTimeline: Bool, began: Bool, ended: Bool, cancelled: Bool) -> Bool { false }
  func scroll(by dy: CGFloat) -> Bool { false }
  func key(_ event: KeyEvent) -> Bool { false }
  func advance(dtMs: Double) -> Bool { false }
  func tokensChanged() {}
  func leave() {}
}
