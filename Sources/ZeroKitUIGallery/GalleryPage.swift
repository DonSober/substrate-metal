import AppKit
import ZeroKitCore
import ZeroKitMac
import ZeroKitUI
import ZeroKitUIAdapter

/// The page controller, and the pattern for one: conform to `ZeroKitUIPage`, and render parts between
/// `begin` and `end`. Its tabs show one page of components at a time.
@MainActor
final class GalleryPage: ZeroKitUIPage {
  static let size = CGSize(width: 700, height: 520)
  static let names = ["controls", "navigation", "lists", "canvas", "popups", "menus", "actions", "pickers", "text", "fields", "components", "more"]
  let ui = ZeroKitRenderer()
  let pages: Tabs.Instance
  let controls: ControlsPage
  let navigation: NavigationPage
  let lists: ListsPage
  let canvas: CanvasPage
  let popups: PopupsPage
  let menus: MenusPage
  let actions: ActionsPage
  let pickers: PickersPage
  let text: TextPage
  let fields: FieldsPage
  let components: ComponentsPage
  let more: MoreComponentsPage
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
    pickers = PickersPage(ui: ui)
    text = TextPage(ui: ui)
    fields = FieldsPage(ui: ui)
    components = ComponentsPage(ui: ui)
    more = MoreComponentsPage(ui: ui)
  }

  // MARK: Rendering

  func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?,
                  focusedID: String?, pointerPt: CGPoint?) {
    canvas.update()
    let draw = Draw(ctx: ctx, ui: ui, area: area)
    ui.begin(ctx, pointer: pointerPt)
    ui.part(pages.part(\.list), frame: CGRect(24, 16, 644, 28)) { _ in
      // Each as wide as its label and an even share of what's left.
      let gap: CGFloat = 4, widths = Self.names.map { draw.width($0.capitalized, size: ui.tokens.textSize) }
      let room = (644 - gap * CGFloat(widths.count - 1) - widths.reduce(0, +)) / CGFloat(widths.count)
      var x: CGFloat = 24
      for (name, width) in zip(Self.names, widths) {
        ui.part(pages.part(\.tab, name), frame: CGRect(x, 16, width + room, 28)) {
          draw.box($0, name.capitalized, on: pages.state.value == name, inset: room / 2 - 1)
        }
        x += width + room + gap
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
        case "pickers": pickers.render(draw)
        case "text": text.render(draw)
        case "fields": fields.render(draw)
        case "components": components.render(draw)
        case "more": more.render(draw)
        default:
          controls.renderPlain(draw, isHovered: hoveredID == "plain", isFocused: focusedID == "plain")
          popups.render(draw)
        }
      }
    }
    if pages.state.value == "popups" { popups.renderPopups(draw, viewportPt) }
    if pages.state.value == "menus" { menus.renderPopups(draw, viewportPt) }
    if pages.state.value == "pickers" { pickers.renderPopups(draw, viewportPt) }
    popups.renderToasts(draw, viewportPt)
    ui.end()
  }

  // MARK: Input

  // `ZeroKitUIPage` forwards what the parts take. What's here is what this page does besides, and the three
  // the parts don't take.

  /// The checks set their own.
  var scrollModifiers: () -> KeyModifiers = {
    let flags = NSEvent.modifierFlags
    return flags.contains(.command) ? .command : flags.contains(.control) ? .control : []
  }
  func handlePinch(magnificationDelta: Float, phase: NSEvent.Phase, timestamp: CFTimeInterval) {
    if pages.state.value == "canvas", let point = ui.pointer { canvas.pinch(1 + CGFloat(magnificationDelta), at: point) }
  }
  /// Nothing to do. The parts act when a key goes down, and nothing on these pages is held by a key.
  func handleKeyUp(_ event: KeyEvent) {}
  /// Nothing to do. Return is a key to the parts, which `handleKeyDown` gives them first.
  func handleTextInputSubmit() {}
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
}
