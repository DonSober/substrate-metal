import AppKit
import ZeroKitCore
import ZeroKitMac
import ZeroKitUI

/// Plays pointer, key and accessibility input through a real canvas, as AppKit and VoiceOver would
/// send it, and prints the accessibility tree and each check as JSON. Returns whether all passed.
@MainActor
func runCheck() throws -> Bool {
  let (window, canvas, page) = try makeGallery()
  let runtime = page.ui.runtime
  var checks: [[String: Any]] = []
  var trees: [String: Any] = [:]
  var notifications: [String] = []
  canvas.components.onNotification = { notifications.append("\($0 ?? "canvas") \($1.rawValue)") }
  func expect(_ name: String, _ passed: Bool, _ detail: Any? = nil) {
    var check: [String: Any] = ["name": name, "passed": passed]
    if !passed, let detail { check["detail"] = "\(detail)" }
    checks.append(check)
  }
  func equal<T: Equatable>(_ name: String, _ got: T, _ wanted: T) { expect(name, got == wanted, "got \(got), wanted \(wanted)") }

  // Frames, on the check's own clock. Two, so what binding changed is drawn.
  var now = 1.0
  func frames(_ seconds: Double = 0) throws {
    for _ in 0..<max(2, Int(seconds * 120)) {
      now += 1.0 / 120
      _ = page.step(dt: 1 / 120, viewportPt: canvas.bounds.size, now: now)
    }
    for _ in 0..<2 { _ = try canvas.captureHeadlessSnapshot(scaleOverride: 1) }
  }

  // Events as AppKit delivers them.
  func mouse(_ type: NSEvent.EventType, _ point: CGPoint) {
    let event = NSEvent.mouseEvent(with: type, location: canvas.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    switch type {
    case .leftMouseDown: canvas.mouseDown(with: event)
    case .leftMouseDragged: canvas.mouseDragged(with: event)
    case .leftMouseUp: canvas.mouseUp(with: event)
    default: canvas.mouseMoved(with: event)
    }
  }
  func click(_ point: CGPoint) throws {
    mouse(.mouseMoved, point)
    mouse(.leftMouseDown, point)
    mouse(.leftMouseUp, point)
    try frames()
  }
  func center(_ id: String) -> CGPoint {
    canvas.lastScene?.hitRegions.last { $0.id == id }.map { CGPoint(x: $0.rectPt.midX, y: $0.rectPt.midY) } ?? .zero
  }
  func press(_ code: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags = []) throws {
    canvas.keyDown(with: NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil,
      characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!)
    try frames()
  }
  func tab(back: Bool = false) throws { try press(48, "\t", back ? .shift : []) }

  // The tree as an accessibility client walks it.
  func all(_ from: [Any]? = nil) -> [ZeroKitAXElement] {
    ((from ?? canvas.accessibilityChildren() ?? []) as? [ZeroKitAXElement] ?? []).flatMap { [$0] + all($0.accessibilityChildren() ?? []) }
  }
  func element(_ id: String) -> ZeroKitAXElement? { all().first { $0.regionID == id } }
  func focusedID() -> String? { (canvas.accessibilityFocusedUIElement as? ZeroKitAXElement)?.regionID }

  try frames()

  // Projection
  trees["closed"] = (canvas.accessibilityChildren() as? [ZeroKitAXElement] ?? []).map(describe)
  equal("nothing is exposed twice", Set(all().map(\.regionID)).count, all().count)
  equal("the page's own region is exposed once", all().filter { $0.regionID == "plain" }.count, 1)
  equal("a button is named by its content", element("details/trigger")?.accessibilityLabel(), "Details")
  expect("a button's text isn't repeated inside it", element("details/trigger")?.accessibilityChildren()?.isEmpty == true)
  expect("a part with no role or label is transparent",
         element("volume/root") == nil && element("volume/track")?.accessibilityParent() as? ZeroKitCanvasView === canvas)
  equal("labelledBy is resolved", element("volume/track")?.accessibilityLabel(), "Volume")
  equal("describedBy is resolved", element("volume/track")?.accessibilityHelp(), "Arrows change it by one")
  equal("a slider's value is a number", element("volume/track")?.accessibilityValue() as? Double, 40)
  equal("and is spoken as text", element("volume/track")?.accessibilityValueDescription(), "40 percent")
  equal("options keep their place in a list that isn't all drawn",
        (element("country/option:2") as? ZeroKitComponentElement)?.accessibilityCustomContent.first?.value, "3 of 7")

  // Pointer
  let trigger = element("details/trigger")
  try click(center("details/trigger"))
  equal("a click opens the panel, once", page.details.state.open, true)
  equal("a click focuses the canvas and runtime alike", canvas.focusedElementID, runtime.focused?.description)
  equal("a click shows no focus ring", runtime.showsFocus, false)
  equal("expanded follows", element("details/trigger")?.isAccessibilityExpanded(), true)
  expect("an element keeps its identity across frames", trigger != nil && element("details/trigger") === trigger)
  expect("controls links to the panel", (trigger?.accessibilityLinkedUIElements()?.first as? ZeroKitAXElement)?.regionID == "details/panel")
  equal("parts nest as rendered", (element("sync/root")?.accessibilityParent() as? ZeroKitAXElement)?.regionID, "details/panel")
  expect("a hidden part isn't exposed", element("sync/thumb") == nil)
  let track = canvas.lastScene!.hitRegions.first { $0.id == "volume/track" }!.rectPt
  mouse(.leftMouseDown, CGPoint(x: track.minX + track.width * 0.5, y: track.midY))
  mouse(.leftMouseDragged, CGPoint(x: track.minX + track.width * 0.75, y: track.midY + 90))
  equal("a drag stays with the part that took it", page.volume.state.value, 75)
  mouse(.leftMouseUp, CGPoint(x: track.maxX + 50, y: track.midY))
  mouse(.mouseMoved, CGPoint(x: track.minX, y: track.midY))
  try frames()
  equal("and ends with the button", page.volume.state.value, 75)
  canvas.processScrollEvent(deltaX: 0, deltaY: -5, locationPt: CGPoint(x: track.midX, y: track.midY), isPrecise: false, phase: [], momentumPhase: [])
  equal("the wheel reaches the part under the pointer", page.volume.state.value, 80)
  try click(center("locked/root"))
  equal("a disabled part ignores a click", page.locked.state.isOn, false)
  try click(center("plain"))
  equal("a page's own region is clicked once", page.plainPresses, 1)
  equal("and takes focus from the parts", runtime.focused, nil)
  equal("in the canvas too", canvas.focusedElementID, "plain")

  // Keys
  try tab()
  equal("Tab goes from the page's region to the next part", runtime.focused?.description, "details/trigger")
  equal("and shows a focus ring", runtime.showsFocus, true)
  try press(49, " ")
  equal("Space presses once", page.details.state.open, false)
  try press(36, "\r")
  equal("Return presses once", page.details.state.open, true)
  try press(36, "\r", .shift)
  equal("Shift-Return doesn't press", page.details.state.open, true)
  try tab(back: true)
  equal("Shift-Tab goes back to the page's region", canvas.focusedElementID, "plain")
  equal("and leaves the parts", runtime.focused, nil)
  try press(49, " ")
  equal("Space on the page's region still works", page.plainPresses, 2)
  var order: [String] = []
  for _ in 0..<7 {
    try tab()
    order.append(canvas.focusedElementID ?? "")
    if canvas.focusedElementID != "plain" { equal("focus agrees after Tab \(order.count)", canvas.focusedElementID, runtime.focused?.description) }
  }
  equal("Tab visits every control in order and wraps", order,
        ["details/trigger", "sync/root", "dialog/trigger", "volume/track", "name/input", "country/list", "plain"])

  // Text, typed through the canvas's text client
  try click(center("name/input"))
  equal("a click in the field gives it the canvas's text input", canvas.controller?.activeTextInputContext?.id, "name/input")
  for (code, character) in [(UInt16(0), "a"), (49, " "), (11, "b")] { try press(code, character) }
  equal("typing, with Space, goes to the editor", page.readActiveTextEditor()?.text, "a b")
  equal("the field's value is the text", element("name/input")?.accessibilityValue() as? String, "a b")
  equal("the text protocol answers for it", element("name/input")?.accessibilityNumberOfCharacters(), 3)
  element("name/input")?.setAccessibilityValue("dictated")
  equal("VoiceOver can set the text", page.readActiveTextEditor()?.text, "dictated")
  try tab()
  equal("Tab leaves the field", runtime.focused?.description, "country/list")

  // A list that keeps focus while its current option moves
  try press(125, "\u{F701}")
  equal("focus is reported on the current option", focusedID(), "country/option:1")
  try press(36, "\r")
  expect("the chosen option is the list's selection",
         (element("country/list")?.accessibilitySelectedChildren()?.first as? ZeroKitAXElement)?.regionID == "country/option:1")

  // Accessibility actions
  canvas.components.reportChanges()
  notifications = []
  expect("VoiceOver presses a switch", element("sync/root")?.accessibilityPerformPress() == true && page.sync.state.isOn)
  try frames()
  canvas.components.reportChanges()
  equal("checked follows", element("sync/root")?.accessibilityValue() as? Int, 1)
  expect("the change is announced", notifications.contains("canvas AXAnnouncementRequested"), notifications)
  expect("its value change is posted", notifications.contains("sync/root AXValueChanged"), notifications)
  expect("focus is posted", notifications.contains("sync/root AXFocusedUIElementChanged"), notifications)
  expect("new parts are posted", notifications.contains("canvas AXLayoutChanged"), notifications)
  expect("the note appears", element("sync/note") != nil)
  try frames(2.1)
  expect("and its timer takes it away", element("sync/note") == nil)
  expect("VoiceOver increments", element("volume/track")?.accessibilityPerformIncrement() == true && page.volume.state.value == 90)
  element("volume/track")?.setAccessibilityValue(25)
  equal("VoiceOver sets a value", page.volume.state.value, 25)
  expect("a disabled part refuses a press", element("locked/root")?.accessibilityPerformPress() == false && !page.locked.state.isOn)
  element("details/trigger")?.setAccessibilityFocused(true)
  equal("VoiceOver moves focus", runtime.focused?.description, "details/trigger")

  // A modal layer, opened and focused while binding
  try click(center("dialog/trigger"))
  trees["modal"] = (canvas.accessibilityChildren() as? [ZeroKitAXElement] ?? []).map(describe)
  equal("the dialog takes focus as it binds", runtime.focused?.description, "dialog/panel")
  equal("only the dialog is exposed", (canvas.accessibilityChildren() as? [ZeroKitAXElement])?.map(\.regionID), ["dialog/panel"])
  equal("it's named by its title", element("dialog/panel")?.accessibilityLabel(), "A modal dialog")
  expect("it's modal", element("dialog/panel")?.isAccessibilityModal() == true)
  let diagnosis = canvas.lastScene!.diagnoseClick(at: center("name/input"), intendedTargetID: "name/input")
  equal("diagnoseClick sees it cover the page", diagnosis.interceptedBy, "dialog/panel")
  try click(center("plain"))
  equal("a click outside reaches nothing under it", page.plainPresses, 2)
  try tab()
  equal("Tab stays inside", runtime.focused?.description, "dialog/close")
  try tab()
  equal("and wraps there", runtime.focused?.description, "dialog/close")
  let screen = window.convertPoint(toScreen: canvas.convert(center("dialog/close"), to: nil))
  equal("accessibility hit testing finds the button", (canvas.accessibilityHitTest(screen) as? ZeroKitAXElement)?.regionID, "dialog/close")
  try press(53, "\u{1B}")
  equal("Escape closes it", page.dialog.state.open, false)
  equal("focus returns to what opened it", canvas.focusedElementID, "dialog/trigger")
  expect("the page is exposed again", element("plain") != nil)

  // Idle: a pending timer wakes the canvas when it's due, and nothing renders until then.
  canvas.settleIdleIfInactive()
  var isDue = false
  let stop = runtime.after(0.3) { isDue = true }
  canvas.renderNowSynchronously(settleIdle: true)
  let rendered = canvas.renderedFrameCount
  RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
  expect("the canvas sleeps while a timer is pending", canvas.isIdleSuspended && canvas.renderedFrameCount == rendered)
  RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
  expect("and is woken when it's due", !canvas.isIdleSuspended && !isDue)
  now += 0.45
  _ = page.step(dt: 1 / 120, viewportPt: canvas.bounds.size, now: now)
  expect("the next step runs it", isDue)
  stop()

  let passed = checks.allSatisfy { $0["passed"] as? Bool == true }
  let output: [String: Any] = ["passed": passed, "checks": checks, "trees": trees]
  let json = try JSONSerialization.data(withJSONObject: output, options: [.prettyPrinted, .sortedKeys])
  print(String(decoding: json, as: UTF8.self))
  return passed
}

/// What NSAccessibility says of an element and those inside it.
@MainActor
private func describe(_ element: ZeroKitAXElement) -> [String: Any] {
  var node: [String: Any] = ["id": element.regionID, "role": element.accessibilityRole()?.rawValue ?? "none"]
  func add(_ key: String, _ value: Any?) { if let value { node[key] = value } }
  add("subrole", element.accessibilitySubrole()?.rawValue)
  add("label", element.accessibilityLabel())
  add("value", element.accessibilityValue().map { "\($0)" })
  add("valueDescription", element.accessibilityValueDescription())
  add("help", element.accessibilityHelp())
  if !element.isAccessibilityEnabled() { node["enabled"] = false }
  if element is ZeroKitComponentElement, element.isAccessibilitySelectorAllowed(#selector(NSAccessibilityElement.isAccessibilityExpanded)) { node["expanded"] = element.isAccessibilityExpanded() }
  if element.isAccessibilityFocused() { node["focused"] = true }
  if element.isAccessibilitySelected() { node["selected"] = true }
  if element.isAccessibilityModal() { node["modal"] = true }
  let children = element.accessibilityChildren() as? [ZeroKitAXElement] ?? []
  if !children.isEmpty { node["children"] = children.map(describe) }
  return node
}
