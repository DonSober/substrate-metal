import CoreGraphics
import Foundation
import SubstrateMotion
import ZeroKitCore

/// The motion playground (the third rail item, `.clients`): every transition the app reads by
/// name (`AppMotion`), plus patterns of your own, tuned live with a DialKit panel and played on a
/// stage. Edits apply to the app at once (`MotionLibrary.shared`); Save writes them to
/// `Sources/SubstrateMotion/Resources/motion-presets.json`.
@MainActor
final class MotionPlayground {
  /// Saved names under this prefix are your own patterns, not tied to any code.
  nonisolated static let patternPrefix = "pattern."

  /// The preset being tuned: an `AppMotion` one, or a pattern.
  private(set) var selected: String = AppMotion.all.first?.name ?? ""
  private var openFolders: Set<String> = ["transition", "playback", "stage"]
  /// Playback speed for the stage (DialKit's Speed knob): 0.25 plays at quarter speed.
  private(set) var speed: Double = 1
  private var staggerEachMs: Double = 40
  private var staggerFrom = 0
  private var status: String?

  // The stage: one value drives the move, scale, fade and colour lanes; the stagger lane has its own.
  private var progress = MotionValue(0)
  private var bars = Array(repeating: MotionValue(0), count: 12)
  private var forward = false

  // Pointer.
  private var pointer: CGPoint?
  private var pressed: String?
  private var listScroll: CGFloat = 0
  private var panelScroll: CGFloat = 0
  private var listContent: CGFloat = 0
  private var panelContent: CGFloat = 0

  /// Hands text to the clipboard (set by the platform layer: the page can't reach AppKit).
  var copy: ((String) -> Void)?

  private let help: DialHelp
  private let entry: DialEntry

  init(help: DialHelp, entry: DialEntry) {
    self.help = help
    self.entry = entry
    if let first = MotionLibrary.shared.names(withPrefix: Self.patternPrefix).first { selected = first }
  }

  // MARK: Presets

  private var patterns: [MotionPreset] {
    MotionLibrary.shared.names(withPrefix: Self.patternPrefix).map { name in
      MotionPreset(name, group: "Patterns", label: Self.patternLabel(name), MotionLibrary.shared.override(named: name)!)
    }
  }

  private static func patternLabel(_ name: String) -> String {
    "Pattern " + name.dropFirst(patternPrefix.count)
  }

  private var preset: MotionPreset {
    if let app = AppMotion.all.first(where: { $0.name == selected }) { return app }
    if let spec = MotionLibrary.shared.override(named: selected) {
      return MotionPreset(selected, group: "Patterns", label: Self.patternLabel(selected), spec)
    }
    return AppMotion.all[0]
  }

  private var spec: MotionSpec { preset.spec }

  private func setSpec(_ spec: MotionSpec) {
    MotionLibrary.shared.set(spec, named: selected)
    status = nil
  }

  // MARK: Layout

  private struct Frames {
    let list: CGRect
    let panel: CGRect
    let stage: CGRect
  }

  private func frames(in area: CGRect) -> Frames {
    let inset: CGFloat = 16
    let listW: CGFloat = 248
    let maxH = area.height - inset * 2
    let list = CGRect(x: area.minX + inset, y: area.minY + inset, width: listW, height: maxH)
    let panelH = min(maxH, panelContent + 20 + help.footerHeight)
    let panel = CGRect(x: area.maxX - inset - DialStyle.panelWidth, y: area.minY + inset,
                       width: DialStyle.panelWidth, height: max(120, panelH))
    let stage = CGRect(x: list.maxX + 24, y: area.minY + inset, width: max(120, panel.minX - list.maxX - 48),
                       height: maxH)
    return Frames(list: list, panel: panel, stage: stage)
  }

  // MARK: Drawing

  func draw(in ctx: RenderContext, area: CGRect, zoom: StageZoom) {
    let f = frames(in: area)
    let hovered = pointer.flatMap { p in hits(at: p) }
    lastHitsBuffer = []
    zoom.draw(ctx, in: f.stage) { drawStage(ctx, f.stage) }
    drawList(ctx, f.list, hovered: hovered)
    drawPanel(ctx, f.panel, hovered: hovered)
    lastHits = lastHitsBuffer
  }

  /// The hit under `point` from the last frame drawn.
  private func hits(at point: CGPoint) -> String? {
    lastHits.last(where: { $0.rect.contains(point) })?.id
  }

