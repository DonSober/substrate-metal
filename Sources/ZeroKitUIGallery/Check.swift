import AppKit
import ZeroKitCore
import ZeroKitMac
import ZeroKitUI

/// Plays pointer, key and accessibility input through a real canvas, as AppKit and VoiceOver would
/// send it, and prints the accessibility tree and each check as JSON.
@MainActor
final class CheckRun {
  let window: NSWindow
  let canvas: ZeroKitCanvasView
  let page: GalleryPage
  var runtime: UIRuntime { page.ui.runtime }
  /// What was posted to accessibility clients: "id notification", or "canvas notification".
  var notifications: [String] = []
  /// What was spoken.
  var spoken: [String] = []
  var trees: [String: Any] = [:]
  private var checks: [[String: Any]] = []
  private var section = ""
  private var now = 1.0

  init() throws {
    (window, canvas, page) = try makeGallery()
    page.scrollModifiers = { [] }
    // The checks time fades, which Reduce Motion skips, and GitHub's Macs have it on.
    canvas.reduceMotionOverride = false
    canvas.components.onNotification = { [unowned self] in notifications.append("\($0 ?? "canvas") \($1.rawValue)") }
    let announce = runtime.onAnnounce
    runtime.onAnnounce = { [unowned self] in
      spoken.append($0)
      announce($0, $1)
    }
  }

  /// Returns whether everything passed.
  func run() throws -> Bool {
    try frames()
    try checkCanvas()
    try checkControls()
    try checkKitComponents()
    try checkKitLater()
    try checkFields()
    try checkActions()
    try checkNavigation()
    try checkLists()
    try checkSurfaces()
    try checkPopups()
    try checkMenus()
    try checkPickers()
    try checkIdle()
    checkGrowth()
    checkCost()
    let passed = checks.allSatisfy { $0["passed"] as? Bool == true }
    let output: [String: Any] = ["passed": passed, "checks": checks, "trees": trees]
    let json = try JSONSerialization.data(withJSONObject: output, options: [.prettyPrinted, .sortedKeys])
    print(String(decoding: json, as: UTF8.self))
    return passed
  }

  // MARK: Recording

  func about(_ section: String) { self.section = section }
  func expect(_ name: String, _ passed: Bool, _ detail: Any? = nil) {
    var check: [String: Any] = ["about": section, "name": name, "passed": passed]
    if !passed, let detail { check["detail"] = "\(detail)" }
    checks.append(check)
  }
  func equal<T: Equatable>(_ name: String, _ got: T, _ wanted: T) { expect(name, got == wanted, "got \(got), wanted \(wanted)") }

  // MARK: Input

  /// Frames, on the check's own clock. A few are drawn: what one binds may take the next step to
  /// answer, as a popup does to take focus, and show in the one after.
  func frames(_ seconds: Double = 0) throws {
    for _ in 0..<max(2, Int((seconds * 120).rounded(.up))) { pass(1.0 / 120) }
    for _ in 0..<3 {
      _ = try canvas.captureHeadlessSnapshot(scaleOverride: 1)
      pass(1.0 / 120)
    }
    _ = try canvas.captureHeadlessSnapshot(scaleOverride: 1)
  }
  func pass(_ seconds: Double) {
    now += seconds
    _ = page.step(dt: 1 / 120, viewportPt: canvas.bounds.size, now: now)
  }

