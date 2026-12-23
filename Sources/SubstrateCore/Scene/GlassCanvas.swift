import CoreGraphics
import ZeroKitCore

/// One of the app's glass components on the Liquid Glass canvas: its own story, so it works as it
/// does anywhere, drawn in a stage centred on the place it was put.
@MainActor
final class GlassCanvasItem {
  let id: String
  let name: String
  let story: any ComponentStory
  /// From the canvas's top-left (pt). Until first drawn, fractions of the canvas.
  var center: CGPoint
  let home: CGPoint
  var isPlaced = false
  private var isHidden = false

  init(_ story: any ComponentStory, named: String? = nil, at home: CGPoint) {
    id = story.info.id
    name = named ?? story.info.name
    self.story = story
    self.home = home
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

  /// Where the story draws on a stage the size of the canvas.
  private func content(in canvas: CGRect) -> CGRect {
    story.contentBounds(in: canvas) ?? canvas
  }

  /// What Option-drag takes hold of, centred on `center`.
  func bounds(in canvas: CGRect) -> CGRect {
    let size = content(in: canvas).size
    return CGRect(x: canvas.minX + center.x - size.width / 2, y: canvas.minY + center.y - size.height / 2,
                  width: size.width, height: size.height)
  }

  /// A stage the size of the canvas, placed so the story draws at `center`.
  func stage(in canvas: CGRect) -> CGRect {
    let content = content(in: canvas)
    return canvas.offsetBy(dx: center.x - canvas.width / 2 - (content.midX - canvas.midX),
                           dy: center.y - canvas.height / 2 - (content.midY - canvas.midY))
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
    return [
      GlassCanvasItem(period, at: CGPoint(x: 0.5, y: 0.16)),
      GlassCanvasItem(search, at: CGPoint(x: 0.64, y: 0.34)),
      GlassCanvasItem(layout, at: CGPoint(x: 0.16, y: 0.34)),
      GlassCanvasItem(filter, at: CGPoint(x: 0.16, y: 0.50)),
      GlassCanvasItem(selection, named: "Selection bar", at: CGPoint(x: 0.5, y: 0.86)),
    ]
  }
}