  private(set) var lastHits: [DialHit] = []

  private func drawList(_ ctx: RenderContext, _ rect: CGRect, hovered: String?) {
    DialBuilder.card(ctx, rect)
    let clip = rect.insetBy(dx: 1, dy: 1)
    let b = DialBuilder(ctx: ctx, x: rect.minX + DialStyle.insetX, width: rect.width - DialStyle.insetX * 2,
                        top: rect.minY + 4 - listScroll, clip: clip, hovered: hovered, active: pressed)
    let start = b.y
    ctx.withClip(clip) {
      b.title("App motion", note: "\(AppMotion.all.count)")
      var group = ""
      for p in AppMotion.all + patterns {
        if p.group != group {
          group = p.group
          b.caption(group)
        }
        b.listRow("pg.preset.\(p.name)", p.label, detail: Self.summary(p.spec), selected: p.name == selected,
                  modified: MotionLibrary.shared.isUnsaved(p, isPattern: p.name.hasPrefix(Self.patternPrefix)))
      }
      b.space(4)
    }
    listContent = b.y - start
    lastHitsBuffer.append(contentsOf: b.hits)
  }

  private var lastHitsBuffer: [DialHit] = []

  private func drawPanel(_ ctx: RenderContext, _ rect: CGRect, hovered: String?) {
    DialBuilder.card(ctx, rect)
    let clip = help.content(of: rect)
    let b = DialBuilder(ctx: ctx, x: rect.minX + DialStyle.insetX, width: rect.width - DialStyle.insetX * 2,
                        top: rect.minY + 4 - panelScroll, clip: clip, hovered: hovered, active: pressed,
                        entry: entry, help: PanelHelp.motion)
    let start = b.y
    let preset = self.preset
    let spec = self.spec
    ctx.withClip(clip) {
      b.title(preset.label, note: preset.group)
      b.readout("pg.key", "Key", preset.name, mono: true)

      if b.folder("pg.folder.transition", "Transition", open: openFolders.contains("transition")) {
        transitionRows(b, spec)
      }
      if b.folder("pg.folder.playback", "Playback", open: openFolders.contains("playback")) {
        playbackRows(b, spec)
      }
      if b.folder("pg.folder.stage", "Stage", open: openFolders.contains("stage")) {
        b.slider("pg.speed", "Speed", value: speed, range: 0...2, step: 0.05) { String(format: "%.2f×", $0) }
        b.slider("pg.staggerEach", "Stagger", value: staggerEachMs, range: 0...200, step: 5) { "\(Int($0)) ms" }
        b.segmented("pg.staggerFrom", "From", options: ["First", "Center", "Last"], selected: staggerFrom)
        b.buttons([(id: "pg.replay", label: "Replay", style: .plain), (id: "pg.toggle", label: "Toggle", style: .plain)])
      }
      b.space(6)
      b.buttons([(id: "pg.save", label: "Save", style: .primary), (id: "pg.copy", label: "Copy", style: .plain)])
      let isPattern = preset.name.hasPrefix(Self.patternPrefix)
      b.buttons([(id: "pg.newPattern", label: "New pattern", style: .plain),
                 (id: "pg.reset", label: isPattern ? "Delete" : "Reset", style: .plain)])
      if let status { b.note(status) }
      b.space(4)
    }
    panelContent = b.y - start
    help.draw(ctx, panel: rect, controls: b.controls, pointer: pointer, pressed: pressed != nil)
    lastHitsBuffer.append(contentsOf: b.hits)
  }

  private enum EditorType: Int { case easing, time, physics }

  private func editorType(_ spec: MotionSpec) -> EditorType {
    switch spec.kind {
    case .tween, .instant, .inertia: .easing
    case .spring(let p): p.visualDuration != nil || (p.stiffness == nil && p.damping == nil) ? .time : .physics
    }
  }

