import CoreGraphics
import Foundation
import ZeroKitCore
import ZeroKitUI

/// What a page controller forwards, a line for each of the canvas's calls. Methods that return `Bool`
/// say whether a part or layer took the input; return it to the canvas, which then does nothing more.
///
///     func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool { ui.step(dt: Double(dt), now: now) }
///     func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
///       ui.pointerDown(at: pointPt, clickCount: clickCount, modifiers: modifiers)
///     }
///     func handlePointerDrag(pointPt: CGPoint) { ui.pointerDragged(to: pointPt) }
///     func handlePointerUp(pointPt: CGPoint) { ui.pointerUp(at: pointPt) }
///     func contextMenu(at pointPt: CGPoint, hit: HitRegion?, defaultMenu: NSMenu?) -> NSMenu? {
///       ui.secondaryDown(at: pointPt) ? nil : defaultMenu
///     }
///     func handleHover(id: String?, pointerPt: CGPoint?) { ui.pointerMoved(to: pointerPt) }
///     func handleKeyDown(_ event: KeyEvent) -> Bool { ui.key(event, editing: readActiveTextEditor()) }
///     func handleAction(id: String, …) { ui.press(id) }
///     func cancelActiveGestures() { ui.runtime.cancelInput() }
///     var componentRuntime: UIRuntime? { ui.runtime }
extension ZeroKitRenderer {
  // MARK: Time

  /// Runs due timers and frame callbacks. Returns whether they want another frame.
  ///
  /// The canvas sleeps while nothing moves and wakes for the next timer, so a step can follow a long
  /// gap. That gap passes for timers; a frame callback a timer starts begins at the present.
  public func step(dt: Double, now: Double) -> Bool {
    followsSystemClock = abs(now - ProcessInfo.processInfo.systemUptime) < 1
    if runtime.needsFrames {
      runtime.advance(by: dt)
      origin = now - runtime.now
    } else {
      let first = now - runtime.now - dt
      pass(until: now - (origin ?? first))
      if origin == nil || runtime.needsFrames { origin = now - runtime.now }
    }
    if hoverIsStale {
      hoverIsStale = false
      // Parts moved under a still pointer enter and leave, but the pointer hasn't moved.
      if let pointer, runtime.captured == nil, runtime.pressed == nil { hover(.enter, at: pointer) }
    }
    let isEasing = advanceAmounts(by: dt)
    return runtime.needsFrames || isEasing
  }

  /// Brings the runtime's clock up to the present. Input does it by itself. Call it before changing a
  /// component from anywhere else, or a timer it starts counts from the last frame, however long ago.
  public func sync() {
    guard followsSystemClock, let origin, !runtime.needsFrames else { return }
    pass(until: ProcessInfo.processInfo.systemUptime - origin)
  }

  private func pass(until end: Double) {
    // Stopping just short of each timer keeps the step that runs it, which any frame callback it
    // starts is also given, no longer than a frame.
    let frame = 1.0 / 120
    var left = end - runtime.now
    while left > 0, !runtime.needsFrames {
      let quiet = min(left, (runtime.nextTimer ?? .infinity) - runtime.now - frame)
      let step = quiet > 1e-6 ? quiet : min(left, frame)
      runtime.advance(by: step)
      left -= step
    }
  }

  /// When input arriving now happened, on the runtime's clock.
  private var time: Double {
    guard followsSystemClock, let origin else { return runtime.now }
    return max(runtime.now, ProcessInfo.processInfo.systemUptime - origin)
  }

  // MARK: Pointer

  /// True when the press is the parts' to deal with: one took it, it landed on one, or a layer it was
  /// outside of kept it. The canvas then sends the drag and release here too. A Control-click is a
  /// secondary press, as everywhere on macOS.
  public func pointerDown(at point: CGPoint, clickCount: Int = 1, modifiers: KeyModifiers = []) -> Bool {
    sync()
    pointer = point
    pointerModifiers = Modifiers(modifiers)
    pointerButton = modifiers.contains(.control) ? 1 : 0
    let owner = owner(at: point)
    textDrag = nil
    let taken = runtime.pointer(PointerInput(
      .down, at: owner == .scene ? Self.nowhere : point, button: pointerButton,
      clickCount: clickCount, modifiers: pointerModifiers, time: time))
    // After the parts, so the field has focus. Not where something else of its own is on top or took it.
    if pointerButton == 0, let id = topmost(at: point)?.id, editors[id] != nil,
       runtime.captured == nil || runtime.captured?.description == id {
      pressText(in: id, at: point, clickCount: clickCount, modifiers: modifiers)
    }
    return taken || owner == .part
  }

