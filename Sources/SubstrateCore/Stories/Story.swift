import CoreGraphics
import Foundation
import SubstrateMotion
import ZeroKitCore
import ZeroKitUIAdapter

/// The playground's tiers, in the sidebar's order (`playground/registry.ts`).
enum StoryTier: String, CaseIterable {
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
  /// Before every `HitID` a story makes, so a second copy of it (on the Liquid Glass canvas) has
  /// its own parts.
  var idPrefix = ""
}

extension StoryEnvironment {
  /// The page's controls for one story, whose presses go to `press` by `HitID`.
  @MainActor
  func pageControls(_ story: String, press: @escaping (String) -> Void) -> PageControls {
    let controls = PageControls(ui: ui, prefix: "\(idPrefix)story.\(story).")
    controls.activate = press
    return controls
  }
}

/// One component on its own, drawn by the app's own code. A story declares its controls, tokens and
/// transitions; `ComponentBrowser` builds the panel from them, saves the tokens, zooms the stage and
/// sets its playback speed. Points are in the stage's own space (as at 100% zoom).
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
  var paints: [Paint] { get }
  /// The text styles it sets.
  var styles: [TextToken] { get }
  /// The transitions it plays.
  var motions: [MotionPreset] { get }
  /// A quiet line under the stage.
  var note: String? { get }
  /// The pieces of glass it draws, whose presets its panel picks.
  var glassSurfaces: [GlassSurface] { get }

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
  /// Another story was picked.
  func leave()
}

extension ComponentStory {
  var tokens: [Token] { [] }
  var paints: [Paint] { [] }
  var styles: [TextToken] { [] }
  /// Every value of its own that Save writes.
  var allTokens: [Token] { tokens + paints.flatMap(\.tokens) + styles.flatMap(\.parts) }
  var motions: [MotionPreset] { [] }
  var note: String? { nil }
  var glassSurfaces: [GlassSurface] { [] }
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

/// What lies under a component that floats over the page: glass needs something to bend.
enum StoryBackdrop: Int {
  case canvas, invoices

  static func control(_ value: StoryBackdrop) -> StoryControl {
    .choice("behind", "Behind", ["Canvas", "Invoices"], value.rawValue,
            help: "What's under the glass: the empty canvas, or a table of invoices.")
  }

  @MainActor
  func draw(_ ctx: RenderContext, _ stage: CGRect, _ env: StoryEnvironment) {
    guard self == .invoices else { return }
    _ = env.drawRows(ctx, stage, DocRowStoryState(docs: Array(env.docs.prefix(6)), selected: [], selecting: false, hovered: nil), nil)
  }
}
