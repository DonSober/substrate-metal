import AppKit
import Foundation
import SubstrateCore
import ZeroKitCore
import ZeroKitMac

// `--agent-inspect`: renders the page headless, plays a JSON list of actions against it, and prints
// what an agent needs to check its work without guessing from pixels: every hit region, the
// accessibility tree the canvas exports, frame metrics, and a set of invariant checks. Ported from
// ZeroKit's showcase (see docs/zerokit/CHANGES.md); `tools/zerokit-mcp.py` wraps it for MCP.
//
//     Substrate --agent-inspect [--actions '<json>'] [--screenshot out.png] [--assert-invariants]
//                               [any snapshot option: --size, --buttons, --scroll, --change, --pointer, --at …]
//
// Actions (each an object with "op"):
//   {"op":"step","frames":60,"dt":0.00833}           advance the clock
//   {"op":"hover","x":700,"y":640} | {"op":"hover","id":"…"} | {"op":"hover","clear":true}
//   {"op":"click","id":"…"} | {"op":"click","x":…,"y":…}   press and release, as the canvas does
//   {"op":"diagnose_click","id":"…"}                 can that target be clicked? (no click)
//   {"op":"drag","fromX":…,"fromY":…,"toX":…,"toY":…,"frames":30,"option":false,"dir":"optional/frames"}
//   {"op":"scroll","dy":300}                         a trackpad scroll, then its release
//   {"op":"swipe","zone":"…","dx":-200}               a sideways swipe over a zone (heat map)
//   {"op":"pinch","delta":1.0}                       a trackpad pinch at the pointer (1.0 doubles)
//   {"op":"type","text":"inv"}                       into the focused text field
//   {"op":"key","key":"escape","cmd":false,"shift":false,"option":false}   press and release;
//                                                    "hold":true leaves it down until {"op":"keyup","key":"h"}
//   {"op":"change","to":"month"}                     any --change value
//   {"op":"resize","width":1000,"height":700}
//   {"op":"record","dir":"out/frames","frames":60,"dt":0.0333,"fromX":…,"fromY":…,"toX":…,"toY":…}

struct AgentInspectOptions {
  var screenshotPath: String?
  var actionsJSON: String?
  var assertInvariants = false

  /// Takes this mode's flags out of `arguments`, leaving the rest for `LaunchOptions`.
  /// Returns nil without `--agent-inspect`.
  static func extract(from arguments: inout [String]) throws -> AgentInspectOptions? {
    guard let i = arguments.firstIndex(of: "--agent-inspect") else { return nil }
    arguments.remove(at: i)
    var options = AgentInspectOptions()
    func take(_ flag: String) throws -> String? {
      guard let j = arguments.firstIndex(of: flag) else { return nil }
      guard j + 1 < arguments.count else { throw LaunchOptions.UsageError(description: "\(flag) needs a value") }
      let value = arguments[j + 1]
      arguments.removeSubrange(j...(j + 1))
      return value
    }
    options.screenshotPath = try take("--screenshot")
    options.actionsJSON = try take("--actions")
    if let j = arguments.firstIndex(of: "--assert-invariants") {
      arguments.remove(at: j)
      options.assertInvariants = true
    }
    return options
  }
}

