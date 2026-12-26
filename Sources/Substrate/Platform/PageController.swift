import AppKit
import SubstrateCore
import ZeroKitCore
import ZeroKitMac
import ZeroKitUI
import ZeroKitUIAdapter

/// Adapts `Page` to ZeroKit's AppKit canvas: frames in, input translated to actions through
/// `InputMap`. Holds no state of its own beyond the page.
@MainActor
final class PageController: ZeroKitPageController {
  let page: Page
  /// Asks the canvas for a frame. Set by the host; a closure so the page never sees the view.
  var requestRender: () -> Void = {}

  init(page: Page) {
    self.page = page
    page.requestRender = { [weak self] in self?.requestRender() }
    page.copyToClipboard = { text in
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(text, forType: .string)
    }
    page.saveFiles = { Self.save($0) }
    page.tooling?.chooseImage = { [weak self] done in
      let panel = NSOpenPanel()
      panel.allowedContentTypes = [.image]
      panel.allowsMultipleSelection = false
      panel.message = "Choose an image for the glass backdrop"
      panel.begin { response in
        guard response == .OK, let url = panel.url else { return }
        done(url)
        self?.requestRender()
      }
    }
  }

  /// Asks where to save one file, or a folder for several, and writes them there. Nothing is written
  /// over in a folder: a name already taken gets a number.
  private static func save(_ files: [InvoicePDF.File]) {
    func write(_ file: InvoicePDF.File, to url: URL) throws { try file.data.write(to: url, options: .atomic) }
    if files.count == 1, let file = files.first {
      let panel = NSSavePanel()
      panel.nameFieldStringValue = file.name
      panel.allowedContentTypes = [.pdf]
      panel.begin { response in
        guard response == .OK, let url = panel.url else { return }
        do { try write(file, to: url) } catch { NSAlert(error: error).runModal() }
      }
    } else if !files.isEmpty {
      let panel = NSOpenPanel()
      panel.canChooseFiles = false
      panel.canChooseDirectories = true
      panel.canCreateDirectories = true
      panel.prompt = "Save"
      panel.message = "Choose a folder for \(files.count) PDFs"
      panel.begin { response in
        guard response == .OK, let folder = panel.url else { return }
        do {
          for file in files { try write(file, to: freeURL(for: file.name, in: folder)) }
        } catch { NSAlert(error: error).runModal() }
      }
    }
  }

  private static func freeURL(for name: String, in folder: URL) -> URL {
    let whole = folder.appendingPathComponent(name)
    let base = whole.deletingPathExtension().lastPathComponent, ext = whole.pathExtension
    var url = whole, n = 2
    while FileManager.default.fileExists(atPath: url.path) {
      url = folder.appendingPathComponent("\(base) \(n).\(ext)")
      n += 1
    }
    return url
  }

  private var pointerPt: CGPoint?

  private func perform(_ action: Action) {
    if page.apply(action) { requestRender() }
  }

  // MARK: Frames

