import AppKit
import SubstrateCore
import ZeroKitCore
import ZeroKitMac

/// Adapts `Page` to ZeroKit's AppKit canvas: frames in, input translated to actions through
/// `InputMap`. Holds no state of its own beyond the page.
@MainActor
final class PageController: ZeroKitPageController {
  let page: Page
  /// Asks the canvas for a frame. Set by the host; a closure so the page never sees the view.
  var requestRender: () -> Void = {}

  init(page: Page) {
    self.page = page
  }

  private func perform(_ action: Action) {
    if page.apply(action) { requestRender() }
  }

  // MARK: Frames

  func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
    page.advance(dtMs: Double(dt) * 1000)
  }

  func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?,
                  focusedID: String?, pointerPt: CGPoint?) {
    page.build(ctx, viewport: viewportPt)
  }

  // MARK: Input

  func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
    if let action = InputMap.action(forHit: id) { perform(action) }
  }

  func handleHover(id: String?, pointerPt: CGPoint?) {
    if page.pointerMoved(to: pointerPt, over: id) { requestRender() }
  }

  /// The panel scrolls with the trackpad (finger and momentum, 1:1, one resampled delta per frame
  /// from the canvas, momentum damped by `momentumFriction`) and the wheel (eased); its edges are
  /// elastic only with `page.bounces` (the web sets `overscroll-behavior: none`).
  func handleVerticalScroll(deltaY: Float, isPrecise: Bool, began: Bool, ended: Bool, isMomentum: Bool,
                            viewportPt: CGSize) {
    var needsFrame = false
    if deltaY != 0 || !isPrecise {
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
    if page.isGlassLabActive {
      if page.glassLabPointerDown(at: pointPt) {
        perform(.blurSearch)
        requestRender()
        return true
      }
      return false
    }
    if page.layout.search.contains(pointPt) {
      perform(.focusSearch)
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
    if page.isGlassLabActive {
      page.glassLabPointerDragged(to: pointPt)
      requestRender()
    } else if page.dragHeatmap(to: pointPt) {
      requestRender()
    }
  }

  func handlePointerUp(pointPt: CGPoint) {
    if page.isGlassLabActive {
      page.glassLabPointerUp()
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

  func handleKeyDown(_ event: KeyEvent) -> Bool {
    guard let action = InputMap.action(forKey: event, in: page.state) else { return false }
    perform(action)
    return true
  }

  func handleSystemPreferencesChanged(reduceMotion: Bool, reduceTransparency: Bool, increaseContrast: Bool) {
    page.reduceMotion = reduceMotion
    page.remeasure()
    requestRender()
  }

  // MARK: Text input

  var activeTextInputContext: ActiveTextInputContext? {
    guard page.state.isSearchFocused, let layout = page.searchTextLayout else { return nil }
    return ActiveTextInputContext(id: HitID.search, rectPt: page.layout.search, layout: layout, multiline: false)
  }

  func readActiveTextEditor() -> TextEditorState? {
    page.state.isSearchFocused ? page.state.search : nil
  }

  func mutateActiveTextEditor(_ mutate: (inout TextEditorState) -> Void) {
    page.editSearch(mutate)
    requestRender()
  }
}
