import AppKit
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// A page made of ZeroKitUI parts. Give it a renderer and draw the parts; every input call the canvas
/// makes reaches them without being written out.
///
///     @MainActor final class SettingsPage: ZeroKitUIPage {
///       let ui = ZeroKitRenderer()
///       func buildScene(…) { ui.begin(ctx, pointer: pointerPt); …; ui.end() }
///     }
///
/// Write one of these methods yourself only to do something besides, and forward to `ui` in it as
/// the default does, or that input never reaches the parts.
@MainActor public protocol ZeroKitUIPage: ZeroKitPageController {
  var ui: ZeroKitRenderer { get }
  /// The modifiers down during a scroll, which the canvas doesn't pass on.
  var scrollModifiers: () -> KeyModifiers { get }
}

public extension ZeroKitUIPage {
  var scrollModifiers: () -> KeyModifiers {
    {
      let flags = NSEvent.modifierFlags
      return flags.contains(.command) ? .command : flags.contains(.control) ? .control : []
    }
  }
  var componentRuntime: UIRuntime? { ui.runtime }
  func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { ui.step(dt: Double(dt), now: now) }

  func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) { ui.press(id) }
  func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
    ui.pointerDown(at: pointPt, clickCount: clickCount, modifiers: modifiers)
  }
  func handlePointerDrag(pointPt: CGPoint) { ui.pointerDragged(to: pointPt) }
  func handlePointerUp(pointPt: CGPoint) { ui.pointerUp(at: pointPt) }
  func handleHover(id: String?, pointerPt: CGPoint?) { ui.pointerMoved(to: pointerPt) }
  func contextMenu(at pointPt: CGPoint, hit: HitRegion?, defaultMenu: NSMenu?) -> NSMenu? {
    ui.secondaryDown(at: pointPt) ? nil : defaultMenu
  }
  func cancelActiveGestures() { ui.runtime.cancelInput() }

  func handleVerticalScroll(deltaY: Float, isPrecise: Bool, began: Bool, ended: Bool, isMomentum: Bool, viewportPt: CGSize) {
    _ = ui.scroll(dy: deltaY, isPrecise: isPrecise, began: began, ended: ended, isMomentum: isMomentum, modifiers: scrollModifiers())
  }
  func handleVerticalScroll(deltaY: Float, isPrecise: Bool, began: Bool, ended: Bool, viewportPt: CGSize) {
    _ = ui.scroll(dy: deltaY, isPrecise: isPrecise, began: began, ended: ended, modifiers: scrollModifiers())
  }
  func handleHorizontalScroll(zoneID: String, deltaX: Float, isPrecise: Bool, began: Bool, ended: Bool, isMomentum: Bool,
                              cancelled: Bool, viewportPt: CGSize) {
    _ = ui.scroll(dx: deltaX, isPrecise: isPrecise, began: began, ended: ended || cancelled, isMomentum: isMomentum,
                  modifiers: scrollModifiers())
  }
  func handleHorizontalScroll(zoneID: String, deltaX: Float, isPrecise: Bool, began: Bool, ended: Bool, viewportPt: CGSize) {
    _ = ui.scroll(dx: deltaX, isPrecise: isPrecise, began: began, ended: ended, modifiers: scrollModifiers())
  }

  func handleKeyDown(_ event: KeyEvent) -> Bool { ui.key(event, editing: readActiveTextEditor()) }

  // The canvas types into whatever part the runtime has focused.
  var activeTextInputContext: ActiveTextInputContext? {
    ui.activeEditor.map {
      // The canvas takes what's off both ends from the trailing one when it keeps the caret in view.
      ActiveTextInputContext(id: $0.id, rectPt: $0.frame, layout: $0.layout, multiline: $0.isMultiline,
                             trailingInsetPt: $0.leadingInsetPt + $0.trailingInsetPt)
    }
  }
  func readActiveTextEditor() -> TextEditorState? { ui.activeEditor?.state }
  func mutateActiveTextEditor(_ mutate: (inout TextEditorState) -> Void) { ui.editText(mutate) }
}
