import AppKit
import ZeroKitCore
import ZeroKitMac
import ZeroKitUI
import ZeroKitUIAdapter

/// The page controller, and the pattern for one: render parts between `begin` and `end`, forward
/// input a line at a time. Its tabs show one page of components at a time.
@MainActor
final class GalleryPage: ZeroKitPageController {
  static let size = CGSize(width: 700, height: 520)
  static let names = ["controls", "navigation", "lists", "canvas"]
  let ui = ZeroKitRenderer()
  let pages: Tabs.Instance
  let dialog: PrimitiveInstance<ModalOptions, ModalState, ModalApi, ModalSlots>
  let controls: ControlsPage
  let navigation: NavigationPage
  let lists: ListsPage
  let canvas: CanvasPage
  private let area: Area

  init() {
    let host = ui.runtime
    pages = Tabs.primitive.make(id: "pages", host: host, options: .init(items: Self.names.map { .init($0, label: $0.capitalized) }))
    dialog = modal.make(id: "dialog", host: host, options: .init())
    area = ZeroKitUIGallery.area.make(id: "area", host: host, options: ())
    controls = ControlsPage(ui: ui)
    navigation = NavigationPage(ui: ui)
    lists = ListsPage(ui: ui)
    canvas = CanvasPage(ui: ui)
  }

  // MARK: Rendering

  func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?,
                  focusedID: String?, pointerPt: CGPoint?) {
    canvas.update()
    let draw = Draw(ctx: ctx, ui: ui, area: area)
    ui.begin(ctx, pointer: pointerPt)
    ui.part(pages.part(\.list), frame: CGRect(24, 16, 430, 28)) { _ in
      for (index, name) in Self.names.enumerated() {
        ui.part(pages.part(\.tab, name), frame: CGRect(24 + CGFloat(index) * 108, 16, 104, 28)) {
          draw.box($0, name.capitalized, on: pages.state.value == name)
        }
      }
    }
    ui.part(dialog.part(\.trigger), frame: CGRect(560, 16, 112, 28)) { look in
      draw.box(look, "")
      draw.text("Open dialog", "dialog", at: CGPoint(x: 570, y: 30), width: 96)
    }
    for name in Self.names {
      ui.part(pages.part(\.panel, name, .init()), frame: CGRect(x: 0, y: 52, width: viewportPt.width, height: viewportPt.height - 52)) { _ in
        switch name {
        case "controls": controls.render(draw, plainHovered: hoveredID == "plain", plainFocused: focusedID == "plain")
        case "navigation": navigation.render(draw)
        case "lists": lists.render(draw)
        default: canvas.render(draw)
        }
      }
    }
    renderDialog(draw, viewportPt)
    ui.end()
  }

  private func renderDialog(_ draw: Draw, _ size: CGSize) {
    var draw = draw
    draw.layer = .overlay
    ui.part(dialog.part(\.panel), frame: CGRect(210, 160, 280, 160), z: 100) { look in
      draw.fill(CGRect(origin: .zero, size: size), SIMD4(0, 0, 0, 0.3))
      draw.ctx.addRect(look.frame, radiusPt: 10, fill: draw.colors.surfaceElevated, border: draw.colors.borderStrong, borderWidthPt: 1, layer: .overlay)
      draw.text(dialog.part(\.title, "", "A modal dialog"), "A modal dialog", at: CGPoint(x: 230, y: 188))
      ui.part(dialog.part(\.close), frame: CGRect(390, 276, 84, 28)) { draw.box($0, "Done") }
    }
  }

  // MARK: Forwarding

  var componentRuntime: UIRuntime? { ui.runtime }
  func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { ui.step(dt: Double(dt), now: now) }
  func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
    ui.pointerDown(at: pointPt, clickCount: clickCount, modifiers: modifiers)
  }
  func handlePointerDrag(pointPt: CGPoint) { ui.pointerDragged(to: pointPt) }
  func handlePointerUp(pointPt: CGPoint) { ui.pointerUp(at: pointPt) }
  func handleHover(id: String?, pointerPt: CGPoint?) { ui.pointerMoved(to: pointerPt) }
  func handleVerticalScroll(deltaY: Float, isPrecise: Bool, began: Bool, ended: Bool, isMomentum: Bool, viewportPt: CGSize) {
    _ = ui.scroll(dy: deltaY, isPrecise: isPrecise, began: began, ended: ended, isMomentum: isMomentum, modifiers: scrollModifiers())
  }
  func handleVerticalScroll(deltaY: Float, isPrecise: Bool, began: Bool, ended: Bool, viewportPt: CGSize) {
    _ = ui.scroll(dy: deltaY, isPrecise: isPrecise, began: began, ended: ended, modifiers: scrollModifiers())
  }
  func handleHorizontalScroll(zoneID: String, deltaX: Float, isPrecise: Bool, began: Bool, ended: Bool, isMomentum: Bool,
                              cancelled: Bool, viewportPt: CGSize) {
    _ = ui.scroll(dx: deltaX, isPrecise: isPrecise, began: began, ended: ended || cancelled, isMomentum: isMomentum, modifiers: scrollModifiers())
  }
  func handleHorizontalScroll(zoneID: String, deltaX: Float, isPrecise: Bool, began: Bool, ended: Bool, viewportPt: CGSize) {
    _ = ui.scroll(dx: deltaX, isPrecise: isPrecise, began: began, ended: ended, modifiers: scrollModifiers())
  }
  /// The canvas doesn't pass these on.
  var scrollModifiers: () -> KeyModifiers = {
    let flags = NSEvent.modifierFlags
    return flags.contains(.command) ? .command : flags.contains(.control) ? .control : []
  }
  func handlePinch(magnificationDelta: Float, phase: NSEvent.Phase, timestamp: CFTimeInterval) {
    if pages.state.value == "canvas", let point = ui.pointer { canvas.pinch(1 + CGFloat(magnificationDelta), at: point) }
  }
  func scrollRegionToVisible(regionID: String) -> Bool { lists.reveal(regionID) }
  func handleKeyDown(_ event: KeyEvent) -> Bool { ui.key(event, editing: readActiveTextEditor()) }
  func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
    if id == "plain" { controls.plainPresses += 1 } else { ui.press(id) }
  }
  func contextMenu(at pointPt: CGPoint, hit: HitRegion?, defaultMenu: NSMenu?) -> NSMenu? {
    ui.secondaryPress(at: pointPt) ? nil : defaultMenu
  }
  func cancelActiveGestures() { ui.runtime.cancelInput() }

  // The canvas types into whatever part the runtime has focused.
  var activeTextInputContext: ActiveTextInputContext? {
    ui.activeEditor.map { ActiveTextInputContext(id: $0.id, rectPt: $0.frame, layout: $0.layout, multiline: $0.isMultiline) }
  }
  func readActiveTextEditor() -> TextEditorState? { ui.activeEditor?.state }
  func mutateActiveTextEditor(_ mutate: (inout TextEditorState) -> Void) { ui.editText(mutate) }
}