  private func transitionRows(_ b: DialBuilder, _ spec: MotionSpec) {
    let type = editorType(spec)
    switch spec.kind {
    case .tween(let duration, let ease):
      let bezier = Self.bezier(of: ease)
      let fn = ease.function
      b.easing("pg.curve", ease: { fn($0) }, bezier: bezier, cornerRadii: DialStyle.topRadii)
      b.segmented("pg.type", "Type", options: ["Easing", "Time", "Physics"], selected: type.rawValue,
                  cornerRadii: DialStyle.bottomRadii)
      b.readout("pg.ease", "Ease", bezier.map { String(format: "%.2f, %.2f, %.2f, %.2f", $0.0, $0.1, $0.2, $0.3) } ?? (ease.name ?? "custom"),
                mono: bezier != nil)
      b.segmented("pg.easeName", nil, options: ["In", "Out", "In out", "Linear"],
                  selected: Self.easeChoices.firstIndex(where: { Self.bezier(of: $0).map { $0 == (bezier ?? (-1, 0, 0, 0)) } ?? false }) ?? -1)
      b.slider("pg.duration", "Duration", value: duration, range: 0...2000, step: 10) { "\(Int($0)) ms" }
    case .spring(let p):
      let (samples, durationMs) = Self.springCurve(p)
      b.spring("pg.spring", samples: samples, durationMs: durationMs, cornerRadii: DialStyle.topRadii)
      b.segmented("pg.type", "Type", options: ["Easing", "Time", "Physics"], selected: type.rawValue,
                  cornerRadii: DialStyle.bottomRadii)
      b.space(DialStyle.gap)
      if type == .time {
        b.slider("pg.visualDuration", "Duration", value: p.visualDuration ?? 0.3, range: 0.05...2, step: 0.01) {
          String(format: "%.2f s", $0)
        }
        b.slider("pg.bounce", "Bounce", value: p.bounce ?? 0.25, range: 0...1, step: 0.01) { String(format: "%.2f", $0) }
      } else {
        b.slider("pg.stiffness", "Stiffness", value: p.stiffness ?? 100, range: 1...1000, step: 1) { "\(Int($0))" }
        b.slider("pg.damping", "Damping", value: p.damping ?? 10, range: 1...100, step: 0.5) { String(format: "%g", $0) }
        b.slider("pg.mass", "Mass", value: p.mass ?? 1, range: 0.1...10, step: 0.1) { String(format: "%.1f", $0) }
      }
      b.note(durationMs.isFinite ? "Settles in \(Int(durationMs)) ms" : "Never settles")
    case .inertia, .instant:
      b.segmented("pg.type", "Type", options: ["Easing", "Time", "Physics"], selected: -1)
      b.note("Inertia and instant aren't tunable here.")
    }
  }

  private func playbackRows(_ b: DialBuilder, _ spec: MotionSpec) {
    let pb = spec.playback
    b.slider("pg.delay", "Delay", value: pb.delayMs, range: 0...1000, step: 10) { "\(Int($0)) ms" }
    let repeatShown = pb.repeatCount == MotionPlayback.forever ? 11 : Double(pb.repeatCount)
    b.slider("pg.repeat", "Repeat", value: repeatShown, range: 0...11, step: 1) { $0 >= 11 ? "∞" : "\(Int($0))" }
    if pb.repeatCount > 0 {
      b.segmented("pg.repeatType", "Type", options: ["Loop", "Reverse", "Mirror"],
                  selected: [MotionRepeatType.loop, .reverse, .mirror].firstIndex(of: pb.repeatType) ?? 0)
      b.slider("pg.repeatDelay", "Repeat delay", value: pb.repeatDelayMs, range: 0...1000, step: 10) { "\(Int($0)) ms" }
    }
  }

  // MARK: Stage