  /// Lets an action's task run, for as long as it takes and no longer. The first one on a slow Mac takes
  /// longer than most. What hasn't happened in five seconds never will, and fails the check that follows.
  func wait(until isDone: () -> Bool) throws {
    let limit = Date(timeIntervalSinceNow: 5)
    while !isDone(), Date() < limit { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
    try frames()
  }

  /// Events as AppKit delivers them.
  func mouse(_ type: NSEvent.EventType, _ point: CGPoint, _ modifiers: NSEvent.ModifierFlags = [], clicks: Int = 1) {
    let event = NSEvent.mouseEvent(with: type, location: canvas.convert(point, to: nil), modifierFlags: modifiers, timestamp: 0,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    switch type {
    case .leftMouseDown: canvas.mouseDown(with: event)
    case .leftMouseDragged: canvas.mouseDragged(with: event)
    case .leftMouseUp: canvas.mouseUp(with: event)
    case .rightMouseDown: canvas.rightMouseDown(with: event)
    case .rightMouseDragged: canvas.rightMouseDragged(with: event)
    case .rightMouseUp: canvas.rightMouseUp(with: event)
    default: canvas.mouseMoved(with: event)
    }
  }
  func click(_ point: CGPoint, _ modifiers: NSEvent.ModifierFlags = [], clicks: Int = 1) throws {
    mouse(.mouseMoved, point)
    for count in 1...clicks {
      mouse(.leftMouseDown, point, modifiers, clicks: count)
      mouse(.leftMouseUp, point, modifiers, clicks: count)
    }
    try frames()
  }
  func click(_ id: String, _ modifiers: NSEvent.ModifierFlags = []) throws { try click(center(id), modifiers) }
  /// Presses at a point and moves by each offset in turn, with a frame after each, then lets go.
  func drag(_ from: CGPoint, by offsets: [CGVector], _ modifiers: NSEvent.ModifierFlags = [], during: () -> Void = {}) throws {
    mouse(.mouseMoved, from)
    mouse(.leftMouseDown, from, modifiers)
    var at = from
    for offset in offsets {
      at = CGPoint(x: from.x + offset.dx, y: from.y + offset.dy)
      mouse(.leftMouseDragged, at, modifiers)
      try frames()
    }
    during()
    mouse(.leftMouseUp, at, modifiers)
    try frames()
  }
  func frame(_ id: String) -> CGRect { canvas.lastScene?.hitRegions.last { $0.id == id }?.rectPt ?? .zero }
  func center(_ id: String) -> CGPoint { CGPoint(x: frame(id).midX, y: frame(id).midY) }

  /// The canvas holds moves back while scrolling, and passes them on with the next frame.
  func move(_ point: CGPoint) throws {
    mouse(.mouseMoved, point)
    try frames()
  }
  /// A wheel's notch.
  func wheel(_ dy: Float, at point: CGPoint) throws {
    try move(point)
    canvas.processScrollEvent(deltaX: 0, deltaY: dy, locationPt: point, isPrecise: false, phase: [], momentumPhase: [])
    try frames()
  }

  func press(_ code: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags = []) throws {
    canvas.keyDown(with: NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil,
      characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!)
    try frames()
  }
  enum Named: UInt16 {
    case enter = 36, tab = 48, space = 49, delete = 51, escape = 53
    case home = 115, pageUp = 116, end = 119, pageDown = 121, left = 123, right = 124, down = 125, up = 126
  }
  func press(_ key: Named, _ modifiers: NSEvent.ModifierFlags = []) throws {
    let characters = switch key {
    case .enter: "\r"
    case .tab: "\t"
    case .space: " "
    case .delete: "\u{7F}"
    case .escape: "\u{1B}"
    case .home: "\u{F729}"
    case .pageUp: "\u{F72C}"
    case .end: "\u{F72B}"
    case .pageDown: "\u{F72D}"
    case .left: "\u{F702}"
    case .right: "\u{F703}"
    case .down: "\u{F701}"
    case .up: "\u{F700}"
    }
    try press(key.rawValue, characters, modifiers)
  }
  func type(_ text: String) throws { for character in text { try press(0, String(character)) } }

  /// As AppKit says the window became key or stopped being it.
  func window(isKey: Bool) throws {
    NotificationCenter.default.post(name: isKey ? NSWindow.didBecomeKeyNotification : NSWindow.didResignKeyNotification, object: window)
    try frames()
  }

  // MARK: The tree, as an accessibility client walks it

  func all(_ from: [Any]? = nil) -> [ZeroKitAXElement] {
    ((from ?? canvas.accessibilityChildren() ?? []) as? [ZeroKitAXElement] ?? []).flatMap { [$0] + all($0.accessibilityChildren() ?? []) }
  }
  func element(_ id: String) -> ZeroKitAXElement? { all().first { $0.regionID == id } }
  func value(_ id: String) -> String { element(id)?.accessibilityValue().map { "\($0)" } ?? "none" }
  /// Role, subrole, name and value, in one line.
  func says(_ id: String) -> String {
    guard let element = element(id) else { return "nothing" }
    let role = [element.accessibilityRole()?.rawValue, element.accessibilitySubrole()?.rawValue].compactMap { $0 }.joined(separator: "/")
    return "\(role) \"\(element.accessibilityLabel() ?? "")\" = \(value(id))"
  }
  /// What VoiceOver reads besides, like "Position 3 of 7".
  func extras(_ id: String) -> [String] {
    (element(id) as? ZeroKitComponentElement)?.accessibilityCustomContent.map { "\($0.label) \($0.value)" } ?? []
  }
  func focusedID() -> String? { (canvas.accessibilityFocusedUIElement as? ZeroKitAXElement)?.regionID }
  var focused: String? { runtime.focused?.description }
  func voicePress(_ id: String) throws -> Bool {
    defer { try? frames() }
    return element(id)?.accessibilityPerformPress() ?? false
  }
  func voiceEscape(_ id: String) throws -> Bool {
    defer { try? frames() }
    return element(id)?.accessibilityPerformCancel() ?? false
  }
  /// The parts right under the canvas, as VoiceOver finds them.
  var exposed: [String] { (canvas.accessibilityChildren() as? [ZeroKitAXElement] ?? []).map(\.regionID) }
  /// What clients were told since the last call.
  func posted() -> [String] {
    canvas.components.reportChanges()
    defer { notifications = [] }
    return notifications
  }

  /// What NSAccessibility says of an element and those inside it.
  func describe(_ element: ZeroKitAXElement) -> [String: Any] {
    var node: [String: Any] = ["id": element.regionID, "role": element.accessibilityRole()?.rawValue ?? "none"]
    func add(_ key: String, _ value: Any?) { if let value { node[key] = value } }
    add("subrole", element.accessibilitySubrole()?.rawValue)
    add("label", element.accessibilityLabel())
    add("value", element.accessibilityValue().map { "\($0)" })
    add("valueDescription", element.accessibilityValueDescription())
    add("help", element.accessibilityHelp())
    if !element.isAccessibilityEnabled() { node["enabled"] = false }
    if element is ZeroKitComponentElement, element.isAccessibilitySelectorAllowed(#selector(NSAccessibilityElement.isAccessibilityExpanded)) {
      node["expanded"] = element.isAccessibilityExpanded()
    }
    if element.isAccessibilityFocused() { node["focused"] = true }
    if element.isAccessibilitySelected() { node["selected"] = true }
    if element.isAccessibilityModal() { node["modal"] = true }
    let children = element.accessibilityChildren() as? [ZeroKitAXElement] ?? []
    if !children.isEmpty { node["children"] = children.map(describe) }
    return node
  }
  func recordTree(_ name: String) {
    trees[name] = (canvas.accessibilityChildren() as? [ZeroKitAXElement] ?? []).map(describe)
    let ids = all().map(\.regionID)
    equal("nothing on the \(name) page is exposed twice", Set(ids).count, ids.count)
    let named: [NSAccessibility.Role] = [.button, .menuButton, .popUpButton, .link, .checkBox, .radioButton, .slider, .textField, .textArea]
    let unnamed = all().filter { element in
      guard let role = element.accessibilityRole(), named.contains(role) else { return false }
      return (element.accessibilityLabel() ?? "").isEmpty
    }
    equal("every control on the \(name) page has a name", unnamed.map(\.regionID), [])
  }

  /// With nothing open or moving, no timer or frame callback is left, and the canvas stops.
  func expectRest() {
    equal("no layer is left", runtime.layers.layers.map(\.content.description), [])
    equal("nor a timer", runtime.nextTimer, nil)
    expect("nor a frame callback", !runtime.needsFrames)
    canvas.renderNowSynchronously(settleIdle: true)
    let rendered = canvas.renderedFrameCount
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
    expect("the canvas renders nothing more", canvas.isIdleSuspended && canvas.renderedFrameCount == rendered,
           "\(canvas.renderedFrameCount - rendered) frames")
  }

  /// Opens a page with its tab.
  func open(_ name: String) throws {
    about(name)
    try click("pages/tab:\(name)")
    equal("its tab opens the page", page.pages.state.value, name)
    recordTree(name)
  }
}
