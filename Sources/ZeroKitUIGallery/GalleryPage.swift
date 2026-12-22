import AppKit
import ZeroKitCore
import ZeroKitMac
import ZeroKitUI
import ZeroKitUIAdapter

/// The page controller, and the pattern for one: render parts between `begin` and `end`, forward
/// input a line at a time.
@MainActor
final class GalleryPage: ZeroKitPageController {
  static let size = CGSize(width: 560, height: 440)
  let ui = ZeroKitRenderer()
  private(set) lazy var details = disclosure.make(id: "details", host: ui.runtime, options: DisclosureOptions())
  private(set) lazy var dialog = disclosure.make(id: "dialog", host: ui.runtime, options: DisclosureOptions(isModal: true))
  private(set) lazy var sync = toggleSwitch.make(id: "sync", host: ui.runtime, options: SwitchOptions())
  private(set) lazy var locked = toggleSwitch.make(id: "locked", host: ui.runtime, options: SwitchOptions(isDisabled: true))
  private(set) lazy var volume = slider.make(id: "volume", host: ui.runtime, options: SliderOptions())
  private(set) lazy var name = field.make(id: "name", host: ui.runtime, options: ())
  private(set) lazy var country = picker.make(id: "country", host: ui.runtime, options: PickerOptions(items: countries))
  private let countries = ["Austria", "Brazil", "Canada", "Denmark", "Estonia", "France", "Ghana"]

  private var editor = TextEditorState(text: "")
  private var editorLayout: TextEditorLayout?
  /// Presses of the button the page draws and handles itself, as a scene without ZeroKitUI does.
  private(set) var plainPresses = 0

  // MARK: Rendering