  private func drawStage(_ ctx: RenderContext, _ rect: CGRect) {
    let scale = CGFloat(ctx.scale)
    let lanes = ["Move", "Scale", "Fade", "Colour", "Stagger"]
    let gap: CGFloat = 12
    let laneH = min(120, (rect.height - gap * CGFloat(lanes.count - 1)) / CGFloat(lanes.count))
    let total = laneH * CGFloat(lanes.count) + gap * CGFloat(lanes.count - 1)
    var y = (rect.midY - total / 2).rounded()
    let v = progress.value
    let ink = Theme.ink
    let blue = DialStyle.focus
    let orange = DisplayColor.oklch(0.72, 0.17, 55)
    for (i, name) in lanes.enumerated() {
      let lane = CGRect(x: rect.minX, y: y, width: rect.width, height: laneH)
      ctx.addRect(lane, radiusPt: 12, fill: Theme.white, border: DialStyle.border, borderWidthPt: 1)
      _ = ctx.drawText(name, xPt: Float(lane.minX + 14), yPt: DialStyle.top(centringCapsOn: lane.minY + 16, size: 12, scale: scale),
                       role: .systemMedium, sizePt: 12, color: DialStyle.textSecondary)
      let body = lane.insetBy(dx: 40, dy: 22).offsetBy(dx: 0, dy: 6)
      // Overshoot stays inside the lane.
      ctx.withClip(lane.insetBy(dx: 1, dy: 1)) {
      switch i {
      case 0:
        ctx.addRect(CGRect(x: body.minX, y: body.midY - 1, width: body.width, height: 2), radiusPt: 1, fill: DialStyle.surface)
        let r: CGFloat = 12
        let cx = body.minX + r + (body.width - r * 2) * CGFloat(v)
        ctx.addDot(CGPoint(x: cx, y: body.midY), radiusPt: r, color: ink)
      case 1:
        let side = min(body.height, 48)
        let s = Float(max(0, 0.35 + 0.65 * v))
        let box = CGRect(x: body.midX - side / 2, y: body.midY - side / 2, width: side, height: side)
        ctx.withScale(s, pivotPt: CGPoint(x: box.midX, y: box.midY)) {
          ctx.addRect(box, radiusPt: 10, fill: ink)
        }
      case 2:
        let side = min(body.height, 48)
        let box = CGRect(x: body.midX - side / 2, y: body.midY - side / 2 + CGFloat(1 - v) * 10, width: side, height: side)
        ctx.addRect(box, radiusPt: 10, fill: ink, opacity: Float(max(0, min(1, v))))
      case 3:
        let side = min(body.height, 48)
        let box = CGRect(x: body.midX - side / 2, y: body.midY - side / 2, width: side, height: side)
        ctx.addRect(box, radiusPt: 10, fill: Theme.mix(blue, orange, Float(max(0, min(1, v)))))
      default:
        let n = bars.count
        let w: CGFloat = 10
        let span = min(body.width, CGFloat(n) * 28)
        let step = span / CGFloat(n)
        for j in 0..<n {
          let bv = bars[j].value
          let h = max(4, body.height * CGFloat(0.15 + 0.85 * bv))
          let bx = body.midX - span / 2 + step * (CGFloat(j) + 0.5) - w / 2
          ctx.addRect(CGRect(x: bx, y: body.maxY - h, width: w, height: h), radiusPt: 5, fill: ink)
        }
      }
      }
      let readout = String(format: "%.3f", i == 4 ? (bars.last?.value ?? 0) : v)
      let rw = ctx.atlas.measureWidth(text: readout, role: .mono, sizePt: 11)
      _ = ctx.drawText(readout, xPt: Float(lane.maxX - 14 - rw), yPt: DialStyle.top(centringCapsOn: lane.minY + 16, size: 11, scale: scale),
                       role: .mono, sizePt: 11, color: DialStyle.textTertiary)
      y += laneH + gap
    }
    ctx.registerHit(HitRegion(id: "pg.stage", rectPt: rect, zOrder: 1, role: .button, label: "Stage: play"))
  }

  /// Plays the stage towards the other end, from wherever it is (an interruption retargets).
  func toggle() {
    forward.toggle()
    play(to: forward ? 1 : 0)
  }

  /// From the start again.
  func replay() {
    progress.snap(to: 0)
    for j in bars.indices { bars[j].snap(to: 0) }
    forward = true
    play(to: 1)
  }

  private func play(to target: Double) {
    let spec = self.spec
    progress.animate(to: target, spec: spec)
    let origin: MotionStagger.Origin = [.first, .center, .last][staggerFrom]
    let delays = MotionStagger(eachMs: staggerEachMs, from: origin).delaysMs(count: bars.count)
    for j in bars.indices {
      var s = spec
      s.playback.delayMs += delays[j]
      bars[j].animate(to: target, spec: s)
    }
  }

  // MARK: Frames

  func advance(dtMs: Double) -> Bool {
    let dt = dtMs * speed
    var moving = progress.advance(dtMs: dt)
    for j in bars.indices { moving = bars[j].advance(dtMs: dt) || moving }
    return moving
  }

  // MARK: Input

  /// Returns whether the hover changed what's drawn.
  func pointerMoved(to point: CGPoint?) -> Bool {
    let before = pointer.flatMap { hits(at: $0) }
    pointer = point
    return before != point.flatMap { hits(at: $0) }
  }

  /// Returns whether the press landed on the playground.
  func pointerDown(at point: CGPoint, in area: CGRect) -> Bool {
    pointer = point
    guard let hit = lastHits.last(where: { $0.rect.contains(point) }) else {
      if frames(in: area).stage.contains(point) {
        toggle()
        return true
      }
      return false
    }
    pressed = hit.id
    if case .slider = hit.kind { drag(hit, to: point) }
    if case .handle = hit.kind { drag(hit, to: point) }
    return true
  }