  func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
    let waiting = page.ui.step(dt: Double(dt), now: now)
    return page.advance(dtMs: Double(dt) * 1000) || waiting
  }

  func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?,
                  focusedID: String?, pointerPt: CGPoint?) {
    page.build(ctx, viewport: viewportPt, pointer: pointerPt)
  }

  var componentRuntime: UIRuntime? { page.ui.runtime }

  // MARK: Input

  func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
    // VoiceOver's presses and the keyboard's come here.
    if page.open.takesEveryPress, page.open.press(at: pointPt) {
      _ = page.open.release(at: pointPt)
      requestRender()
      return
    }
    if page.ui.press(id) { return }
    if let action = InputMap.action(forHit: id) { perform(action) }
  }

  func handleHover(id: String?, pointerPt: CGPoint?) {
    self.pointerPt = pointerPt
    page.ui.pointerMoved(to: pointerPt)
    if page.pointerMoved(to: pointerPt, over: id) { requestRender() }
  }

  /// The panel scrolls with the trackpad (finger and momentum, 1:1, one resampled delta per frame
  /// from the canvas, momentum damped by `momentumFriction`) and the wheel (eased); its edges are
  /// elastic only with `page.bounces` (the web sets `overscroll-behavior: none`).
  func handleVerticalScroll(deltaY: Float, isPrecise: Bool, began: Bool, ended: Bool, isMomentum: Bool,
                            viewportPt: CGSize) {
    // ⌘-scroll zooms a page that can; its momentum is dropped.
    // What's under the inspector doesn't move with it.
    let isCovered = isUnderInspector(pointerPt)
    if !isCovered, page.open.zooms, NSEvent.modifierFlags.contains(.command) {
      if !isMomentum, page.open.zoom(by: exp(CGFloat(-deltaY) * 0.01)) { requestRender() }
      return
    }
    var needsFrame = false
    // The parts first; what they don't take is the page's.
    if page.ui.scroll(dy: deltaY, isPrecise: isPrecise, began: began, ended: ended, isMomentum: isMomentum) {
      needsFrame = true
    } else if !isCovered, deltaY != 0 || !isPrecise {
      needsFrame = page.open.scroll(by: CGFloat(deltaY), wheel: !isPrecise, momentum: isMomentum)
    }
    if ended { needsFrame = page.open.endScroll() || needsFrame }
    if needsFrame { requestRender() }
  }

  func handleVerticalScroll(deltaY: Float, isPrecise: Bool, began: Bool, ended: Bool, viewportPt: CGSize) {
    handleVerticalScroll(deltaY: deltaY, isPrecise: isPrecise, began: began, ended: ended, isMomentum: false,
                         viewportPt: viewportPt)
  }

  var verticalMomentumFriction: Double { page.momentumFriction }

  /// Sideways swipes over a scroll zone: the finger's movement, resampled to one delta a frame by the canvas.
  func handleHorizontalScroll(zoneID: String, deltaX: Float, isPrecise: Bool, began: Bool, ended: Bool,
                              isMomentum: Bool, cancelled: Bool, viewportPt: CGSize) {
    let swipe = PanelSwipe(zone: zoneID, dx: CGFloat(deltaX), began: began, ended: ended, isMomentum: isMomentum, cancelled: cancelled)
    if page.open.swipe(swipe) { requestRender() }
  }

  func handleHorizontalScroll(zoneID: String, deltaX: Float, isPrecise: Bool, began: Bool, ended: Bool,
                              viewportPt: CGSize) {
    handleHorizontalScroll(zoneID: zoneID, deltaX: deltaX, isPrecise: isPrecise, began: began, ended: ended,
                           isMomentum: false, cancelled: false, viewportPt: viewportPt)
  }

  /// A press in the search field focuses it; a press anywhere else takes focus away.
  func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
    if page.tooling?.press(at: pointPt, clickCount: clickCount, modifiers: modifiers) == true {
      requestRender()
      return true
    }
    if page.open.pressBeforeParts(at: pointPt, modifiers: modifiers) {
      requestRender()
      return true
    }
    // A press on a control is the control's: it acts on release.
    if page.ui.pointerDown(at: pointPt, clickCount: clickCount, modifiers: modifiers) {
      // The search field's own presses focus it, and the page hears of that from the field.
      if !page.isSearchControlFocused { perform(.blurSearch) }
      return true
    }
    perform(.blurSearch)
    guard page.open.press(at: pointPt) else { return false }
    if page.open.cursor(at: pointPt) == .grabbing { NSCursor.closedHand.set() }
    requestRender()
    return true
  }

  func handlePointerDrag(pointPt: CGPoint) {
    pointerPt = pointPt
    page.ui.pointerDragged(to: pointPt)
    if let tooling = page.tooling, tooling.isPressed {
      tooling.drag(to: pointPt)
      return requestRender()
    }
    if page.open.drag(to: pointPt) { requestRender() }
  }

  func handlePointerUp(pointPt: CGPoint) {
    page.ui.pointerUp(at: pointPt)
    if let tooling = page.tooling, tooling.isPressed {
      tooling.release()
      return requestRender()
    }
    let wasGrabbing = page.open.cursor(at: pointPt) == .grabbing
    if page.open.release(at: pointPt) { requestRender() }
    // The canvas only updates the pointer on moves.
    if wasGrabbing { (preferredCursor(for: nil, pointPt: pointPt) ?? .arrow).set() }
  }

  /// The window stopped being key with the button down, and the canvas won't send its release: what was held is let
  /// go where the pointer last was, or the page stays pressed until the next whole click.
  func cancelActiveGestures() {
    page.ui.runtime.cancelInput()
    if let tooling = page.tooling, tooling.isPressed {
      tooling.release()
    } else {
      _ = page.open.release(at: pointerPt ?? .zero)
    }
    requestRender()
  }

  /// A right click is a part's first, for one that shows a menu of its own.
  func contextMenu(at pointPt: CGPoint, hit: HitRegion?, defaultMenu: NSMenu?) -> NSMenu? {
    page.ui.secondaryDown(at: pointPt) ? nil : defaultMenu
  }

  /// An open hand over the timeline's brush, a closed one while it's held.
  func preferredCursor(for hoveredID: String?, pointPt: CGPoint) -> NSCursor? {
    if page.tooling?.wantsCrosshair(at: pointPt) == true { return .crosshair }
    if isUnderInspector(pointPt) { return nil }
    return switch page.open.cursor(at: pointPt) {
    case .grab: .openHand
    case .grabbing: .closedHand
    case nil: nil
    }
  }

  /// Whether `point` is on the inspector, in a build that has one: what's under it isn't scrolled, zoomed or pointed at.
  private func isUnderInspector(_ point: CGPoint?) -> Bool {
    point.flatMap { page.tooling?.covers($0) } == true
  }

  /// A pinch zooms a page that can, about the pointer.
  func handlePinch(magnificationDelta: Float, phase: NSEvent.Phase, timestamp: Double) {
    guard !isUnderInspector(pointerPt) else { return }
    if page.open.zoom(by: 1 + CGFloat(magnificationDelta)) { requestRender() }
  }

  /// The focused part comes before the page. What neither takes is the text system's.
  func handleKeyDown(_ event: KeyEvent) -> Bool {
    let isUsed = page.tooling?.key(event) == true || page.open.keyBeforeParts(event) || page.ui.key(event, editing: readActiveTextEditor()) || page.open.key(event)
    if isUsed { requestRender() }
    return isUsed
  }

  func handleKeyUp(_ event: KeyEvent) {
    if page.tooling?.keyUp(event) == true || page.open.keyUp(event) { requestRender() }
  }

  func handleSystemPreferencesChanged(reduceMotion: Bool, reduceTransparency: Bool, increaseContrast: Bool) {
    page.reduceMotion = reduceMotion
    page.remeasure()
    requestRender()
  }

  // MARK: Text input

  var activeTextInputContext: ActiveTextInputContext? {
    if let editor = page.ui.activeEditor {
      return ActiveTextInputContext(id: editor.id, rectPt: editor.frame, layout: editor.layout, multiline: editor.isMultiline, textRectPt: editor.textRect)
    }
    return nil
  }

  func readActiveTextEditor() -> TextEditorState? {
    if let editor = page.ui.activeEditor { return editor.state }
    return page.state.isSearchFocused ? page.state.search : nil
  }

  func mutateActiveTextEditor(_ mutate: (inout TextEditorState) -> Void) {
    if page.ui.activeEditor != nil {
      page.ui.editText(mutate)
    } else {
      page.editSearch(mutate)
    }
    requestRender()
  }
}