  public func pointerDragged(to point: CGPoint) {
    sync()
    pointer = point
    runtime.pointer(PointerInput(.move, at: point, button: pointerButton, modifiers: pointerModifiers, time: time))
    dragText(to: point)
  }

  public func pointerUp(at point: CGPoint) {
    sync()
    pointer = point
    textDrag = nil
    runtime.pointer(PointerInput(.up, at: point, button: pointerButton, modifiers: pointerModifiers, time: time))
  }

  /// The pointer moved with no button down, or left the canvas (nil).
  public func pointerMoved(to point: CGPoint?) {
    sync()
    pointer = point
    hoverIsStale = false
    pointerModifiers = []
    if let point { hover(.move, at: point) } else { runtime.pointer(PointerInput(.leave, at: Self.nowhere, time: time)) }
  }

  /// The right button went down, from the controller's `contextMenu(at:hit:defaultMenu:)`. When this
  /// returns true a part shows its own menu, so return nil there. The canvas then sends the rest of the
  /// press as any drag and release, so a menu can be opened, dragged through and chosen from in one.
  public func secondaryDown(at point: CGPoint) -> Bool {
    sync()
    // A second button during a drag is no press of its own.
    guard runtime.captured == nil, runtime.pressed == nil else { return true }
    pointer = point
    pointerButton = 1
    pointerModifiers = []
    runtime.pointer(PointerInput(.down, at: owner(at: point) == .scene ? Self.nowhere : point, button: 1, time: time))
    return runtime.captured != nil
  }

  /// `phase` is `.move`, or `.enter` when it's the parts that moved.
  private func hover(_ phase: PointerInput.Phase, at point: CGPoint) {
    let isCovered = owner(at: point) == .scene
    runtime.pointer(PointerInput(isCovered ? .leave : phase, at: isCovered ? Self.nowhere : point, time: time))
  }

  /// Scrolling, vertical and sideways, as the canvas hands it over. Goes to the part under the pointer.
  /// The canvas doesn't say which modifiers are down; pass `NSEvent.modifierFlags` where they matter,
  /// like for zooming.
  public func scroll(dx: Float = 0, dy: Float = 0, isPrecise: Bool = true, began: Bool = false, ended: Bool = false,
                     isMomentum: Bool = false, modifiers: KeyModifiers = []) -> Bool {
    guard let pointer, owner(at: pointer) != .scene else { return false }
    sync()
    let phase: ScrollInput.Phase = !isPrecise ? .discrete : ended ? .ended : isMomentum ? .momentum : began ? .began : .changed
    return runtime.scroll(ScrollInput(
      delta: CGVector(dx: CGFloat(dx), dy: CGFloat(dy)), at: pointer, phase: phase, modifiers: Modifiers(modifiers), time: time))
  }

  private enum Owner { case part, scene }
  /// Off the canvas: where the runtime is told the pointer is while something it doesn't draw is on
  /// top. A press there still closes popups and clears focus.
  private static let nowhere = CGPoint(x: -1e6, y: -1e6)

  /// Whose the topmost thing at a point is: a part's, or a hit region of the page's own.
  private func owner(at point: CGPoint) -> Owner? {
    topmost(at: point).map { refs[$0.id] == nil ? .scene : .part }
  }

  private func topmost(at point: CGPoint) -> HitRegion? {
    var top: HitRegion?
    for region in context?.hitRegions ?? [] {
      // A disabled part still covers what's under it; the canvas ignores disabled regions.
      guard region.isInteractive, region.isEnabled || refs[region.id] != nil, region.zOrder >= top?.zOrder ?? .min,
            region.clipRectPt?.contains(point) ?? true, region.containsScreenPoint(point) else { continue }
      top = region
    }
    return top
  }

  // MARK: Keys

