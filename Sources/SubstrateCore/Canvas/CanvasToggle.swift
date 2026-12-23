import CoreGraphics
import ZeroKitCore
import ZeroKitUIAdapter

/// One thing a view's canvas can bring in or take out. It never adds a control to the panel; its own
/// settings, if it has any, open from the toggle and aren't saved.
struct CanvasToggle {
  let id: String
  let name: String
  /// What it brings in.
  let help: String
  var startsOn = false
  var hasSettings = false
}

/// Which of a view's toggles are on, kept until the app quits and skipped by undo.
struct ToggleState {
  private(set) var on: Set<String>
  /// The toggle shown alone, and what to go back to.
  private var solo: (id: String, before: Set<String>)?
  /// The toggle whose number key is down, and for how long it has been.
  private(set) var held: (id: String, ms: Double)?
  /// A key held this long flips back when it's let go; a shorter press stays.
  static let holdMs = 300.0

  init(_ toggles: [CanvasToggle]) { on = Set(toggles.filter(\.startsOn).map(\.id)) }

  func isOn(_ id: String) -> Bool { on.contains(id) }

  mutating func set(_ ids: Set<String>) {
    on = ids
    solo = nil
  }

  mutating func flip(_ id: String) { set(on.symmetricDifference([id])) }

  /// Only `id` on; again, the others back.
  mutating func soloOrRestore(_ id: String) {
    if let solo, solo.id == id {
      on = solo.before
      self.solo = nil
    } else {
      let before = solo?.before ?? on
      on = [id]
      solo = (id, before)
    }
  }

  /// A number key went down: flips at once, to show the difference.
  mutating func press(_ id: String) {
    guard held == nil else { return }
    flip(id)
    held = (id, 0)
  }

  mutating func release() {
    guard let held else { return }
    self.held = nil
    if held.ms >= Self.holdMs { flip(held.id) }
  }

  /// Returns whether a key is being timed, so frames keep coming.
  mutating func advance(dtMs: Double) -> Bool {
    guard held != nil else { return false }
    held!.ms += dtMs
    return held!.ms < Self.holdMs
  }
}

/// A view of one family of values on a live canvas.
@MainActor
protocol SystemView: LaidOutStory {
  /// Six at most.
  var toggles: [CanvasToggle] { get }
  /// Every piece its toggles can bring on: eight at most.
  var pieces: [CanvasItem] { get }
  var canvas: CanvasStage { get }
  var strip: ToggleStrip { get }
  var isEditingText: Bool { get }
}

/// What every view's canvas and toggles do alike.
extension SystemView {
  /// The toggles along the top, the canvas under them, Put back and a toggle's settings.
  func drawCanvas(_ ctx: RenderContext, _ frame: StoryFrame, _ host: StoryHost,
                  page: ((RenderContext, CGRect) -> Void)? = nil, showsBackdrop: Bool, outlined: [CanvasItem],
                  settings: @escaping (String, DialBuilder) -> Void) -> [DialHit] {
    let area = frame.area
    let width = max(120, frame.panel.minX - area.minX - 40)
    let top = CGRect(x: area.minX + 24, y: area.minY + 16, width: width, height: ToggleStrip.height)
    let stage = CGRect(x: top.minX, y: top.maxY + 8, width: width, height: area.height - 40 - ToggleStrip.height)
    canvas.page = page
    canvas.draw(ctx, in: stage, zoom: frame.zoom, showsBackdrop: showsBackdrop,
                outlined: outlined.filter { item in canvas.live().contains { $0 === item } })
    strip.draw(ctx, at: top.origin)
    strip.setups.draw(ctx, in: top, canvas: canvas)
    var hits: [DialHit] = []
    if canvas.hasMoved {
      let box = CGRect(x: stage.maxX - 92, y: stage.minY + 8, width: 84, height: 32)
      let b = DialBuilder(ctx: ctx, x: box.minX, width: box.width, top: box.minY, clip: box, hovered: frame.hovered,
                          panel: host.panel)
      b.buttons([(id: "cv.putBack", label: "Put back", style: .plain)])
      hits += b.hits
    }
    hits += strip.drawSettings(ctx, area: stage, panel: host.panel, hovered: frame.hovered,
                               help: { [unowned self] in help($0, host) }, rows: settings)
    return hits
  }

  func canvasPointerMoved(to point: CGPoint?, overSidebar: Bool, zoom: StageZoom) {
    guard !overSidebar else { return }
    canvas.pointerMoved(to: point.flatMap { strip.covers($0) ? nil : $0 })
  }

  /// Option held: a toggle goes solo, or a piece is taken hold of.
  func beginMove(at point: CGPoint, zoom: StageZoom) -> Bool {
    if let toggle = strip.toggle(at: point) {
      strip.state.soloOrRestore(toggle)
      return true
    }
    return !strip.covers(point) && canvas.beginMove(at: point)
  }

  func canvasDragged(to point: CGPoint, held: Bool, zoom: StageZoom, hits: [DialHit]) { canvas.dragged(to: point) }
  func canvasReleased(at point: CGPoint, held: Bool) { canvas.released() }
  func releaseKeys() { strip.state.release() }

  /// Number keys flip toggles, unless something is being typed into or a menu takes them; the rest
  /// go to the pieces. `passes`: pieces the number keys go past.
  func canvasKey(_ event: KeyEvent, passes: @escaping (CanvasItem) -> Bool = { $0.story is MenuPiece }) -> Bool {
    if isEditingText {
      let ends = [InputMap.escapeKeyCode, InputMap.returnKeyCode, InputMap.enterKeyCode].contains(event.keyCode)
      guard ends else { return false }
      endTextEditing()
      return true
    }
    let number = event.modifiers.isEmpty && strip.ui.activeEditor == nil
      ? Int(event.charactersIgnoringModifiers).flatMap { toggles.indices.contains($0 - 1) ? toggles[$0 - 1].id : nil }
      : nil
    // A menu held up for show takes no typing, so numbers pass it.
    if canvas.key(event, except: { number != nil && passes($0) }) { return true }
    guard let number else { return false }
    if !event.isRepeat { strip.state.press(number) }
    return true
  }
}
