import CoreGraphics
import Foundation
import ZeroKitMotion
import ZeroKitCore
import ZeroKitUIAdapter

/// What kind of component a story is about, in the order the playground lists them.
enum StoryTier: String, CaseIterable {
  case primitive = "Primitive"
  case component = "Component"
  case composite = "Composite"
}

/// A story's place in the playground and its heading.
struct StoryInfo {
  /// Stable key: it's the playground's `components/<id>`.
  let id: String
  let name: String
  let tier: StoryTier
  /// One line on what it is, shown above its stage.
  let description: String
  /// The app's scenes it shows besides the one it's named after, so they aren't listed as missing a
  /// story. Searching finds it by these too.
  var covers: [String] = []
}

/// One of the controls that say what a story shows, in the inspector's Content.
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
  /// Device pixels per point.
  let scale: () -> CGFloat
  /// Draws a table of invoices centred on a rect with the list's own scene; returns each row's rect.
  /// With `controls` the rows' checkboxes and menus are live; without, they're only drawn.
  let drawRows: (RenderContext, CGRect, DocRowStoryState, PageControls?) -> [CGRect]
  /// The renderer the stories' parts go through.
  let ui: ZeroKitRenderer
}

extension StoryEnvironment {
  /// The page's controls for one story, whose presses go to `press` by `HitID`.
  @MainActor
  func pageControls(_ story: String, press: @escaping (String) -> Void) -> PageControls {
    let controls = PageControls(ui: ui, prefix: "story.\(story).", isModal: false)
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

/// What a story chooses among named things, each with its default.
struct Swaps {
  /// The pieces of glass it draws, whose presets can be picked.
  var glass: [GlassSurface] = []
  /// The text and icons whose ink strength can be picked.
  var inks: [InkUse] = []
}

/// A component by itself, drawn by the app's own code, and everything it's made of. The playground shows it and the inspector's
/// sections come from what it declares; so does what's picked on the app's screens.
///
/// To add one: write it in `Stories/`, list it in `StoryShelf`, and put its design values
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
  /// The controls it's the home of, whose looks are tuned state by state.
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
  /// The part of a stage it draws in.
  func contentBounds(in stage: CGRect) -> CGRect?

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
  func cursor(at point: CGPoint?) -> TimelineCursor?
  /// A sideways swipe over a scroll zone the story registered. Returns whether it moved anything.
  func swipe(dx: CGFloat, onTimeline: Bool, began: Bool, ended: Bool, cancelled: Bool) -> Bool
  /// A vertical scroll over the stage. Returns whether it moved anything.
  func scroll(by dy: CGFloat) -> Bool
  /// Returns whether the story used the key.
  func key(_ event: KeyEvent) -> Bool
  /// Returns whether anything still moves.
  func advance(dtMs: Double) -> Bool
  /// A token changed: anything resting on the old values moves to the new ones.
  func tokensChanged()
  /// What to do to it, and when, for it to play one of its `motions`.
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
  func pointerMoved(to point: CGPoint?) {}
  func press(at point: CGPoint) {}
  func dragged(to point: CGPoint) {}
  func released() {}
  func cursor(at point: CGPoint?) -> TimelineCursor? { nil }
  func swipe(dx: CGFloat, onTimeline: Bool, began: Bool, ended: Bool, cancelled: Bool) -> Bool { false }
  func scroll(by dy: CGFloat) -> Bool { false }
  func key(_ event: KeyEvent) -> Bool { false }
  func advance(dtMs: Double) -> Bool { false }
  func tokensChanged() {}
  func leave() {}
}