  /// - Parameter editing: The text editor the canvas is typing into, if any (`readActiveTextEditor()`).
  ///   Typing keys are offered to the parts, then left to the editor, and an input method composing
  ///   text gets every key.
  public func key(_ event: KeyEvent, editing: TextEditorState? = nil) -> Bool {
    guard editing?.hasMarkedText != true, var press = KeyPress(event) else { return false }
    sync()
    press.time = time
    if editing != nil, isTyping(press) { return offer(press) }
    if press.key == .tab, press.modifiers.subtracting(.shift).isEmpty, runtime.layers.modal == nil,
       tabLeaves(backward: press.modifiers.contains(.shift)) {
      // With nothing focused no part hears this. It tells the runtime the keyboard is in use, so the
      // part the canvas may move to shows its focus ring.
      if runtime.focused == nil { runtime.key(KeyPress(.function(0))) }
      return offer(press)
    }
    return runtime.key(press)
  }

  /// Presses a part by its hit region's ID. Returns false if there's no such part.
  @discardableResult public func press(_ id: String) -> Bool {
    guard let ref = refs[id] else { return false }
    sync()
    runtime.accessibility(.press, on: ref)
    return true
  }

  private func isTyping(_ press: KeyPress) -> Bool {
    switch press.key {
    case .character, .space, .enter, .backspace, .delete: true
    case .tab: press.modifiers.isEmpty && runtime.focused.flatMap(runtime.part)?.role == .textArea
    default: false
    }
  }

  /// Only the handlers of the focused part and those around it: no press, no moving on.
  private func offer(_ press: KeyPress) -> Bool {
    guard let focused = runtime.focused else { return false }
    return runtime.tree.path(from: focused).contains { runtime.part($0)?.key(press) == true }
  }

  /// Whether Tab goes to a control the page draws itself. The canvas moves focus then: it steps
  /// through hit regions in order, and those of parts that take Tab are among them.
  private func tabLeaves(backward: Bool) -> Bool {
    var hasSceneControls = false
    // A text field's part and the editor drawn in it share an ID.
    var parts: Set<String> = []
    let stops = (context?.hitRegions ?? []).filter { region in
      if let ref = refs[region.id] {
        return runtime.part(ref)?.focusPolicy == .tabStop && parts.insert(region.id).inserted
      }
      guard region.isEnabled, region.role.takesTab else { return false }
      hasSceneControls = true
      return true
    }
    guard hasSceneControls else { return false }
    guard let focused = runtime.focused else { return true }
    guard let index = stops.firstIndex(where: { $0.id == focused.description }) else { return false }
    return refs[stops[(index + (backward ? stops.count - 1 : 1)) % stops.count].id] == nil
  }
}

extension AXRole {
  /// As the canvas's own Tab order has it.
  fileprivate var takesTab: Bool {
    switch self {
    case .button, .toggle, .tab, .slider, .popUpButton, .textField, .textArea, .searchField: true
    default: false
    }
  }
}

extension Modifiers {
  init(_ modifiers: KeyModifiers) {
    self = []
    if modifiers.contains(.shift) { insert(.shift) }
    if modifiers.contains(.control) { insert(.control) }
    if modifiers.contains(.option) { insert(.option) }
    if modifiers.contains(.command) { insert(.command) }
  }
}

extension KeyPress {
  /// Nil for a key that is nothing to a part, like a dead key.
  public init?(_ event: KeyEvent) {
    let key: Key
    if let named = Self.named[event.keyCode] {
      key = named
    } else {
      let text = event.charactersIgnoringModifiers.lowercased()
      guard Self.isText(text) else { return nil }
      key = .character(text)
    }
    let characters = Self.isText(event.characters) ? event.characters : ""
    self.init(key, characters: characters, modifiers: Modifiers(event.modifiers), isRepeat: event.isRepeat)
  }

  /// Neither a control character nor one of the private ones AppKit gives arrows and function keys.
  private static func isText(_ text: String) -> Bool {
    !text.isEmpty && text.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value != 0x7F && !(0xF700...0xF8FF).contains($0.value) }
  }

  /// macOS virtual key codes, which name the key whatever the keyboard layout.
  private static let named: [UInt16: Key] = [
    126: .up, 125: .down, 123: .left, 124: .right, 115: .home, 119: .end, 116: .pageUp, 121: .pageDown,
    36: .enter, 76: .enter, 49: .space, 53: .escape, 48: .tab, 51: .backspace, 117: .delete,
    122: .function(1), 120: .function(2), 99: .function(3), 118: .function(4), 96: .function(5), 97: .function(6),
    98: .function(7), 100: .function(8), 101: .function(9), 109: .function(10), 103: .function(11), 111: .function(12),
    105: .function(13), 107: .function(14), 113: .function(15), 106: .function(16), 64: .function(17),
    79: .function(18), 80: .function(19), 90: .function(20),
  ]
}