  func pointerDragged(to point: CGPoint) {
    pointer = point
    guard let id = pressed, let hit = lastHits.last(where: { $0.id == id }) else { return }
    drag(hit, to: point)
  }

  func pointerUp(at point: CGPoint) {
    defer { pressed = nil }
    guard let id = pressed, let hit = lastHits.last(where: { $0.id == id }) else { return }
    switch hit.kind {
    case .slider, .handle:
      // A tuned value plays at once, as DialKit's preview does.
      replay()
    case .segment(let i):
      if hit.rect.contains(point) { choose(segment: i, of: String(id.dropLast(String(i).count + 1))) }
    case .button:
      if hit.rect.contains(point) { press(id) }
    }
  }

  /// Scrolls whichever panel is under the pointer. Returns whether anything moved.
  func scroll(by dy: CGFloat, in area: CGRect) -> Bool {
    guard let p = pointer else { return false }
    let f = frames(in: area)
    if f.list.contains(p) {
      let next = max(0, min(max(0, listContent + 8 - f.list.height), listScroll + dy))
      defer { listScroll = next }
      return next != listScroll
    }
    if f.panel.contains(p) {
      let next = max(0, min(max(0, panelContent + 8 + help.footerHeight - f.panel.height), panelScroll + dy))
      defer { panelScroll = next }
      return next != panelScroll
    }
    return false
  }

  private func drag(_ hit: DialHit, to point: CGPoint) {
    switch hit.kind {
    case .slider:
      if let v = hit.sliderValue(at: point.x) { setSlider(hit.id, to: v) }
    case .handle(let which, let unit):
      var spec = self.spec
      guard case .tween(let duration, let ease) = spec.kind, var b = Self.bezier(of: ease) else { return }
      let px = Double(max(0, min(1, (point.x - unit.minX) / unit.width)))
      let py = Double(max(-1, min(2, (unit.maxY - point.y) / unit.height)))
      let rx = (px * 100).rounded() / 100, ry = (py * 100).rounded() / 100
      if which == 1 { b.0 = rx; b.1 = ry } else { b.2 = rx; b.3 = ry }
      spec.kind = .tween(durationMs: duration, ease: .cubicBezier(b.0, b.1, b.2, b.3))
      setSpec(spec)
    default:
      return
    }
  }

  /// A slider dragged or typed into.
  func setSlider(_ id: String, to v: Double) {
    var spec = self.spec
    switch id {
    case "pg.speed": speed = v; return
    case "pg.staggerEach": staggerEachMs = v; return
    case "pg.duration":
      if case .tween(_, let ease) = spec.kind { spec.kind = .tween(durationMs: v, ease: ease) }
    case "pg.visualDuration", "pg.bounce", "pg.stiffness", "pg.damping", "pg.mass":
      guard case .spring(var p) = spec.kind else { return }
      switch id {
      case "pg.visualDuration": p.visualDuration = v
      case "pg.bounce": p.bounce = v
      case "pg.stiffness": p.stiffness = v
      case "pg.damping": p.damping = v
      default: p.mass = v
      }
      spec.kind = .spring(p)
    case "pg.delay": spec.playback.delayMs = v
    case "pg.repeat": spec.playback.repeatCount = v >= 11 ? MotionPlayback.forever : Int(v)
    case "pg.repeatDelay": spec.playback.repeatDelayMs = v
    default: return
    }
    setSpec(spec)
  }

  private static let easeChoices: [MotionEase] = [.easeIn, .easeOut, .easeInOut, .linear]

  private func choose(segment i: Int, of id: String) {
    var spec = self.spec
    switch id {
    case "pg.type":
      spec.kind = Self.converted(spec.kind, to: EditorType(rawValue: i) ?? .easing)
    case "pg.easeName":
      guard case .tween(let duration, _) = spec.kind, let b = Self.bezier(of: Self.easeChoices[i]) else { return }
      spec.kind = .tween(durationMs: duration, ease: .cubicBezier(b.0, b.1, b.2, b.3))
    case "pg.repeatType":
      spec.playback.repeatType = [MotionRepeatType.loop, .reverse, .mirror][i]
    case "pg.staggerFrom":
      staggerFrom = i
      replay()
      return
    default:
      return
    }
    setSpec(spec)
    replay()
  }

