import CoreGraphics
import Foundation
import ZeroKitMotion
import ZeroKitCore
import ZeroKitUIAdapter

/// Motion, the home of every transition the app reads by name (`AppMotion`), plus patterns of your own.
/// The component that uses the picked one plays it on the canvas.
///
/// The panel lists the tokens, then the transitions under the token each follows. The picked one opens with only its
/// type's sliders, or with the token it follows and a way to stop. With the component ⌘-clicked, only the ones it plays. Edits apply to the app at once (`MotionLibrary.shared`).
@MainActor
final class MotionView: SystemView {
  static let listing = StoryInfo(id: "motion", name: "Motion", tier: .system,
                                 description: "The few ways things move, and every transition that follows one, played on what uses it.")
  let info = MotionView.listing
  /// Saved names under this prefix are your own patterns, not tied to any code.
  nonisolated static let patternPrefix = "pattern."

  let toggles = [
    CanvasToggle(id: "inPlace", name: "In place", help: "The component that uses the picked transition, playing it.",
                 startsOn: true, hasSettings: true),
    CanvasToggle(id: "curve", name: "Curve", help: "The easing or spring curve, with handles to drag.", startsOn: true),
    CanvasToggle(id: "lanes", name: "Lanes", help: "Move, scale, fade and colour on plain shapes."),
    CanvasToggle(id: "compare", name: "Compare", help: "A second transition played at the same moment.", hasSettings: true),
    CanvasToggle(id: "stagger", name: "Stagger", help: "The same transition across a list.", hasSettings: true),
    CanvasToggle(id: "reduce", name: "Reduce motion", help: "What someone with that setting sees."),
  ]

  let canvas: CanvasStage
  let strip: ToggleStrip
  private let env: StoryEnvironment
  private let curve: CanvasItem
  private let lanes: CanvasItem
  private let compare: CanvasItem
  private let stagger: CanvasItem
  private let curvePiece: CurvePiece
  private let lanesPiece: LanesPiece
  private let comparePiece: LanesPiece
  private let staggerPiece: StaggerPiece
  /// The component playing the picked transition.
  private var inPlace: CanvasItem?
  var pieces: [CanvasItem] { (inPlace.map { [$0] } ?? []) + [curve, lanes, compare, stagger] }
  var makeStory: (String, StoryEnvironment) -> (any ComponentStory)? = { _, _ in nil }
  /// The stories that play a transition.
  var players: (String) -> [String] = { _ in [] }
  var isEditingText: Bool { false }

  /// The preset being tuned: a token, an `AppMotion` one, or a pattern.
  private(set) var selected = AppMotion.all[0].name
  /// The one picked before, which Compare starts with.
  private var previous = AppMotion.all[1].name
  private var compared: String?
  /// The component picked for a transition that several play.
  private var playerChoice: [String: String] = [:]
  private var byComponent = false
  private(set) var speed: Double = 1
  private var staggerEachMs: Double = 40
  private var staggerFrom = 0
  private var status: String?
  private var isFocused = false
  private var cameFrom: String?
  /// The curve handle being dragged.
  private var pressed: String?
  /// What's left of the run that makes the component play it, and how far into it we are.
  private var steps: [DemoStep] = []
  private var clock = 0.0
  private var forward = false

  init(env: StoryEnvironment) {
    var env = env
    env.idPrefix = "cv.motion."
    let base = env.reduceMotion
    let strip = ToggleStrip(ui: env.ui, prefix: "motion", toggles: toggles)
    env.reduceMotion = { [unowned strip] in strip.state.isOn("reduce") || base() }
    self.env = env
    self.strip = strip
    curvePiece = CurvePiece()
    lanesPiece = LanesPiece(id: "lanesPiece")
    comparePiece = LanesPiece(id: "comparePiece")
    staggerPiece = StaggerPiece()
    curve = CanvasItem(curvePiece, at: CGPoint(x: 0.24, y: 0.81))
    lanes = CanvasItem(lanesPiece, at: CGPoint(x: 0.66, y: 0.825))
    compare = CanvasItem(comparePiece, at: CGPoint(x: 0.66, y: 0.53))
    stagger = CanvasItem(staggerPiece, at: CGPoint(x: 0.24, y: 0.56))
    canvas = CanvasStage(items: [curve, lanes, compare, stagger], ui: env.ui)
    canvas.live = { [unowned self] in live }
  }