  func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?,
                  focusedID: String?, pointerPt: CGPoint?) {
    let plain = CGRect(x: 24, y: 24, width: 150, height: 28)
    ctx.registerHit(HitRegion(id: "plain", rectPt: plain, role: .button, label: "Plain region"))
    box(ctx, plain, "Plain region: \(plainPresses)", hovered: hoveredID == "plain", ring: focusedID == "plain")

    ui.begin(ctx, pointer: pointerPt)
    ui.part(details.part(\.trigger), frame: CGRect(x: 24, y: 72, width: 150, height: 28)) { look in
      label(ctx, "Details", in: look.frame, id: "details")
      box(ctx, look, details.state.open ? "v  Details" : ">  Details")
    }
    ui.part(details.part(\.panel), frame: CGRect(x: 24, y: 104, width: 240, height: 84)) { look in
      ctx.addRect(look.frame, radiusPt: 6, fill: ctx.palette.surfaceSubtle)
      toggle(ctx, sync, "Sync", at: CGPoint(x: 36, y: 116))
      toggle(ctx, locked, "Locked", at: CGPoint(x: 36, y: 150))
    }
    ui.part(dialog.part(\.trigger), frame: CGRect(x: 200, y: 24, width: 150, height: 28)) { look in
      label(ctx, "Open dialog", in: look.frame, id: "dialog")
      box(ctx, look, "Open dialog")
    }

    let track = CGRect(x: 300, y: 104, width: 220, height: 20)
    ui.part(volume.part(\.root), frame: CGRect(x: 300, y: 72, width: 220, height: 78)) { _ in
      text(ctx, volume.part(\.label, "", "Volume"), at: CGPoint(x: 300, y: 76))
      ui.part(volume.part(\.track), frame: track) { look in
        let at = track.minX + track.width * volume.state.value / 100
        ctx.addRect(CGRect(x: track.minX, y: track.midY - 2, width: track.width, height: 4), radiusPt: 2, fill: ctx.palette.borderStrong)
        ctx.addRect(CGRect(x: at - 8, y: track.midY - 8, width: 16, height: 16), radiusPt: 8,
                    fill: look.isPressed ? ctx.palette.accent : ctx.palette.textSecondary)
        ring(ctx, look.frame, look.showsFocus)
      }
      text(ctx, volume.part(\.hint, "", "Arrows change it by one"), at: CGPoint(x: 300, y: 130))
    }

    renderField(ctx, frame: CGRect(x: 24, y: 212, width: 240, height: 32))

    ui.part(country.part(\.list), frame: CGRect(x: 300, y: 212, width: 220, height: 84)) { look in
      ctx.addRect(look.frame, radiusPt: 6, fill: ctx.palette.surfaceSubtle)
      ring(ctx, look.frame, look.showsFocus)
      for (row, index) in (country.api.first..<country.api.first + 3).enumerated() {
        let frame = CGRect(x: 300, y: 212 + CGFloat(row) * 28, width: 220, height: 28)
        ui.part(country.part(\.option, "\(index)", countries[index]), frame: frame) { look in
          if index == country.state.current { ctx.addRect(frame.insetBy(dx: 2, dy: 2), radiusPt: 4, fill: ctx.palette.accentSoft) }
          let mark = look.semantics.isSelected == true ? "*  " : "    "
          ctx.drawText(mark + countries[index], xPt: 310, yPt: Float(frame.minY) + 6, color: ctx.palette.textPrimary)
        }
      }
    }

    ui.part(dialog.part(\.panel), frame: CGRect(x: 140, y: 120, width: 280, height: 160), z: 100) { look in
      ctx.addRect(CGRect(origin: .zero, size: viewportPt), fill: SIMD4(0, 0, 0, 0.3), layer: .overlay)
      ctx.addRect(look.frame, radiusPt: 10, fill: ctx.palette.surfaceElevated, border: ctx.palette.borderStrong, borderWidthPt: 1, layer: .overlay)
      text(ctx, dialog.part(\.title, "", "A modal dialog"), at: CGPoint(x: 160, y: 140), layer: .overlay)
      ui.part(dialog.part(\.close), frame: CGRect(x: 320, y: 236, width: 84, height: 28)) { box(ctx, $0, "Done", layer: .overlay) }
    }
    ui.end()
  }

  private func toggle(_ ctx: RenderContext, _ instance: PrimitiveInstance<SwitchOptions, SwitchState, SwitchApi, SwitchSlots>,
                      _ title: String, at point: CGPoint) {
    ui.part(instance.part(\.root, "", title), frame: CGRect(x: point.x, y: point.y, width: 130, height: 24)) { look in
      let track = CGRect(x: point.x, y: point.y + 2, width: 34, height: 20)
      ctx.addRect(track, radiusPt: 10, fill: instance.state.isOn ? ctx.palette.accent : ctx.palette.borderStrong)
      ui.part(instance.part(\.thumb), frame: CGRect(x: track.minX + (instance.state.isOn ? 16 : 2), y: track.minY + 2, width: 16, height: 16)) {
        ctx.addRect($0.frame, radiusPt: 8, fill: SIMD4(1, 1, 1, 1))
      }
      ctx.drawText(title, xPt: Float(track.maxX) + 8, yPt: Float(point.y) + 4,
                   color: look.isDisabled ? ctx.palette.textMuted : ctx.palette.textPrimary)
      ring(ctx, look.frame, look.showsFocus)
    }
    ui.part(instance.part(\.note), frame: CGRect(x: point.x + 140, y: point.y, width: 60, height: 24)) { look in
      ctx.drawText("Saved", xPt: Float(look.frame.minX), yPt: Float(point.y) + 4, color: ctx.palette.good)
    }
  }

  private func renderField(_ ctx: RenderContext, frame: CGRect) {
    let part = name.part(\.input, "", "Name")
    ui.part(part, frame: frame) { look in
      // Its region has the part's ID, so whichever of the two is on top, the part has it.
      editorLayout = ctx.textEditor(id: part.ref.description, rect: frame, state: editor, placeholder: "Type here",
                                    multiline: false, isFocused: look.isFocused, axRole: .textField, zOrder: 0)
    }
  }

  private func text(_ ctx: RenderContext, _ part: AnyPart, at point: CGPoint, layer: RenderLayer = .baseChrome) {
    ui.part(part, frame: CGRect(x: point.x, y: point.y, width: 200, height: 18)) { look in
      ctx.drawText(look.semantics.label ?? "", xPt: Float(point.x), yPt: Float(point.y), color: ctx.palette.textPrimary, layer: layer)
    }
  }
  /// A trigger's text as a part inside it, so the trigger is named by its content.
  private func label(_ ctx: RenderContext, _ string: String, in frame: CGRect, id: String) {
    let part = TextPart.instance(id: id + ".text", host: ui.runtime, cache: &labels).part(\.text, "", string)
    ui.part(part, frame: frame.insetBy(dx: 8, dy: 4))
  }
  private var labels: [String: TextPart.Instance] = [:]

  private func box(_ ctx: RenderContext, _ look: PartVisuals, _ title: String, layer: RenderLayer = .baseChrome) {
    box(ctx, look.frame, title, hovered: look.isHovered, pressed: look.isPressed, ring: look.showsFocus, layer: layer)
  }
  private func box(_ ctx: RenderContext, _ frame: CGRect, _ title: String, hovered: Bool, pressed: Bool = false, ring isRinged: Bool,
                   layer: RenderLayer = .baseChrome) {
    ctx.addRect(frame, radiusPt: 6, fill: pressed ? ctx.palette.borderStrong : hovered ? ctx.palette.border : ctx.palette.surface,
                border: ctx.palette.borderStrong, borderWidthPt: 1, layer: layer)
    ctx.drawText(title, xPt: Float(frame.minX) + 12, yPt: Float(frame.midY) - 8, color: ctx.palette.textPrimary, layer: layer)
    ring(ctx, frame, isRinged, layer: layer)
  }
  private func ring(_ ctx: RenderContext, _ frame: CGRect, _ isShown: Bool, layer: RenderLayer = .baseChrome) {
    guard isShown else { return }
    ctx.addRect(frame.insetBy(dx: -3, dy: -3), radiusPt: 8, fill: .zero, border: ctx.palette.accent, borderWidthPt: 2, layer: layer)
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
    _ = ui.scroll(dy: deltaY, isPrecise: isPrecise, began: began, ended: ended, isMomentum: isMomentum)
  }
  func handleVerticalScroll(deltaY: Float, isPrecise: Bool, began: Bool, ended: Bool, viewportPt: CGSize) {
    _ = ui.scroll(dy: deltaY, isPrecise: isPrecise, began: began, ended: ended)
  }
  func handleKeyDown(_ event: KeyEvent) -> Bool { ui.key(event, editing: readActiveTextEditor()) }
  func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
    if id == "plain" { plainPresses += 1 } else { ui.press(id) }
  }
  func contextMenu(at pointPt: CGPoint, hit: HitRegion?, defaultMenu: NSMenu?) -> NSMenu? {
    ui.secondaryPress(at: pointPt) ? nil : defaultMenu
  }
  func cancelActiveGestures() { ui.runtime.cancelInput() }

  // The canvas types into whatever part the runtime has focused.
  var activeTextInputContext: ActiveTextInputContext? {
    let part = name.part(\.input, "", "Name")
    guard ui.runtime.focused == part.ref, let editorLayout else { return nil }
    return ActiveTextInputContext(id: part.ref.description, rectPt: part.frame, layout: editorLayout, multiline: false)
  }
  func readActiveTextEditor() -> TextEditorState? { ui.runtime.focused?.instance == "name" ? editor : nil }
  func mutateActiveTextEditor(_ mutate: (inout TextEditorState) -> Void) { mutate(&editor) }
}

/// Plain text as a part, for what a component is named by.
@MainActor enum TextPart {
  struct State: Equatable {}
  @MainActor struct Slots {
    let text = Slot<State, Void, String>("text", role: { _ in .text }, semantics: { part in Semantics { $0.label = part.props } })
  }
  typealias Instance = PrimitiveInstance<Void, State, Void, Slots>
  private static let primitive = definePrimitive(name: "text", state: { (_: Void) in State() }, api: { _ in () }, slots: Slots())
  static func instance(id: String, host: UIRuntime, cache: inout [String: Instance]) -> Instance {
    if let found = cache[id] { return found }
    let made = primitive.make(id: id, host: host, options: ())
    cache[id] = made
    return made
  }
}