@MainActor
func runAgentInspect(_ inspect: AgentInspectOptions, _ options: LaunchOptions) throws {
  let (canvas, controller) = try makeCanvas(today: options.today, viewport: options.viewport,
                                            appearance: options.appearance)
  options.configure(controller.page)
  // What the page hands over is reported, not put on the user's clipboard or in a save panel.
  var copied: [String] = []
  var savedFiles: [[String: Any]] = []
  controller.page.copyToClipboard = { copied.append($0) }
  controller.page.saveFiles = { files in
    for file in files {
      let url = FileManager.default.temporaryDirectory.appendingPathComponent("substrate-inspect-\(file.name)")
      try? file.data.write(to: url)
      savedFiles.append(["name": file.name, "path": url.path, "bytes": file.data.count])
    }
  }
  controller.page.scroll(by: options.scrollY)
  var snap = try canvas.captureHeadlessSnapshot(scaleOverride: 2)
  for point in options.pointer {
    let id = snap.scene.hitTest(pointPt: point)?.id
    canvas.setSyntheticPointer(point, hoveredID: id)
    controller.handleHover(id: id, pointerPt: point)
  }
  if let change = options.change { controller.page.apply(change.action) }

  var now: CFTimeInterval = 1
  let viewport = { canvas.bounds.size }
  func step(frames: Int, dt: Float) {
    for _ in 0..<frames {
      now += Double(dt)
      _ = controller.step(dt: dt, viewportPt: viewport(), now: now)
    }
  }
  step(frames: Int((options.atMs * 120 / 1000).rounded()), dt: 1 / 120)
  snap = try canvas.captureHeadlessSnapshot(scaleOverride: 2)

  var log: [[String: Any]] = []
  var failedActions: [[String: Any]] = []
  var failedDiagnoses: [[String: Any]] = []
  var recordIndex = 0
  func fail(_ record: [String: Any]) {
    log.append(record)
    failedActions.append(record)
  }
  func writeFrame(_ image: CGImage, dir: String) throws {
    try savePNG(image, to: String(format: "%@/frame_%05d.png", dir, recordIndex))
    recordIndex += 1
  }
  func hover(_ point: CGPoint?) {
    let id = point.flatMap { snap.scene.hitTest(pointPt: $0)?.id }
    canvas.setSyntheticPointer(point, hoveredID: id)
    controller.handleHover(id: id, pointerPt: point)
  }

  if let json = inspect.actionsJSON {
    guard let data = json.data(using: .utf8),
          let actions = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
      throw LaunchOptions.UsageError(description: "--actions takes a JSON array of action objects")
    }
    for act in actions {
      let op = (act["op"] as? String ?? "").lowercased()
      func number(_ key: String) -> Double? { (act[key] as? NSNumber)?.doubleValue }
      switch op {
      case "step":
        let frames = max(1, min(6000, act["frames"] as? Int ?? 1))
        let dt = Float(number("dt") ?? 1 / 120)
        step(frames: frames, dt: dt)
        log.append(["op": op, "frames": frames, "dt": Double(dt), "ok": true])

      case "hover":
        if (act["clear"] as? Bool) == true {
          hover(nil)
        } else if let x = number("x"), let y = number("y") {
          hover(CGPoint(x: x, y: y))
        } else if let id = act["id"] as? String, let region = snap.scene.hitRegions.last(where: { $0.id == id }) {
          canvas.setSyntheticPointer(region.screenCenterPt, hoveredID: id)
          controller.handleHover(id: id, pointerPt: region.screenCenterPt)
        } else {
          fail(["op": op, "ok": false, "reason": "missingTargetOrPoint"])
          continue
        }
        log.append(["op": op, "ok": true])

      case "click", "diagnose_click":
        let targetID = act["id"] as? String
        var point: CGPoint?
        if let id = targetID {
          guard let region = snap.scene.hitRegions.first(where: { $0.id == id }) else {
            let record: [String: Any] = ["op": op, "target": id, "ok": false, "reason": "targetNotInScene"]
            log.append(record)
            failedDiagnoses.append(record)
            continue
          }
          let visible = region.clipRectPt.map { region.rectPt.intersection($0) } ?? region.rectPt
          guard !visible.isNull, visible.width > 0.5, visible.height > 0.5 else {
            let record: [String: Any] = ["op": op, "target": id, "ok": false, "reason": "clippedOutOfViewport"]
            log.append(record)
            failedDiagnoses.append(record)
            continue
          }
          point = abs(region.bodyAngleRad) > 1e-5 ? region.screenCenterPt : CGPoint(x: visible.midX, y: visible.midY)
        } else if let x = number("x"), let y = number("y") {
          point = CGPoint(x: x, y: y)
        }
        guard let point else {
          fail(["op": op, "ok": false, "reason": "missingTargetOrPoint"])
          continue
        }
        var diagnostic: [String: Any] = [:]
        var reachable = true
        if let id = targetID {
          let d = snap.scene.diagnoseClick(at: point, intendedTargetID: id)
          reachable = d.reachable
          diagnostic = [
            "target": d.target, "pointPt": d.pointPt, "visible": d.visible, "enabled": d.enabled,
            "reachable": d.reachable, "actualWinner": d.actualWinner as Any,
            "interceptedBy": d.interceptedBy as Any, "reason": d.reason, "candidateCount": d.candidateCount,
          ]
          if !reachable { failedDiagnoses.append(diagnostic) }
        }
        if op == "click" && reachable {
          // As the canvas does: the controller sees the press first, and only an unclaimed press
          // acts on what's under it.
          hover(point)
          let hit = snap.scene.hitTest(pointPt: point)
          var modifiers: KeyModifiers = []
          if act["cmd"] as? Bool == true { modifiers.insert(.command) }
          if act["option"] as? Bool == true { modifiers.insert(.option) }
          if controller.handlePointerDown(pointPt: point, clickCount: 1, modifiers: modifiers) {
            controller.handlePointerUp(pointPt: point)
          } else if let id = hit?.id {
            controller.handleAction(id: id, pointPt: point, modifiers: [], clickCount: 1)
          }
        }
        log.append(["op": op, "target": targetID ?? "\(Int(point.x)),\(Int(point.y))", "ok": reachable,
                    "diagnostic": diagnostic])

      case "drag":
        guard let fx = number("fromX"), let fy = number("fromY"), let tx = number("toX"), let ty = number("toY") else {
          fail(["op": op, "ok": false, "reason": "missingCoords"])
          continue
        }
        let frames = max(2, min(600, act["frames"] as? Int ?? 30))
        let dt = Float(number("dt") ?? 1 / 60)
        let dir = act["dir"] as? String
        let start = CGPoint(x: fx, y: fy)
        hover(start)
        let held = controller.handlePointerDown(pointPt: start, clickCount: 1,
                                                modifiers: act["option"] as? Bool == true ? .option : [])
        for f in 0..<frames {
          let u = Double(f) / Double(frames - 1)
          let s = u * u * (3 - 2 * u)
          let p = CGPoint(x: fx + (tx - fx) * s, y: fy + (ty - fy) * s)
          canvas.setSyntheticPointer(p, hoveredID: nil)
          controller.handlePointerDrag(pointPt: p)
          step(frames: 1, dt: dt)
          if let dir, !dir.isEmpty {
            snap = try canvas.captureHeadlessSnapshot(scaleOverride: 2)
            try writeFrame(snap.image, dir: dir)
          }
        }
        controller.handlePointerUp(pointPt: CGPoint(x: tx, y: ty))
        log.append(["op": op, "frames": frames, "pressClaimed": held, "ok": true])

      case "scroll":
        let dy = Float(number("dy") ?? 0)
        // A trackpad gesture: the movement, then the lift with no movement of its own.
        controller.handleVerticalScroll(deltaY: dy, isPrecise: true, began: true, ended: false, viewportPt: viewport())
        controller.handleVerticalScroll(deltaY: 0, isPrecise: true, began: false, ended: true, viewportPt: viewport())
        log.append(["op": op, "dy": Double(dy), "ok": true])

      case "swipe":
        let zone = act["zone"] as? String ?? Page.heatmapZoneID
        let dx = Float(number("dx") ?? 0)
        controller.handleHorizontalScroll(zoneID: zone, deltaX: dx, isPrecise: true, began: true, ended: false,
                                          isMomentum: false, cancelled: false, viewportPt: viewport())
        controller.handleHorizontalScroll(zoneID: zone, deltaX: 0, isPrecise: true, began: false, ended: true,
                                          isMomentum: false, cancelled: false, viewportPt: viewport())
        log.append(["op": op, "zone": zone, "dx": Double(dx), "ok": true])

      case "pinch":
        let delta = Float(number("delta") ?? 0)
        controller.handlePinch(magnificationDelta: delta, phase: .changed, timestamp: 0)
        log.append(["op": op, "delta": Double(delta), "ok": true])

      case "type":
        guard let text = act["text"] as? String, !text.isEmpty else {
          fail(["op": op, "ok": false, "reason": "missingText"])
          continue
        }
        guard controller.activeTextInputContext != nil else {
          fail(["op": op, "text": text, "ok": false, "reason": "noActiveTextEditor"])
          continue
        }
        controller.mutateActiveTextEditor { $0.insertText(text) }
        log.append(["op": op, "text": text, "ok": true])

      case "key", "keyup":
        let name = (act["key"] as? String ?? "").lowercased()
        var modifiers: KeyModifiers = []
        if (act["cmd"] as? Bool) == true { modifiers.insert(.command) }
        if (act["shift"] as? Bool) == true { modifiers.insert(.shift) }
        if (act["option"] as? Bool) == true { modifiers.insert(.option) }
        guard let (code, chars) = keyCode(for: name) else {
          fail(["op": op, "key": name, "ok": false, "reason": "unsupportedKey"])
          continue
        }
        let event = KeyEvent(keyCode: code, characters: chars, charactersIgnoringModifiers: chars, modifiers: modifiers)
        let handled = op == "keyup" || controller.handleKeyDown(event)
        if handled, op == "keyup" || (act["hold"] as? Bool) != true { controller.handleKeyUp(event) }
        let record: [String: Any] = ["op": op, "key": name, "ok": handled, "handled": handled]
        if handled { log.append(record) } else { fail(record.merging(["reason": "keyNotHandled"]) { $1 }) }

      case "change":
        guard let name = act["to"] as? String, let change = LaunchOptions.Change(rawValue: name) else {
          fail(["op": op, "ok": false, "reason": "unknownChange",
                "choices": LaunchOptions.Change.allCases.map(\.rawValue)])
          continue
        }
        controller.page.apply(change.action)
        log.append(["op": op, "to": name, "ok": true])

      case "resize":
        let w = max(320, number("width") ?? Double(canvas.bounds.width))
        let h = max(240, number("height") ?? Double(canvas.bounds.height))
        canvas.frame = NSRect(x: 0, y: 0, width: w, height: h)
        log.append(["op": op, "width": w, "height": h, "ok": true])

      case "record":
        guard let dir = act["dir"] as? String, !dir.isEmpty else {
          fail(["op": op, "ok": false, "reason": "missingDir"])
          continue
        }
        let frames = max(1, min(1800, act["frames"] as? Int ?? 60))
        let dt = Float(number("dt") ?? 1 / 30)
        let path = (number("fromX"), number("fromY"), number("toX"), number("toY"))
        for f in 0..<frames {
          if let fx = path.0, let fy = path.1, let tx = path.2, let ty = path.3 {
            let u = frames > 1 ? Double(f) / Double(frames - 1) : 1
            let s = u * u * (3 - 2 * u)
            hover(CGPoint(x: fx + (tx - fx) * s, y: fy + (ty - fy) * s))
          }
          step(frames: 1, dt: dt)
          snap = try canvas.captureHeadlessSnapshot(scaleOverride: 2)
          try writeFrame(snap.image, dir: dir)
        }
        log.append(["op": op, "frames": frames, "totalFrames": recordIndex, "ok": true])

      default:
        fail(["op": op, "ok": false, "reason": "unsupportedOp"])
      }
      snap = try canvas.captureHeadlessSnapshot(scaleOverride: 2)
    }
  }

  if let path = inspect.screenshotPath { try savePNG(snap.image, to: path) }

  // The accessibility tree as VoiceOver would get it from the canvas.
  let bridge = ZeroKitAccessibilityBridge(hostView: canvas)
  let topLevel = (bridge.children() as? [ZeroKitAXElement]) ?? []
  var roles = Set<String>()
  var nodeCount = 0
  func serialize(_ element: ZeroKitAXElement) -> [String: Any] {
    nodeCount += 1
    let role = element.accessibilityRole()?.rawValue ?? "AXUnknown"
    roles.insert(role)
    let children = (element.accessibilityChildren() as? [ZeroKitAXElement]) ?? []
    var node: [String: Any] = ["id": element.regionID, "role": role, "label": element.accessibilityLabel() ?? "",
                               "enabled": element.isAccessibilityEnabled(), "childCount": children.count]
    if let value = element.accessibilityValue() as? String, !value.isEmpty { node["value"] = value }
    if !children.isEmpty { node["children"] = children.map(serialize) }
    return node
  }
  let axTree = topLevel.map(serialize)

  func round1(_ v: CGFloat) -> Double { (Double(v) * 10).rounded() / 10 }
  let regions: [[String: Any]] = snap.scene.hitRegions.map { r in
    [
      "id": r.id, "role": r.role.rawValue, "axRole": ZeroKitAXElement.exportedRoleName(for: r.role),
      "label": r.label, "value": r.value ?? "", "help": r.help ?? "",
      "rect": ["x": round1(r.rectPt.minX), "y": round1(r.rectPt.minY), "w": round1(r.rectPt.width), "h": round1(r.rectPt.height)],
      "zOrder": r.zOrder, "isSelected": r.isSelected, "isEnabled": r.isEnabled, "isInteractive": r.isInteractive,
    ]
  }

  let luma = lumaRange(snap.image)
  let checks: [[String: Any]] = [
    ["name": "non_empty_framebuffer", "passed": luma > 0.02, "lumaRange": luma],
    ["name": "non_empty_ax_projection", "passed": !topLevel.isEmpty, "topLevelCount": topLevel.count, "totalNodes": nodeCount],
    ["name": "zero_ghost_click_occlusions", "passed": failedDiagnoses.isEmpty, "failures": failedDiagnoses.count],
    ["name": "all_actions_succeeded", "passed": failedActions.isEmpty, "failures": failedActions.count],
    ["name": "precompiled_shaders_loaded", "passed": canvas.compositor.resources.precompiledMetallibLoaded],
    ["name": "cpu_encode_under_120hz_budget", "passed": snap.metrics.cpuEncodeMs < 8.33, "cpuEncodeMs": snap.metrics.cpuEncodeMs],
  ]
  let allPassed = checks.allSatisfy { ($0["passed"] as? Bool) == true }
  let page = controller.page
  var out: [String: Any] = [
    "viewportPt": ["w": Double(canvas.bounds.width), "h": Double(canvas.bounds.height)],
    "pixelSize": ["w": snap.image.width, "h": snap.image.height],
    "scale": 2.0,
    "page": [
      "period": "\(page.state.period)", "layout": "\(page.state.layout)",
      "searchFocused": page.state.isSearchFocused, "search": page.state.search.text,
      "selected": page.state.selected, "invoices": page.docs.count,
    ],
    "copied": copied, "savedFiles": savedFiles,
    "metrics": [
      "cpuEncodeMs": snap.metrics.cpuEncodeMs, "gpuExecMs": snap.metrics.gpuExecMs,
      "drawCalls": snap.metrics.drawCalls, "uiInstances": snap.metrics.uiInstances,
      "cards": snap.metrics.cardCount, "glyphQuads": snap.metrics.glyphQuads,
    ],
    "axProjection": ["topLevelCount": topLevel.count, "totalNodeCount": nodeCount,
                     "exportedRoles": roles.sorted(), "tree": axTree],
    "hitRegionCount": regions.count,
    "hitRegions": regions,
    "actionLog": log,
    "invariants": ["allPassed": allPassed, "checks": checks],
  ]
  if let path = inspect.screenshotPath { out["screenshotPath"] = path }

  let json = try JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])
  print(String(decoding: json, as: UTF8.self))
  if inspect.assertInvariants && !allPassed {
    fputs("Substrate: agent-inspect invariant failed\n", stderr)
    exit(1)
  }
}

