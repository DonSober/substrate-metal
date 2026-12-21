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

  /// The panel scrolls with the trackpad (finger and momentum, 1:1) and the wheel (eased), without
  /// rubber-banding (the web sets `overscroll-behavior: none`).
  func handleVerticalScroll(deltaY: Float, isPrecise: Bool, began: Bool, ended: Bool, viewportPt: CGSize) {
    if page.scroll(by: CGFloat(deltaY), wheel: !isPrecise) { requestRender() }
  }

  /// A press in the search field focuses it; a press anywhere else takes focus away.
  func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
    if page.layout.search.contains(pointPt) {
      perform(.focusSearch)
      return true
    }
    perform(.blurSearch)
    return false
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
