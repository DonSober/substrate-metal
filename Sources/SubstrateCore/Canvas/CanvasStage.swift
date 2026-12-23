import CoreGraphics
import ZeroKitCore
import ZeroKitUIAdapter

/// A view's live canvas: the pieces its toggles bring on, working as they do anywhere, over a
/// backdrop. Option-drag moves one, and the positions are kept until the app quits.
@MainActor
final class CanvasStage {
  var items: [CanvasItem]
  var backdrop = CanvasBackdrop()
  /// The pieces on it now, as the view's toggles say.
  var live: () -> [CanvasItem] = { [] }
  /// Drawn behind the pieces in the backdrop's place.
  var page: ((RenderContext, CGRect) -> Void)?
  private let ui: ZeroKitRenderer
  private var pointer: CGPoint?
  private var moving: (item: CanvasItem, grab: CGSize)?
  /// A press on the canvas, held: its pieces hear of the drag.
  private var holdsCanvas = false
  private(set) var frame: CGRect = .zero
  /// The stage's zoom, from the last draw.
  private weak var zoom: StageZoom?
  /// A press on the bare backdrop while zoomed, dragging the view.
  private var panning: CGPoint?
  /// What was on it last, to let go of what has left.
  private var wasLive: [CanvasItem] = []

  init(items: [CanvasItem], ui: ZeroKitRenderer) {
    self.items = items
    self.ui = ui
  }

  var hasMoved: Bool { items.contains(where: \.isMoved) }

  func putBack() {
    for item in items {
      item.center = item.home
      item.isPlaced = false
      item.isMoved = false
    }
  }

  /// Pieces that are no longer on it let go of their hovers, presses and menus.
  func settle() {
    let now = live()
    for item in wasLive where !now.contains(where: { $0 === item }) { item.story.leave() }
    wasLive = now
  }

  /// `backdrop` off leaves the page bare. `outlined`: the pieces to pick out.
  func draw(_ ctx: RenderContext, in stage: CGRect, zoom: StageZoom, showsBackdrop: Bool, outlined: [CanvasItem]) {
    frame = stage
    self.zoom = zoom
    items.forEach { $0.place(in: stage) }
    settle()
    zoom.draw(ctx, in: stage) {
      if let page {
        page(ctx, stage)
      } else if showsBackdrop {
        backdrop.draw(ctx, in: stage)
      } else {
        ctx.addRect(stage, radiusPt: 12, fill: .zero, border: DialStyle.border, borderWidthPt: 1, layer: .baseChrome)
      }
      ctx.withClip(stage) {
        let pointer = canvasPoint(self.pointer)
        for item in live() { item.story.draw(in: ctx, stage: item.stage(in: stage), pointer: pointer) }
        for item in outlined {
          ctx.addRect(item.bounds(in: stage).insetBy(dx: -8, dy: -8), radiusPt: 12, fill: .zero, border: DialStyle.focus,
                      borderWidthPt: 1.5, layer: .overlay)
        }
      }
    }
    let note = "Option-drag to move · ⌘-click to tune one"
    let width = ctx.atlas.measureWidth(text: note, role: .systemMedium, sizePt: 12)
    _ = ctx.drawText(note, xPt: Float((stage.midX - width / 2).rounded()),
                     yPt: DialStyle.top(centringCapsOn: stage.maxY - 16, size: 12, scale: CGFloat(ctx.scale)),
                     role: .systemMedium, sizePt: 12, color: DialStyle.textSecondary, layer: .overlay)
  }

  // MARK: Input

  /// A point in the pieces' own space, if it's on the canvas.
  private func canvasPoint(_ point: CGPoint?) -> CGPoint? {
    point.flatMap { frame.contains($0) ? zoom?.content($0) ?? $0 : nil }
  }

  /// The piece under a point, the topmost first.
  func item(at point: CGPoint) -> CanvasItem? {
    guard let p = canvasPoint(point) else { return nil }
    return live().last { $0.bounds(in: frame).contains(p) }
  }

  func pointerMoved(to point: CGPoint?) {
    pointer = point
    for item in live() { item.story.pointerMoved(to: canvasPoint(point)) }
  }

  /// Option held: takes hold of the piece under the pointer. Returns whether there is one.
  func beginMove(at point: CGPoint) -> Bool {
    guard let p = canvasPoint(point), let item = item(at: point) else { return false }
    let bounds = item.bounds(in: frame)
    moving = (item, CGSize(width: p.x - bounds.midX, height: p.y - bounds.midY))
    return true
  }

  func press(at point: CGPoint) -> Bool {
    pointer = point
    if let p = canvasPoint(point) {
      holdsCanvas = true
      for item in live() { item.story.press(at: p) }
      if zoom?.isZoomed == true, item(at: point) == nil { panning = point }
    }
    return holdsCanvas
  }

  func dragged(to point: CGPoint) {
    pointer = point
    guard let zoom else { return }
    if let from = panning {
      panning = point
      zoom.pan(dx: from.x - point.x, dy: from.y - point.y)
      return
    }
    let p = zoom.content(point)
    if let (item, grab) = moving {
      let s = frame
      // The centre stays on the canvas, so a piece can't be lost off its edge.
      item.center = CGPoint(x: (min(max(p.x - grab.width, s.minX), s.maxX) - s.minX).rounded(),
                            y: (min(max(p.y - grab.height, s.minY), s.maxY) - s.minY).rounded())
      item.isMoved = true
    } else if holdsCanvas {
      for item in live() { item.story.dragged(to: p) }
    }
  }

  func released() {
    if holdsCanvas { for item in live() { item.story.released() } }
    holdsCanvas = false
    moving = nil
    panning = nil
  }

  /// A key for the pieces. `except`: those that don't get it.
  func key(_ event: KeyEvent, except: (CanvasItem) -> Bool = { _ in false }) -> Bool {
    // While one is being typed into, the others' shortcuts stay out of it.
    let listening = ui.activeEditor == nil ? live() : live().filter { $0.story is SearchFieldStory }
    return listening.contains { !except($0) && $0.story.key(event) }
  }

  func advance(dtMs: Double) -> Bool { live().reduce(false) { $1.story.advance(dtMs: dtMs) || $0 } }
  func tokensChanged() { items.forEach { $0.story.tokensChanged() } }
  func leave() {
    items.forEach { $0.story.leave() }
    holdsCanvas = false
    moving = nil
    panning = nil
  }
}
