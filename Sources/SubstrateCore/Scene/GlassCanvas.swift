import CoreGraphics
import ZeroKitCore

/// One of the app's glass components on the Liquid Glass canvas: its own story, so it works as it
/// does anywhere, drawn in a stage centred on the place it was put.
@MainActor
final class GlassCanvasItem {
  let id: String
  let name: String
  let story: any ComponentStory
  /// What Option-drag takes hold of, centred on `center`.
  let size: CGSize
  /// The story's stage is centred this far from `center`, for a story that doesn't draw in the middle.
  private let stageOffset: CGSize
  /// From the canvas's top-left (pt). Until first drawn, fractions of the canvas.
  var center: CGPoint
  let home: CGPoint
  var isPlaced = false
  private var isHidden = false

  init(_ story: any ComponentStory, named: String? = nil, size: CGSize, at home: CGPoint, stageOffset: CGSize = .zero) {
    id = story.info.id
    name = named ?? story.info.name
    self.story = story
    self.size = size
    self.home = home
    self.stageOffset = stageOffset
    center = home
  }

  /// A story that can dismiss itself (the selection bar's ×) says whether it's up.
  private var shownControl: StoryControl? { story.controls.first { $0.key == "shown" } }

  var isShown: Bool {
    get { !isHidden && shownControl?.value != 0 }
    set {
      isHidden = !newValue
      if newValue, shownControl != nil { story.set("shown", to: 1) }
      if !newValue { story.leave() }
    }
  }

  func place(in canvas: CGRect) {
    guard !isPlaced else { return }
    isPlaced = true
    center = CGPoint(x: (home.x * canvas.width).rounded(), y: (home.y * canvas.height).rounded())
  }

  func bounds(in canvas: CGRect) -> CGRect {
    CGRect(x: canvas.minX + center.x - size.width / 2, y: canvas.minY + center.y - size.height / 2,
           width: size.width, height: size.height)
  }

  func stage(in canvas: CGRect) -> CGRect {
    canvas.offsetBy(dx: center.x - canvas.width / 2 + stageOffset.width,
                    dy: center.y - canvas.height / 2 + stageOffset.height)
  }

  /// Every control and button the app draws in glass, and its search field.
  static func all(_ env: StoryEnvironment) -> [GlassCanvasItem] {
    var env = env
    env.idPrefix = "glass."
    let period = PeriodBarStory(env), layout = LayoutToggleStory(env), search = SearchFieldStory(env)
    let filter = FilterMenuStory(env), selection = CommandsStory(env)
    filter.set("behind", to: Double(StoryBackdrop.canvas.rawValue))
    selection.set("behind", to: Double(StoryBackdrop.canvas.rawValue))
    selection.keepsSelection = true
    // That story stands its bar this far under its stage's middle.
    let barDrop = 200 - SelectionBarLayout.bottomInset - SelectionBarLayout.height / 2
    return [
      GlassCanvasItem(period, size: CGSize(width: 560, height: PeriodBarMetrics.height), at: CGPoint(x: 0.5, y: 0.16)),
      GlassCanvasItem(search, size: CGSize(width: 320, height: PeriodBarMetrics.height), at: CGPoint(x: 0.64, y: 0.34)),
      GlassCanvasItem(layout, size: CGSize(width: PageLayout.viewToggleWidth, height: PageLayout.controlHeight),
                      at: CGPoint(x: 0.16, y: 0.34)),
      // The filter story draws its button left of and above its stage's middle.
      GlassCanvasItem(filter, size: CGSize(width: 90, height: PageLayout.controlHeight), at: CGPoint(x: 0.16, y: 0.50),
                      stageOffset: CGSize(width: 140, height: 199)),
      GlassCanvasItem(selection, named: "Selection bar", size: CGSize(width: 340, height: SelectionBarLayout.height),
                      at: CGPoint(x: 0.5, y: 0.86), stageOffset: CGSize(width: 0, height: -barDrop)),
    ]
  }
}