/// macOS virtual key codes for the keys an action can name: the named ones, and any single
/// letter or digit.
private func keyCode(for name: String) -> (UInt16, String)? {
  let named: [String: (UInt16, String)] = [
    "return": (36, "\r"), "enter": (36, "\r"), "escape": (53, "\u{1B}"), "esc": (53, "\u{1B}"),
    "tab": (48, "\t"), "backspace": (51, "\u{7F}"), "delete": (51, "\u{7F}"), "space": (49, " "),
    "up": (126, ""), "down": (125, ""), "left": (123, ""), "right": (124, ""), "home": (115, ""), "end": (119, ""),
  ]
  if let key = named[name] { return key }
  let ansi: [Character: UInt16] = [
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
    "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
    "9": 25, "7": 26, "8": 28, "0": 29, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40,
    "n": 45, "m": 46, "=": 24, "-": 27,
  ]
  if name.count == 1, let c = name.first, let code = ansi[c] { return (code, name) }
  return nil
}

/// The spread of luma across a coarse grid of samples: near 0 means a blank frame.
private func lumaRange(_ image: CGImage) -> Double {
  let w = 64, h = 40
  var pixels = [UInt8](repeating: 0, count: w * h * 4)
  let drawn: Bool = pixels.withUnsafeMutableBytes { buf in
    guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    return true
  }
  guard drawn else { return 0 }
  var lo = 1.0, hi = 0.0
  for i in stride(from: 0, to: pixels.count, by: 4) {
    let l = (0.2126 * Double(pixels[i]) + 0.7152 * Double(pixels[i + 1]) + 0.0722 * Double(pixels[i + 2])) / 255
    lo = min(lo, l)
    hi = max(hi, l)
  }
  return max(0, hi - lo)
}