  private var live: [CanvasItem] {
    let on = strip.state.isOn
    var live: [CanvasItem] = []
    if on("inPlace"), let inPlace { live.append(inPlace) }
    if on("curve") { live.append(curve) }
    if on("lanes") { live.append(lanes) }
    if on("compare") { live.append(compare) }
    if on("stagger") { live.append(stagger) }
    return live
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

  private func preset(named name: String) -> MotionPreset? {
    if let app = AppMotion.all.first(where: { $0.name == name }) { return app }
    return MotionLibrary.shared.override(named: name).map {
      MotionPreset(name, group: "Patterns", label: Self.patternLabel(name), $0)
    }
  }

  private var preset: MotionPreset { preset(named: selected) ?? AppMotion.all[0] }
  private var spec: MotionSpec { preset.spec }

  private var token: MotionPreset? { MotionToken.followed(by: preset) }
  /// It moves as its token does, so there's nothing of its own to tune.
  private var isFollowing: Bool { token != nil && !preset.isException }

  private static func followers(of token: MotionPreset) -> [MotionPreset] {
    AppMotion.transitions.filter { $0.follows == token.name }
  }

  private func setSpec(_ spec: MotionSpec) {
    guard !isFollowing else { return }
    MotionLibrary.shared.set(spec, for: preset)
    status = nil
  }

  // MARK: In place

  /// What can play a transition, and which of its own it plays. A token is played by all that follow it.
  private func casts(of name: String) -> [(story: String, transition: String)] {
    guard let token = MotionToken.all.first(where: { $0.name == name }) else { return players(name).map { ($0, name) } }
    var casts: [(story: String, transition: String)] = []
    for follower in Self.followers(of: token) where !follower.isException {
      for story in players(follower.name) where !casts.contains(where: { $0.story == story }) { casts.append((story, follower.name)) }
    }
    return casts
  }

  private func player(of name: String) -> (story: String, transition: String)? {
    let all = casts(of: name)
    return all.first { $0.story == playerChoice[name] } ?? all.first
  }

  /// Puts the component that plays the picked transition on the canvas.
  private func bringPlayer() {
    let id = player(of: selected)?.story
    guard id != inPlace?.id else { return }
    inPlace?.story.leave()
    inPlace = id.flatMap { makeStory($0, env) }.map { story in
      story.set("behind", to: Double(StoryBackdrop.canvas.rawValue))
      // A table fills its stage from the top, so it takes the middle.
      let tables = ["docTable", "morphingTable", "scrollTable", "rowMenu"]
      return CanvasItem(story, at: CGPoint(x: 0.5, y: tables.contains(story.info.id) ? 0.5 : 0.36))
    }
    canvas.items = pieces
  }

  /// Plays the picked transition: the component is put through what makes it happen, and the plain
  /// shapes go to their other end.
  func play() {
    bringPlayer()
    clock = 0
    steps = player(of: selected).flatMap { inPlace?.story.demo($0.transition) } ?? []
    forward.toggle()
    run()
  }

  /// What Compare plays beside it: the one picked there, or its token, or the one before.
  private var comparedName: String { compared ?? (preset.isException ? token?.name : nil) ?? previous }

  private func run() {
    let reduce = env.reduceMotion()
    lanesPiece.play(preset.label, spec: reduce ? MotionSpec.instant : spec, forward: forward)
    let other = preset(named: comparedName) ?? preset
    comparePiece.play(other.label, spec: reduce ? MotionSpec.instant : other.spec, forward: forward)
    let origin: MotionStagger.Origin = [.first, .center, .last][staggerFrom]
    staggerPiece.play(reduce ? MotionSpec.instant : spec, forward: forward,
                      delays: MotionStagger(eachMs: reduce ? 0 : staggerEachMs, from: origin).delaysMs(count: StaggerPiece.count))
  }

  // MARK: Drawing

  func drawStage(_ ctx: RenderContext, _ frame: StoryFrame, _ host: StoryHost) -> [DialHit] {
    if inPlace == nil { bringPlayer() }
    curvePiece.spec = spec
    curvePiece.hasHandles = !isFollowing
    curvePiece.panel = host.panel
    curvePiece.hovered = frame.hovered
    curvePiece.pressed = pressed
    curvePiece.hits = []
    var hits = drawCanvas(ctx, frame, host, showsBackdrop: false, outlined: []) { [self] id, b in
      settingsRows(id, b)
    }
    if strip.state.isOn("curve") { hits += curvePiece.hits }
    return hits
  }

  private func settingsRows(_ id: String, _ b: DialBuilder) {
    switch id {
    case "inPlace":
      let all = casts(of: selected).map(\.story)
      if all.count > 1 {
        for story in all {
          b.listRow("mo.player.\(story)", Self.storyName(story), detail: "", selected: story == player(of: selected)?.story,
                    modified: false)
        }
      } else {
        b.note(all.first.map { "Only \(Self.storyName($0)) plays it." } ?? "Nothing plays a pattern.")
      }
    case "compare":
      let home = token ?? preset
      for other in [home] + Self.followers(of: home) where other.name != selected {
        b.listRow("mo.compare.\(other.name)", "\(other.group) · \(other.label)", detail: Self.summary(other.spec),
                  selected: other.name == comparedName, modified: false)
      }
    case "stagger":
      b.slider("mo.staggerEach", "Delay", value: staggerEachMs, range: 0...200, step: 5) { "\(Int($0)) ms" }
      b.segmented("mo.staggerFrom", "From", options: ["First", "Center", "Last"], selected: staggerFrom)
    default:
      break
    }
  }

  private static func storyName(_ id: String) -> String {
    id.prefix(1).uppercased() + id.dropFirst()
  }

  // MARK: Panel

  var panelID: String { "mo.panel" }
  var pressedControl: String? { pressed }

  /// What the list holds: every transition, or those the ⌘-clicked component plays.
  private var listed: [MotionPreset] {
    if isFocused, let story = inPlace?.story { return story.motions }
    let transitions = byComponent ? AppMotion.transitions : MotionToken.all.flatMap(Self.followers)
    return MotionToken.all + transitions + patterns
  }

  func sections(_ ctx: RenderContext, _ host: StoryHost) -> [PanelSection] {
    let listed = listed
    var sections = [PanelSection { [self] b in
      b.title(isFocused ? inPlace?.name ?? info.name : info.name,
              note: isFocused ? info.name : "\(MotionToken.all.count) tokens, \(AppMotion.transitions.count) transitions")
      var buttons: [(id: String, label: String, style: DialBuilder.ButtonStyle)] = [
        (id: "mo.replay", label: "Play", style: .plain), (id: "mo.copy", label: "Copy", style: .plain),
      ]
      if isFocused || cameFrom != nil { buttons.insert((id: "mo.back", label: "Back", style: .plain), at: 0) }
      b.buttons(buttons)
      if let status { b.note(status) }
      b.slider("mo.speed", "Speed", value: speed, range: 0.1...2, step: 0.05) { String(format: "%.2f×", $0) }
      if !isFocused { b.segmented("mo.group", "Group by", options: ["Token", "Component"], selected: byComponent ? 1 : 0) }
    }]
    sections.append(PanelSection(folder: "mo.folder.list", title: "Transitions") { [self] b in
      var groups: [(name: String, presets: [MotionPreset])] = []
      for p in listed {
        let group = byComponent || isFocused ? p.group : MotionToken.followed(by: p).map { "Like \($0.label)" } ?? p.group
        if let i = groups.firstIndex(where: { $0.name == group }) {
          groups[i].presets.append(p)
        } else {
          groups.append((group, [p]))
        }
      }
      for group in groups {
        b.caption(group.name)
        for p in group.presets {
          let label = byComponent || isFocused || p.follows == nil ? p.label : "\(p.group) · \(p.label)"
          b.listRow("mo.pick.\(p.name)", label, detail: Self.detail(p), selected: p.name == selected,
                    modified: MotionLibrary.shared.isUnsaved(p, isPattern: p.name.hasPrefix(Self.patternPrefix)))
          if p.name == selected { open(b, p) }
        }
      }
      b.space(4)
      b.buttons([(id: "mo.newPattern", label: "New pattern", style: .plain),
                 (id: "mo.delete", label: "Delete", style: selected.hasPrefix(Self.patternPrefix) ? .plain : .disabled)])
    })
    return sections
  }

  /// The picked transition's own sliders, under its row.
  private func open(_ b: DialBuilder, _ preset: MotionPreset) {
    let spec = preset.spec
    b.space(DialStyle.gap)
    if let token {
      let follows = !preset.isException
      b.segmented("mo.follow", nil, options: ["Follow \(token.label)", "Its own"], selected: follows ? 0 : 1)
      if follows {
        b.buttons([(id: "mo.token", label: "Tune \(token.label)", style: .plain)])
        b.space(DialStyle.gap)
        return
      }
    } else if MotionToken.all.contains(preset) {
      let followers = Self.followers(of: preset), own = followers.filter(\.isException).count
      b.note("Moves \(followers.count - own) \(followers.count - own == 1 ? "transition" : "transitions")" + (own > 0 ? ". \(own) more \(own == 1 ? "has its" : "have their") own." : "."))
    }
    transitionRows(b, spec)
    playbackRows(b, spec)
    b.space(DialStyle.gap)
  }

  func help(_ id: String, _ host: StoryHost) -> String? {
    if let toggle = toggles.first(where: { id == ToggleStrip.helpID($0.id) }) { return toggle.help }
    switch id {
    case "mo.group": return "Lists them under the token they follow, so ones that should feel alike sit together, or by the component they're for."
    case "mo.follow": return "Following, it moves as the token does, and tuning the token moves it. Its own starts from there."
    case "mo.token": return "Opens the token, which moves everything that follows it."
    case "mo.back": return "Back to every transition, or to the story whose link brought you here."
    case "mo.folder.list": return "The tokens, and every transition. The picked one plays, and opens with its sliders."
    default: return PanelHelp.motion(id)
    }
  }

  var stripControls: [DialControl] { strip.controls }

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
      b.easing("mo.curve", ease: { fn($0) }, bezier: bezier, cornerRadii: DialStyle.topRadii)
      b.segmented("mo.type", "Type", options: ["Easing", "Time", "Physics"], selected: type.rawValue,
                  cornerRadii: DialStyle.bottomRadii)
      b.readout("mo.ease", "Ease", bezier.map { String(format: "%.2f, %.2f, %.2f, %.2f", $0.0, $0.1, $0.2, $0.3) } ?? (ease.name ?? "custom"),
                mono: bezier != nil)
      b.segmented("mo.easeName", nil, options: ["In", "Out", "In out", "Linear"],
                  selected: Self.easeChoices.firstIndex(where: { Self.bezier(of: $0).map { $0 == (bezier ?? (-1, 0, 0, 0)) } ?? false }) ?? -1)
      b.slider("mo.duration", "Duration", value: duration, range: 0...2000, step: 10) { "\(Int($0)) ms" }
    case .spring(let p):
      let durationMs = Self.springCurve(p).durationMs
      b.segmented("mo.type", "Type", options: ["Easing", "Time", "Physics"], selected: type.rawValue)
      if type == .time {
        b.slider("mo.visualDuration", "Duration", value: p.visualDuration ?? 0.3, range: 0.05...2, step: 0.01) {
          String(format: "%.2f s", $0)
        }
        b.slider("mo.bounce", "Bounce", value: p.bounce ?? 0.25, range: 0...1, step: 0.01) { String(format: "%.2f", $0) }
      } else {
        b.slider("mo.stiffness", "Stiffness", value: p.stiffness ?? 100, range: 1...1000, step: 1) { "\(Int($0))" }
        b.slider("mo.damping", "Damping", value: p.damping ?? 10, range: 1...100, step: 0.5) { String(format: "%g", $0) }
        b.slider("mo.mass", "Mass", value: p.mass ?? 1, range: 0.1...10, step: 0.1) { String(format: "%.1f", $0) }
      }
      b.note(durationMs.isFinite ? "Settles in \(Int(durationMs)) ms" : "Never settles")
    case .inertia, .instant:
      b.segmented("mo.type", "Type", options: ["Easing", "Time", "Physics"], selected: -1)
      b.note("Inertia and instant aren't tunable here.")
    }
  }

  private func playbackRows(_ b: DialBuilder, _ spec: MotionSpec) {
    let pb = spec.playback
    b.slider("mo.delay", "Delay", value: pb.delayMs, range: 0...1000, step: 10) { "\(Int($0)) ms" }
    let repeatShown = pb.repeatCount == MotionPlayback.forever ? 11 : Double(pb.repeatCount)
    b.slider("mo.repeat", "Repeat", value: repeatShown, range: 0...11, step: 1) { $0 >= 11 ? "∞" : "\(Int($0))" }
    if pb.repeatCount > 0 {
      b.segmented("mo.repeatType", "Type", options: ["Loop", "Reverse", "Mirror"],
                  selected: [MotionRepeatType.loop, .reverse, .mirror].firstIndex(of: pb.repeatType) ?? 0)
      b.slider("mo.repeatDelay", "Repeat delay", value: pb.repeatDelayMs, range: 0...1000, step: 10) { "\(Int($0)) ms" }
    }
  }

  // MARK: Input

  func select(at point: CGPoint) -> Bool {
    guard canvas.frame.contains(point) else { return false }
    isFocused = canvas.item(at: point).map { $0 === inPlace } ?? false
    return true
  }

  private func handle(at point: CGPoint, in hits: [DialHit]) -> DialHit? {
    hits.last { if case .handle = $0.kind { $0.rect.contains(point) } else { false } }
  }

  func canvasPress(at point: CGPoint, in area: CGRect, zoom: StageZoom, hits: [DialHit]) -> Bool {
    guard !strip.covers(point) else { return false }
    // The curve on the canvas is zoomed with it; the one in the panel isn't.
    let p = zoom.content(point)
    let onCanvas = strip.state.isOn("curve") ? handle(at: p, in: curvePiece.hits) : nil
    if let hit = onCanvas ?? handle(at: point, in: hits.filter { $0.id.hasPrefix("mo.curve.") }) {
      pressed = hit.id
      drag(hit, to: onCanvas == nil ? point : p)
      return true
    }
    // A hand on the component ends the run, so the two don't fight over it.
    if let inPlace, canvas.item(at: point) === inPlace { steps = [] }
    return canvas.press(at: point)
  }

  func canvasDragged(to point: CGPoint, held: Bool, zoom: StageZoom, hits: [DialHit]) {
    guard let id = pressed else { return canvas.dragged(to: point) }
    if let hit = curvePiece.hits.last(where: { $0.id == id }) {
      drag(hit, to: zoom.content(point))
    } else if let hit = hits.last(where: { $0.id == id }) {
      drag(hit, to: point)
    }
  }

  func canvasReleased(at point: CGPoint, held: Bool) {
    guard pressed != nil else { return canvas.released() }
    pressed = nil
    // A tuned value plays at once, as DialKit's preview does.
    play()
  }

  private func drag(_ hit: DialHit, to point: CGPoint) {
    guard case .handle(let which, let unit) = hit.kind else { return }
    var spec = self.spec
    guard case .tween(let duration, let ease) = spec.kind, var b = Self.bezier(of: ease) else { return }
    let px = Double(max(0, min(1, (point.x - unit.minX) / unit.width)))
    let py = Double(max(-1, min(2, (unit.maxY - point.y) / unit.height)))
    let rx = (px * 100).rounded() / 100, ry = (py * 100).rounded() / 100
    if which == 1 { b.0 = rx; b.1 = ry } else { b.2 = rx; b.3 = ry }
    spec.kind = .tween(durationMs: duration, ease: .cubicBezier(b.0, b.1, b.2, b.3))
    setSpec(spec)
  }

  func key(_ event: KeyEvent) -> Bool {
    if canvasKey(event) { return true }
    if event.keyCode == InputMap.escapeKeyCode, isFocused {
      isFocused = false
      return true
    }
    return false
  }

  // MARK: Frames

  func advance(dtMs: Double) -> Bool {
    let timing = strip.state.advance(dtMs: dtMs)
    canvas.settle()
    let dt = dtMs * speed
    if !steps.isEmpty {
      clock += dt
      // The run changes components between frames.
      if (steps.first?.atMs ?? .infinity) <= clock { env.ui.sync() }
      while let step = steps.first, step.atMs <= clock {
        steps.removeFirst()
        step.run()
      }
    }
    let moving = canvas.advance(dtMs: dt)
    return moving || timing || !steps.isEmpty
  }

  func tokensChanged() { canvas.tokensChanged() }

  func shown() { play() }

  func leave() {
    releaseKeys()
    strip.closeSettings()
    steps = []
    inPlace?.story.leave()
    inPlace = nil
    canvas.items = pieces
    canvas.leave()
    cameFrom = nil
    isFocused = false
  }

  // MARK: Saved values

  var hasUnsaved: Bool { Tuning.current.motion != Tuning.saved.motion }
  var selection: String? { selected }
  func restore(selection: String, _ host: StoryHost) { pick(selection, host) }

  /// A link from a component: opens `name` with that component playing it.
  func show(_ name: String, from story: String, _ host: StoryHost) {
    cameFrom = story
    playerChoice[name] = story
    isFocused = false
    pick(name, host)
  }

  private func pick(_ name: String, _ host: StoryHost) {
    guard preset(named: name) != nil else { return }
    if name != selected { previous = selected }
    selected = name
    status = nil
    play()
  }

  func handle(_ event: PanelEvent, _ host: StoryHost) {
    switch event {
    case .press(let id): press(id, host)
    case .choose(let row, let i): choose(segment: i, of: row)
    case .set(let id, let value): setSlider(id, to: value)
    case .typed(let id, let value):
      setSlider(id, to: value)
      play()
    case .commit(let id):
      // A tuned value plays at once, as DialKit's preview does.
      if id != "mo.speed" { play() }
    }
  }

  /// A slider dragged or typed into.
  private func setSlider(_ id: String, to v: Double) {
    var spec = self.spec
    switch id {
    case "mo.speed": speed = v; return
    case "mo.staggerEach": staggerEachMs = v; return
    case "mo.duration":
      if case .tween(_, let ease) = spec.kind { spec.kind = .tween(durationMs: v, ease: ease) }
    case "mo.visualDuration", "mo.bounce", "mo.stiffness", "mo.damping", "mo.mass":
      guard case .spring(var p) = spec.kind else { return }
      switch id {
      case "mo.visualDuration": p.visualDuration = v
      case "mo.bounce": p.bounce = v
      case "mo.stiffness": p.stiffness = v
      case "mo.damping": p.damping = v
      default: p.mass = v
      }
      spec.kind = .spring(p)
    case "mo.delay": spec.playback.delayMs = v
    case "mo.repeat": spec.playback.repeatCount = v >= 11 ? MotionPlayback.forever : Int(v)
    case "mo.repeatDelay": spec.playback.repeatDelayMs = v
    default: return
    }
    setSpec(spec)
  }

  private static let easeChoices: [MotionEase] = [.easeIn, .easeOut, .easeInOut, .linear]

  private func choose(segment i: Int, of id: String) {
    var spec = self.spec
    switch id {
    case "mo.type":
      spec.kind = Self.converted(spec.kind, to: EditorType(rawValue: i) ?? .easing)
    case "mo.easeName":
      guard case .tween(let duration, _) = spec.kind, let b = Self.bezier(of: Self.easeChoices[i]) else { return }
      spec.kind = .tween(durationMs: duration, ease: .cubicBezier(b.0, b.1, b.2, b.3))
    case "mo.repeatType":
      spec.playback.repeatType = [MotionRepeatType.loop, .reverse, .mirror][i]
    case "mo.staggerFrom":
      staggerFrom = i
      play()
      return
    case "mo.group":
      byComponent = i == 1
      return
    case "mo.follow":
      if i == 0 { MotionLibrary.shared.reset(preset) } else { MotionLibrary.shared.set(spec, for: preset) }
      status = nil
      play()
      return
    default:
      return
    }
    setSpec(spec)
    play()
  }

  private func press(_ id: String, _ host: StoryHost) {
    func suffix(_ prefix: String) -> String? { id.hasPrefix(prefix) ? String(id.dropFirst(prefix.count)) : nil }
    if let name = suffix("mo.pick.") { return pick(name, host) }
    if let story = suffix("mo.player.") {
      playerChoice[selected] = story
      return play()
    }
    if let name = suffix("mo.compare.") {
      compared = name
      return play()
    }
    switch id {
    case "mo.replay": play()
    case "mo.token": if let token { pick(token.name, host) }
    case "mo.back":
      if isFocused {
        isFocused = false
      } else if let story = cameFrom {
        cameFrom = nil
        host.showStory(story)
      }
    case "cv.putBack": canvas.putBack()
    case "mo.newPattern":
      let used = Set(MotionLibrary.shared.names(withPrefix: Self.patternPrefix))
      var n = 1
      while used.contains("\(Self.patternPrefix)\(n)") { n += 1 }
      let name = "\(Self.patternPrefix)\(n)"
      let from = preset
      MotionLibrary.shared.set(from.spec, named: name)
      status = "Copied \(from.label) into a new pattern."
      selected = name
      play()
    case "mo.delete":
      guard selected.hasPrefix(Self.patternPrefix) else { return }
      MotionLibrary.shared.reset(named: selected)
      pick(AppMotion.all[0].name, host)
    case "mo.copy":
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
      if let data = try? encoder.encode(spec), let json = String(data: data, encoding: .utf8) {
        host.copy?(json)
        status = "Copied \(preset.name) as JSON."
      }
    default:
      break
    }
  }

  // MARK: Spec helpers

  /// For a list: the token it follows, or its own value.
  static func detail(_ preset: MotionPreset) -> String {
    preset.isException || preset.follows == nil ? summary(preset.spec) : MotionToken.followed(by: preset)?.label ?? ""
  }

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

// MARK: - The finder

extension MotionView {
  var values: [FoundValue] {
    (AppMotion.all + patterns).map {
      FoundValue(name: $0.name, label: "\($0.label) · \($0.group)", row: "mo.pick.\($0.name)", folder: "mo.folder.list")
    }
  }

  func open(value name: String, usedBy story: String?, _ host: StoryHost) {
    cameFrom = nil
    isFocused = false
    if !strip.state.isOn("inPlace") { strip.state.flip("inPlace") }
    pick(name, host)
  }
}