  /// Shows a transition, playing it.
  func select(_ name: String) {
    selected = name
    panelScroll = 0
    status = nil
    replay()
  }

  private func press(_ id: String) {
    if id.hasPrefix("pg.preset.") {
      select(String(id.dropFirst("pg.preset.".count)))
      return
    }
    if id.hasPrefix("pg.folder.") {
      let key = String(id.dropFirst("pg.folder.".count))
      if openFolders.contains(key) { openFolders.remove(key) } else { openFolders.insert(key) }
      return
    }
    switch id {
    case "pg.replay": replay()
    case "pg.toggle": toggle()
    case "pg.newPattern":
      let used = Set(MotionLibrary.shared.names(withPrefix: Self.patternPrefix))
      var n = 1
      while used.contains("\(Self.patternPrefix)\(n)") { n += 1 }
      let name = "\(Self.patternPrefix)\(n)"
      MotionLibrary.shared.set(spec, named: name)
      selected = name
      status = "Copied \(preset.label) into a new pattern."
      replay()
    case "pg.reset":
      MotionLibrary.shared.reset(named: selected)
      if selected.hasPrefix(Self.patternPrefix) {
        selected = AppMotion.all[0].name
      }
      status = nil
      replay()
    case "pg.save":
      do {
        try MotionLibrary.shared.save(AppMotion.all)
        status = "Saved to motion-presets.json"
      } catch {
        status = "Couldn't save: \(error.localizedDescription)"
      }
    case "pg.copy":
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
      if let data = try? encoder.encode(spec), let json = String(data: data, encoding: .utf8) {
        copy?(json)
        status = "Copied \(preset.name) as JSON."
      }
    default:
      break
    }
  }

  // MARK: Spec helpers

  /// A short description for the list: "spring 305/35", "vd 0.20 b 0.20", "200 ms".
  static func summary(_ spec: MotionSpec) -> String {
    switch spec.kind {
    case .spring(let p):
      if let vd = p.visualDuration { return String(format: "%.2fs b%.2f", vd, p.bounce ?? 0) }
      return "\(Int(p.stiffness ?? 100))/\(Int(p.damping ?? 10))"
    case .tween(let d, _): return "\(Int(d)) ms"
    case .inertia: return "inertia"
    case .instant: return "instant"
    }
  }

  /// The control points of an easing a bezier can express (Motion's named curves included).
  static func bezier(of ease: MotionEase) -> (Double, Double, Double, Double)? {
    switch ease {
    case .cubicBezier(let a, let b, let c, let d): (a, b, c, d)
    case .easeIn: (0.42, 0, 1, 1)
    case .easeOut: (0, 0, 0.58, 1)
    case .easeInOut: (0.42, 0, 0.58, 1)
    case .linear: (0, 0, 1, 1)
    default: nil
    }
  }

  /// The transition as another editor type, keeping what carries over.
  private static func converted(_ kind: MotionSpec.Kind, to type: EditorType) -> MotionSpec.Kind {
    switch type {
    case .easing:
      if case .tween = kind { return kind }
      var duration = 300.0
      if case .spring(let p) = kind, let vd = p.visualDuration { duration = (vd * 1000).rounded() }
      return .tween(durationMs: duration, ease: .cubicBezier(0.25, 0.1, 0.25, 1))
    case .time:
      if case .spring(let p) = kind, p.visualDuration != nil { return kind }
      var vd = 0.3
      if case .tween(let d, _) = kind { vd = max(0.05, d / 1000) }
      return .spring(MotionSpringParameters(bounce: 0.2, visualDuration: vd))
    case .physics:
      if case .spring(let p) = kind, p.visualDuration == nil, p.stiffness != nil { return kind }
      return .spring(MotionSpringParameters(stiffness: 300, damping: 30, mass: 1))
    }
  }

  /// The spring's step response from 0 to 1, sampled across its settling time (at most 4 s).
  static func springCurve(_ p: MotionSpringParameters) -> (samples: [Double], durationMs: Double) {
    let spring = MotionSpring(p.springOptions(from: 0, to: 1, velocity: 0))
    let settle = motionGeneratorDuration(spring)
    let span = settle.isFinite ? max(100, settle) : 4000
    let n = 120
    let samples = (0...n).map { spring.next(span * Double($0) / Double(n)).value }
    return (samples, span)
  }
}
