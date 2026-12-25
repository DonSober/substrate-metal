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
    page.chooseImage = { [weak self] done in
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
    // The component browser handles its own presses (VoiceOver's and the keyboard's come here), so
    // a component shown there never acts on the page behind it.
    if page.isPlaygroundActive, page.playgroundPointerDown(at: pointPt) {
      page.playgroundPointerUp(at: pointPt)
      requestRender()
      return
    }
    if page.ui.press(id) { return }
    if let action = InputMap.action(forHit: id) { perform(action) }
  }

  func handleHover(id: String?, pointerPt: CGPoint?) {
    page.ui.pointerMoved(to: pointerPt)
    if page.pointerMoved(to: pointerPt, over: id) { requestRender() }
  }

  /// The panel scrolls with the trackpad (finger and momentum, 1:1, one resampled delta per frame
  /// from the canvas, momentum damped by `momentumFriction`) and the wheel (eased); its edges are
  /// elastic only with `page.bounces` (the web sets `overscroll-behavior: none`).
  func handleVerticalScroll(deltaY: Float, isPrecise: Bool, began: Bool, ended: Bool, isMomentum: Bool,
                            viewportPt: CGSize) {
    // ⌘-scroll zooms the component browser's stage; its momentum is dropped.
    if page.isPlaygroundActive, NSEvent.modifierFlags.contains(.command) {
      if !isMomentum, page.zoomStage(by: exp(CGFloat(-deltaY) * 0.01)) { requestRender() }
      return
    }
    var needsFrame = false
    // The playground's panels scroll as parts; what they don't take goes to the stage.
    if page.isPlaygroundActive || page.isMadeOfParts,
       page.ui.scroll(dy: deltaY, isPrecise: isPrecise, began: began, ended: ended, isMomentum: isMomentum) {
      needsFrame = true
    } else if deltaY != 0 || !isPrecise {
      needsFrame = page.scroll(by: CGFloat(deltaY), wheel: !isPrecise, momentum: isMomentum)
    }
    if ended { needsFrame = page.endScroll() || needsFrame }
    if needsFrame { requestRender() }
  }

  func handleVerticalScroll(deltaY: Float, isPrecise: Bool, began: Bool, ended: Bool, viewportPt: CGSize) {
    handleVerticalScroll(deltaY: deltaY, isPrecise: isPrecise, began: began, ended: ended, isMomentum: false,
                         viewportPt: viewportPt)
  }

  var verticalMomentumFriction: Double { page.momentumFriction }

  /// Sideways swipes over the heat map or its timeline: the finger's movement, resampled to one
  /// delta a frame by the canvas. macOS's momentum is ignored: on lift the map coasts onto a week
  /// by itself.
  func handleHorizontalScroll(zoneID: String, deltaX: Float, isPrecise: Bool, began: Bool, ended: Bool,
                              isMomentum: Bool, cancelled: Bool, viewportPt: CGSize) {
    if zoneID == Page.stageZoomZoneID {
      if page.panStage(dx: CGFloat(deltaX)) { requestRender() }
      return
    }
    let onTimeline = zoneID == Page.heatmapTimelineZoneID
    guard zoneID == Page.heatmapZoneID || onTimeline, !isMomentum else { return }
    if page.swipeHeatmap(by: CGFloat(deltaX), onTimeline: onTimeline, began: began, ended: ended,
                         cancelled: cancelled) {
      requestRender()
    }
  }

  func handleHorizontalScroll(zoneID: String, deltaX: Float, isPrecise: Bool, began: Bool, ended: Bool,
                              viewportPt: CGSize) {
    handleHorizontalScroll(zoneID: zoneID, deltaX: deltaX, isPrecise: isPrecise, began: began, ended: ended,
                           isMomentum: false, cancelled: false, viewportPt: viewportPt)
  }

  /// A press in the search field focuses it; a press anywhere else takes focus away.
  func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
    if page.isPlaygroundActive {
      // Option takes hold of a component to move it, before its own parts hear of the press.
      if modifiers.contains(.option), page.playgroundBeginMove(at: pointPt) { return true }
      // ⌘ picks a piece on a view's canvas, instead of using it.
      if modifiers.contains(.command), page.playgroundSelect(at: pointPt) {
        requestRender()
        return true
      }
      // A story's parts first: its menus take their own presses.
      if page.ui.pointerDown(at: pointPt, clickCount: clickCount, modifiers: modifiers) { return true }
      if page.playgroundPointerDown(at: pointPt) {
        perform(.blurSearch)
        if page.heatmapCursor(at: pointPt) == .grabbing { NSCursor.closedHand.set() }
        requestRender()
        return true
      }
      return false
    }
    if page.isMadeOfParts {
      perform(.blurSearch)
      return page.ui.pointerDown(at: pointPt, clickCount: clickCount, modifiers: modifiers)
    }
    // A press on a control is the control's: it acts on release.
    if page.ui.pointerDown(at: pointPt, clickCount: clickCount, modifiers: modifiers) {
      // The search field's own presses focus it, and the page hears of that from the field.
      if !page.isSearchControlFocused { perform(.blurSearch) }
      return true
    }
    perform(.blurSearch)
    // A press on the moving heat map brakes it, and does nothing else. A press on its timeline
    // grabs the brush or jumps there, and is held until it lets go.
    if page.pressHeatmap(at: pointPt) {
      if page.isHoldingHeatmapTimeline { NSCursor.closedHand.set() }
      requestRender()
      return true
    }
    return false
  }

  func handlePointerDrag(pointPt: CGPoint) {
    page.ui.pointerDragged(to: pointPt)
    if page.isPlaygroundActive {
      page.playgroundPointerDragged(to: pointPt)
      requestRender()
    } else if page.dragHeatmap(to: pointPt) {
      requestRender()
    }
  }

  func handlePointerUp(pointPt: CGPoint) {
    page.ui.pointerUp(at: pointPt)
    if page.isPlaygroundActive {
      let wasGrabbing = page.heatmapCursor(at: pointPt) == .grabbing
      page.playgroundPointerUp(at: pointPt)
      if wasGrabbing { (preferredCursor(for: nil, pointPt: pointPt) ?? .arrow).set() }
      requestRender()
    } else if page.releaseHeatmap() {
      // The canvas only updates the pointer on moves.
      (preferredCursor(for: nil, pointPt: pointPt) ?? .arrow).set()
      requestRender()
    }
  }

  /// An open hand over the timeline's brush, a closed one while it's held.
  func preferredCursor(for hoveredID: String?, pointPt: CGPoint) -> NSCursor? {
    switch page.heatmapCursor(at: pointPt) {
    case .grab: .openHand
    case .grabbing: .closedHand
    case nil: nil
    }
  }

  /// A pinch zooms the component browser's stage about the pointer.
  func handlePinch(magnificationDelta: Float, phase: NSEvent.Phase, timestamp: Double) {
    if page.zoomStage(by: 1 + CGFloat(magnificationDelta)) { requestRender() }
  }

  func handleKeyDown(_ event: KeyEvent) -> Bool {
    if page.stageZoomKey(event) {
      requestRender()
      return true
    }
    if page.isTypingPlaygroundValue, page.playgroundKey(event) {
      requestRender()
      return true
    }
    // The focused part first, then the component browser's story; anything else typed in its text field goes to the text system.
    if page.ui.key(event, editing: readActiveTextEditor()) {
      requestRender()
      return true
    }
    if page.playgroundKey(event) {
      requestRender()
      return true
    }
    if (page.isPlaygroundActive || page.isMadeOfParts) && page.ui.activeEditor != nil { return false }
    if page.helpKey(event, down: true) || page.compareKey(event, down: true) {
      requestRender()
      return true
    }
    guard let action = InputMap.action(forKey: event, in: page.state) else { return false }
    perform(action)
    return true
  }

  func handleKeyUp(_ event: KeyEvent) {
    if page.helpKey(event, down: false) || page.compareKey(event, down: false)
      || page.toggleKeyUp(event) { requestRender() }
  }

  func handleSystemPreferencesChanged(reduceMotion: Bool, reduceTransparency: Bool, increaseContrast: Bool) {
    page.reduceMotion = reduceMotion
    page.remeasure()
    requestRender()
  }

  // MARK: Text input

  var activeTextInputContext: ActiveTextInputContext? {
    if let editor = page.ui.activeEditor {
      return ActiveTextInputContext(id: editor.id, rectPt: editor.frame, layout: editor.layout, multiline: editor.isMultiline)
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
