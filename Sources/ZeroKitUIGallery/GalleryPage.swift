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
  static let names = ["controls", "navigation", "lists", "canvas", "popups", "menus", "actions"]
  let ui = ZeroKitRenderer()
  let pages: Tabs.Instance
  let controls: ControlsPage
  let navigation: NavigationPage
  let lists: ListsPage
  let canvas: CanvasPage
  let popups: PopupsPage
  let menus: MenusPage
  let actions: ActionsPage
  private let area: Area

  init() {
    let host = ui.runtime
    pages = Tabs.primitive.make(id: "pages", host: host, options: with(.init(items: Self.names.map { .init($0, label: $0.capitalized) })) {
      $0.label = "Pages"
    })
    area = ZeroKitUIGallery.area.make(id: "area", host: host, options: ())
    controls = ControlsPage(ui: ui)
    navigation = NavigationPage(ui: ui)
    lists = ListsPage(ui: ui)
    canvas = CanvasPage(ui: ui)
    popups = PopupsPage(ui: ui)
    menus = MenusPage(ui: ui)
    actions = ActionsPage(ui: ui)
  }

  // MARK: Rendering

  func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?,
                  focusedID: String?, pointerPt: CGPoint?) {
    canvas.update()
    let draw = Draw(ctx: ctx, ui: ui, area: area)
    ui.begin(ctx, pointer: pointerPt)
    ui.part(pages.part(\.list), frame: CGRect(24, 16, 644, 28)) { _ in
      let gap: CGFloat = 4, width = (644 - gap * CGFloat(Self.names.count - 1)) / CGFloat(Self.names.count)
      for (index, name) in Self.names.enumerated() {
        ui.part(pages.part(\.tab, name), frame: CGRect(24 + CGFloat(index) * (width + gap), 16, width, 28)) {
          draw.box($0, name.capitalized, on: pages.state.value == name)
        }
      }
    }
    for name in Self.names {
      ui.part(pages.part(\.panel, name, .init()), frame: CGRect(x: 0, y: 52, width: viewportPt.width, height: viewportPt.height - 52)) { _ in
        switch name {
        case "controls":
          controls.renderPlain(draw, isHovered: hoveredID == "plain", isFocused: focusedID == "plain")
          controls.render(draw)
        case "navigation": navigation.render(draw)
        case "lists": lists.render(draw)
        case "canvas": canvas.render(draw)
        case "menus": menus.render(draw)
        case "actions": actions.render(draw)
        default:
          controls.renderPlain(draw, isHovered: hoveredID == "plain", isFocused: focusedID == "plain")
          popups.render(draw)
        }
      }
    }
    if pages.state.value == "popups" { popups.renderPopups(draw, viewportPt) }
    if pages.state.value == "menus" { menus.renderPopups(draw, viewportPt) }
    popups.renderToasts(draw, viewportPt)
    ui.end()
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
  func handleKeyDown(_ event: KeyEvent) -> Bool {
    if ui.key(event, editing: readActiveTextEditor()) { return true }
    if pages.state.value == "menus", let press = KeyPress(event), menus.shortcuts.key(press) { return true }
    // F6 goes to the toasts, and back.
    return event.keyCode == 97 && popups.toasts.api.focus()
  }
  func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
    if id == "plain" { controls.plainPresses += 1 } else { ui.press(id) }
  }
  func contextMenu(at pointPt: CGPoint, hit: HitRegion?, defaultMenu: NSMenu?) -> NSMenu? {
    ui.secondaryDown(at: pointPt) ? nil : defaultMenu
  }
  func cancelActiveGestures() { ui.runtime.cancelInput() }

  // The canvas types into whatever part the runtime has focused.
  var activeTextInputContext: ActiveTextInputContext? {
    ui.activeEditor.map { ActiveTextInputContext(id: $0.id, rectPt: $0.frame, layout: $0.layout, multiline: $0.isMultiline) }
  }
  func readActiveTextEditor() -> TextEditorState? { ui.activeEditor?.state }
  func mutateActiveTextEditor(_ mutate: (inout TextEditorState) -> Void) { ui.editText(mutate) }
}
