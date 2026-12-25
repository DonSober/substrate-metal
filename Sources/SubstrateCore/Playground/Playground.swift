import CoreGraphics
import Foundation
import ZeroKitComponents
import ZeroKitCore
import ZeroKitMotion
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

/// The design system, one thing at a time: a sidebar of categories, a grid of what's in one, and a page for each thing with
/// nothing else on it. A token is shown by itself and in something that uses it. The inspector's bar is what changes it.
@MainActor
final class Playground: PanelPage {
  let catalog: Catalog
  let preview = Preview()
  /// Something was opened, or closed.
  var onOpen: () -> Void = {}
  /// Where the inspector is, or is going, for the page to leave it room.
  var inspector: () -> (bar: CGRect, sheet: CGRect?)? = { nil }
  /// What isn't saved, by `Change.id`.
  var changes: () -> Set<String> = { [] }

  private let env: StoryEnvironment
  /// Draws the page itself, which isn't what's being tuned.
  private let chrome: Kit
  /// Draws the primitive that's open. The inspector finds its parts in it.
  private let stageKit: Kit
  private let demo = Primitive.Demo()
  private var shelf: StoryShelf { catalog.shelf }

  private(set) var group = CatalogGroup.colors
  private var itemID: String?
  /// What's open by itself.
  var item: CatalogItem? { itemID.flatMap(catalog.item) }
  private var typed = ""
  /// What each token is shown in, if it isn't the first that uses it.
  private var chosenUser: [String: String] = [:]

  // What's on the stage, and playing.
  private var live: CatalogItem?
  private var liveFrame = CGRect.zero, glassFrame = CGRect.zero
  private var isHeld = false
  private let lanes = MotionLanes()
  private var played: MotionSpec?
  private var steps: [DemoStep] = [], clock = 0.0

  init(_ env: StoryEnvironment) {
    self.env = env
    catalog = Catalog(StoryShelf(env))
    chrome = Kit(ui: env.ui)
    stageKit = Kit(ui: env.ui)
    for kit in [chrome, stageKit] { kit.theme.isLight = true }
    env.ui.pace = { [preview] in $0.instance.hasPrefix("story.") ? preview.speed : 1 }
  }

  var elements: Kit? {
    if case .primitive? = item?.kind { return stageKit }
    return nil
  }

  // MARK: Going places

  func open(_ id: String) {
    guard id != itemID, let item = catalog.item(id) else { return }
    itemID = id
    group = item.group
    played = nil
    preview.glass.center()
    if case .glass = item.kind, preview.glass.piece == nil { preview.glass.subject = GlassBench.Piece.panel.rawValue }
    onOpen()
    env.ui.runtime.onInvalidate()
  }

  func close() {
    guard itemID != nil else { return }
    itemID = nil
    putOn(nil)
    onOpen()
    env.ui.runtime.onInvalidate()
  }

  private func show(_ group: CatalogGroup) {
    typed = ""
    self.group = group
    close()
  }

  private func step(_ by: Int) {
    guard let item else { return }
    let all = catalog.items(in: item.group), at = all.firstIndex { $0.id == item.id }.map { $0 + by }
    if let at, all.indices.contains(at) { open(all[at].id) }
  }

  // MARK: Drawing

  func draw(in ctx: RenderContext, area: CGRect) {
    let page = CGRect(x: area.minX + PlaygroundLook.sidebar, y: area.minY, width: max(0, area.width - PlaygroundLook.sidebar), height: area.height)
    // What was open may be gone: a preset deleted, or its making undone.
    if itemID != nil, item == nil { close() }
    ctx.withClip(area) {
      chrome.render(ctx) {
        chrome.draw(sidebar(area.height), in: CGRect(x: area.minX, y: area.minY, width: PlaygroundLook.sidebar, height: area.height))
        if let item { draw(ctx, item, in: page) } else { chrome.draw(grid(page.size), in: page) }
      }
    }
  }

  private func dot(_ item: CatalogItem, _ changes: Set<String>) -> [KitBox] { item.isChanged(in: changes) ? [chrome.stack(PlaygroundLook.dot)] : [] }

  private func press(_ id: String, _ label: String, _ action: @escaping () -> Void) -> AnyPart { chrome.keeper.button("pg/\(id)", label: label) { action() }.part(\.root) }

  private func sidebar(_ height: CGFloat) -> KitBox {
    let kit = chrome, changes = changes(), search = Control<String>(get: { [unowned self] in typed }, set: { [unowned self] words, _ in find(words) })
    return kit.column(PlaygroundLook.nav) {
      kit.textField("pg/find", search, label: "Find anything", placeholder: "Find anything", isSearch: true, width: PlaygroundLook.sidebar - 24, showsLabel: false)
      for (heading, groups) in [("Foundations", CatalogGroup.foundations), ("Parts", CatalogGroup.parts)] {
        kit.row(PlaygroundLook.navHeading) { kit.label(heading, PlaygroundLook.small, ink: PlaygroundLook.faint) }
        for group in groups {
          let items = catalog.items(in: group)
          kit.row(PlaygroundLook.navItem, press("group/\(group.rawValue)", group.name) { [unowned self] in show(group) }, isOn: group == self.group && typed.isEmpty) {
            kit.label(group.name)
            if items.contains(where: { $0.isChanged(in: changes) }) { kit.stack(PlaygroundLook.dot) }
            kit.spacer()
            kit.label("\(items.count)", PlaygroundLook.small, ink: PlaygroundLook.faint)
          }
        }
      }
    }
  }

  private func find(_ words: String) {
    typed = words
    if !words.isEmpty { close() }
  }

  // MARK: The grid

  private func grid(_ size: CGSize) -> KitBox {
    let kit = chrome, isFinding = !typed.trimmingCharacters(in: .whitespaces).isEmpty, changes = changes()
    let items = isFinding ? catalog.found(typed) : catalog.items(in: group)
    let headings = items.map { isFinding ? $0.group.name : $0.heading }.uniqued
    let width = size.width - PlaygroundLook.margin * 2, columns = max(2, Int((width + PlaygroundLook.gap) / (150 + PlaygroundLook.gap)))
    // Each has a scroll area of its own, so it opens at its top.
    return kit.scrollArea("pg/grid/\(isFinding ? "found" : group.rawValue)", height: size.height, width: size.width, label: isFinding ? "Found" : group.name) {
      Box(.row, [kit.column(PlaygroundLook.page) {
        kit.column(PlaygroundLook.words) {
          kit.label(isFinding ? "Found" : group.name, PlaygroundLook.title, ink: PlaygroundLook.ink, height: 28)
          kit.paragraph(isFinding ? items.isEmpty ? "Nothing has those words." : "\(items.count) with those words." : group.about, PlaygroundLook.name, ink: PlaygroundLook.quiet)
        }
        for heading in headings {
          kit.column(PlaygroundLook.section) {
            if headings.count > 1 || isFinding { kit.label(heading, PlaygroundLook.name, ink: PlaygroundLook.quiet) }
            kit.grid(PlaygroundLook.tiles, columns: columns) {
              for item in items where (isFinding ? item.group.name : item.heading) == heading { tile(item, changes) }
            }
          }
        }
      }.sized(width: .fixed(width))]).padding(leading: PlaygroundLook.margin, trailing: PlaygroundLook.margin, top: 20, bottom: 80)
    }
  }

  private func tile(_ item: CatalogItem, _ changes: Set<String>) -> KitBox {
    let kit = chrome
    return kit.column(PlaygroundLook.tile, press("tile/\(item.id)", item.name) { [unowned self] in open(item.id) }) {
      kit.stack(PlaygroundLook.picture(item.group == .icons ? 64 : 76)) { picture(item) }
      kit.column(PlaygroundLook.foot) {
        kit.row(PlaygroundLook.line1) {
          kit.label(item.name, PlaygroundLook.name, ink: PlaygroundLook.ink, width: 1).sized(width: .fill)
          dot(item, changes)
        }
        kit.label(item.detail(namesOwner: item.heading != item.owner), PlaygroundLook.small, ink: PlaygroundLook.faint, width: 1, height: 15).sized(width: .fill)
      }
    }
  }

  private func picture(_ item: CatalogItem) -> KitBox {
    chrome.box(.zero) { [unowned self] ctx, frame in
      guard ctx.scopedClipPt?.intersects(frame) ?? true else { return }
      Specimen(ctx: ctx, box: frame, isSmall: true).draw(item, preview, lanes)
    }.sized(width: .fill, height: .fill)
  }

  // MARK: One thing by itself

  private func draw(_ ctx: RenderContext, _ item: CatalogItem, in page: CGRect) {
    let kit = chrome, all = page.insetBy(dx: PlaygroundLook.margin, dy: 16)
    // The inspector's panel is beside the stage, never over it, and its bar beside the strip or the heading.
    var left = all.minX, right = all.maxX, bar = CGRect.null
    if let (now, sheet) = inspector() {
      bar = sheet.map(now.union) ?? now
      if let sheet { if sheet.midX > all.midX { right = min(right, sheet.minX - 12) } else { left = max(left, sheet.maxX + 12) } }
    }
    func beside(_ box: CGRect) -> CGRect {
      guard bar.intersects(box) else { return box }
      return bar.midX > box.midX ? CGRect(x: box.minX, y: box.minY, width: max(0, bar.minX - 16 - box.minX), height: box.height)
        : CGRect(x: bar.maxX + 16, y: box.minY, width: max(0, box.maxX - bar.maxX - 16), height: box.height)
    }
    kit.draw(heading(item), in: beside(CGRect(x: all.minX, y: all.minY, width: all.width, height: 82)))
    let chip = PlaygroundLook.chipSize, strip = CGRect(x: all.minX, y: all.maxY - chip, width: all.width, height: chip)
    drawStrip(item, in: beside(strip))
    left = kit.eased("pg/left", to: left, MotionToken.settle)
    right = kit.eased("pg/right", to: right, MotionToken.settle)
    let stage = CGRect(x: left.rounded(), y: all.minY + 98, width: max(120, (right - left).rounded()), height: max(80, strip.minY - 16 - all.minY - 98))
    drawStage(ctx, item, in: stage)
  }

  private func heading(_ item: CatalogItem) -> KitBox {
    let kit = chrome
    return kit.column(PlaygroundLook.words) {
      kit.row(PlaygroundLook.head) {
        kit.row(PlaygroundLook.turn.with { $0.leading = 4 }, press("back", "Back to \(item.group.name)") { [unowned self] in close() }) {
          kit.icon("chevron.left", size: 11)
          kit.label(item.group.name)
        }
        kit.spacer()
      }
      kit.row(PlaygroundLook.head) {
        kit.label(item.name, PlaygroundLook.title, ink: PlaygroundLook.ink, height: 28)
        kit.label(item.detail(namesOwner: true), PlaygroundLook.name, ink: PlaygroundLook.faint, height: 28)
        dot(item, changes())
        kit.spacer()
      }
      kit.label(item.about, PlaygroundLook.note, ink: PlaygroundLook.quiet, width: 1).sized(width: .fill)
    }
  }

  /// What's beside it in its category, as many as fit with it in the middle.
  private func drawStrip(_ item: CatalogItem, in box: CGRect) {
    let kit = chrome, all = catalog.items(in: item.group), size = PlaygroundLook.chipSize, step = size + 6
    guard let at = all.firstIndex(where: { $0.id == item.id }) else { return }
    let count = min(all.count, max(1, Int((box.width - 72 + 6) / step))), first = max(0, min(all.count - count, at - count / 2))
    func turn(_ by: Int, _ icon: String, _ label: String) -> KitBox {
      let isEnd = !all.indices.contains(at + by)
      return kit.row(PlaygroundLook.turn, press("turn\(by)", label) { [unowned self] in self.step(by) }) { kit.icon(icon, size: 11, ink: isEnd ? PlaygroundLook.line : nil) }
    }
    // Its picture is too small to know it by, so its name comes up over it.
    let tip = kit.keeper.tooltip("pg/chip", PopupOptions(placement: PopupPlacement(side: .top, sideOffset: 8), animation: .init(MotionToken.fade, MotionToken.exit)))
    func chip(_ other: CatalogItem) -> KitBox {
      let part = tip.part(\.trigger, other.id, .init(other.name, trigger: .init(label: other.name, onPress: { [unowned self] _ in open(other.id) })))
      return kit.stack(PlaygroundLook.chip, part, isOn: other.id == item.id) { picture(other) }
    }
    kit.draw(kit.row(PlaygroundLook.strip) {
      turn(-1, "chevron.left", "Previous")
      for other in all[first..<(first + count)] { chip(other) }
      turn(1, "chevron.right", "Next")
      kit.spacer()
    }, in: box)
    guard tip.api.popup.state.isMounted, let name = tip.api.text else { return }
    env.ui.floor("pg/chip") {
      let words = kit.row(PlaygroundLook.tip, tip.part(\.content, "")) { kit.label(name) }.fitted(to: .infinity)
      if let spot = tip.api.position(for: words.size) { kit.draw(words, in: spot.frame) }
    }
  }

  // MARK: The stage

  private func drawStage(_ ctx: RenderContext, _ item: CatalogItem, in stage: CGRect) {
    if case .glass(let id) = item.kind { return drawGlass(ctx, item, id, in: stage) }
    ctx.addRect(stage, radiusPt: 14, fill: .zero, border: Theme.ink(0.08), borderWidthPt: 1)
    let inside = stage.insetBy(dx: 1, dy: 1)
    glassFrame = .zero
    ctx.withClip(stage) {
      switch item.kind {
      case .story, .primitive:
        putOn(item)
        drawLive(ctx, in: inside)
      case .icon:
        putOn(nil)
        Specimen(ctx: ctx, box: inside, isSmall: false).draw(item, preview, lanes)
      case .glass: break
      case .color, .strength, .text, .size, .motion: drawToken(ctx, item, in: inside)
      }
    }
    if case .motion(let preset) = item.kind, played != preset.spec { play(item) }
  }

  /// A token by itself, over something that uses it.
  private func drawToken(_ ctx: RenderContext, _ item: CatalogItem, in stage: CGRect) {
    let users = catalog.users(of: item), user = users.first { $0.id == chosenUser[item.id] } ?? users.first
    let height = users.isEmpty ? stage.height : max(120, min(220, stage.height * 0.36))
    Specimen(ctx: ctx, box: CGRect(x: stage.minX, y: stage.minY, width: stage.width, height: height).insetBy(dx: 16, dy: 16), isSmall: false).draw(item, preview, lanes)
    putOn(user)
    guard let user else { return }
    let line = stage.minY + height
    ctx.addRect(CGRect(x: stage.minX, y: line, width: stage.width, height: 1), fill: Theme.ink(0.08))
    let rest = CGRect(x: stage.minX, y: line + 48, width: stage.width, height: max(0, stage.maxY - line - 48))
    ctx.withClip(rest) { drawLive(ctx, in: rest) }
    chrome.draw(userBar(item, user, users.map { ($0.id, $0.name) }, "In use"), in: CGRect(x: stage.minX + 12, y: line + 8, width: stage.width - 24, height: 32))
  }

  /// Which user is showing, and the way to it.
  private func userBar(_ item: CatalogItem, _ user: CatalogItem?, _ choices: [(id: String, name: String)], _ title: String) -> KitBox {
    let kit = chrome, isGlass = item.group == .glass
    let choice = Control<String>(get: { [unowned self] in isGlass ? preview.glass.subject : user?.id ?? "" }, set: { [unowned self] id, _ in
      if isGlass { preview.glass.subject = id } else { chosenUser[item.id] = id }
      preview.glass.center()
      played = nil
    })
    return kit.row(PlaygroundLook.inUse.with { $0.fills = true }) {
      kit.label(title, PlaygroundLook.name, ink: PlaygroundLook.quiet)
      if choices.count > 1 {
        kit.select("pg/user", choice, choices.map { SelectOption($0.id, $0.name) }, label: title, width: 190)
      } else if let user {
        kit.label(user.name, PlaygroundLook.name, ink: PlaygroundLook.ink)
      }
      if case .motion = item.kind { kit.button("pg/play", "Play", variant: .quiet) { [unowned self] in play(item) } }
      kit.spacer()
      if let user, catalog.item(user.id) != nil { kit.button("pg/user/open", "Open", variant: .quiet) { [unowned self] in open(user.id) } }
    }
  }

  /// Glass over its backdrop, with nothing else on it: what's shown is chosen above.
  private func drawGlass(_ ctx: RenderContext, _ item: CatalogItem, _ id: String, in box: CGRect) {
    let stage = CGRect(x: box.minX, y: box.minY + 42, width: box.width, height: max(0, box.height - 42))
    let bench = preview.glass, users = catalog.users(of: item), user = users.first { $0.id == bench.subject }
    // What wore it may wear another now.
    if user == nil, bench.piece == nil { bench.subject = GlassBench.Piece.panel.rawValue }
    glassFrame = stage
    ctx.withClip(stage) { ctx.withAccessibilityOverrides(increaseContrast: ctx.increaseContrast, reduceTransparency: bench.isSolid || ctx.reduceTransparency) {
      bench.drawBackdrop(ctx, in: stage)
      putOn(user, onGlass: true)
      if let piece = bench.piece, let preset = GlassPresetLibrary.shared.preset(id) {
        bench.drawPiece(ctx, piece, preset, in: stage)
      } else {
        drawLive(ctx, in: bench.stage(in: stage))
      }
    } }
    let choices = GlassBench.Piece.allCases.map { ($0.rawValue, $0.name) } + users.map { ($0.id, $0.name) }
    chrome.draw(userBar(item, user, choices, "Show"), in: CGRect(x: box.minX, y: box.minY, width: box.width, height: 32))
  }

  /// Changes what's working on the stage.
  private func putOn(_ item: CatalogItem?, onGlass: Bool = false) {
    guard item?.id != live?.id else { return }
    leaveStage()
    live = item
    guard case .story(let story)? = item?.kind, story.controls.contains(where: { $0.key == "behind" }) else { return }
    story.set("behind", to: Double((onGlass ? StoryBackdrop.canvas : .invoices).rawValue))
  }

  private func leaveStage() {
    steps = []
    isHeld = false
    liveFrame = .zero
    liveStory?.leave()
  }

  private var liveStory: (any ComponentStory)? {
    if case .story(let story)? = live?.kind { return story }
    return nil
  }

  private func drawLive(_ ctx: RenderContext, in stage: CGRect) {
    liveFrame = stage
    switch live?.kind {
    case .story(let story):
      // One that hangs from the top or stands at the foot of a tall stage is moved into this one.
      var spot = stage
      if let bounds = story.contentBounds(in: stage) {
        spot = stage.offsetBy(dx: 0, dy: max(0, stage.minY + 16 - bounds.minY) - max(0, bounds.maxY - stage.maxY + 16))
      }
      story.draw(in: ctx, stage: spot, pointer: pointer(in: stage))
    case .primitive(let primitive):
      stageKit.render(ctx) {
        let box = primitive.make(stageKit, demo), size = box.size
        stageKit.draw(box, in: CGRect(x: (stage.midX - size.width / 2).rounded(), y: (stage.midY - size.height / 2).rounded(), width: size.width, height: size.height))
      }
    default: break
    }
  }

  // MARK: Playing

  private func play(_ item: CatalogItem) {
    guard case .motion(let preset) = item.kind else { return }
    played = preset.spec
    clock = 0
    steps = shelf.players(of: preset).first { $0.story === liveStory }.map { $0.story.demo($0.transition) } ?? []
    lanes.play(env.reduceMotion() ? .instant : preset.spec)
    env.ui.runtime.onInvalidate()
  }

  func advance(dtMs: Double) -> Bool {
    let dt = dtMs * preview.speed
    if !steps.isEmpty {
      clock += dt
      // What it does changes parts between frames.
      if steps[0].atMs <= clock { env.ui.sync() }
      while let step = steps.first, step.atMs <= clock {
        steps.removeFirst()
        step.run()
      }
    }
    let isPlaying = lanes.advance(dtMs: dt), isMoving = liveStory?.advance(dtMs: dt) == true
    return isPlaying || isMoving || !steps.isEmpty
  }

  func tokensChanged() { shelf.tokensChanged() }
  func leave() { putOn(nil) }

  // MARK: Input

  private var at: CGPoint?
  private func pointer(in stage: CGRect) -> CGPoint? { at.flatMap { stage.contains($0) ? $0 : nil } }

  func pointerMoved(to point: CGPoint?) -> Bool {
    guard at != point else { return false }
    at = point
    liveStory?.pointerMoved(to: pointer(in: liveFrame))
    return liveStory != nil
  }

  func pressBeforeParts(at point: CGPoint, modifiers: KeyModifiers) -> Bool {
    modifiers.contains(.option) && glassFrame.contains(point) && preview.glass.press(at: point, in: glassFrame, isOption: true)
  }

  func press(at point: CGPoint) -> Bool {
    at = point
    if glassFrame.contains(point), preview.glass.press(at: point, in: glassFrame, isOption: false) { return true }
    if let story = liveStory, liveFrame.contains(point) {
      isHeld = true
      story.press(at: point)
    }
    return true
  }

  func drag(to point: CGPoint) -> Bool {
    at = point
    if preview.glass.drag(to: point, in: glassFrame) { return true }
    if isHeld { liveStory?.dragged(to: point) }
    return isHeld
  }

  func release(at point: CGPoint) -> Bool {
    if preview.glass.release() { return true }
    if isHeld { liveStory?.released() }
    defer { isHeld = false }
    return isHeld
  }

  func cursor(at point: CGPoint) -> TimelineCursor? {
    if glassFrame.contains(point), let hand = preview.glass.cursor(at: point, in: glassFrame) { return hand }
    return liveStory?.cursor(at: isHeld || liveFrame.contains(point) ? point : nil)
  }

  func scroll(by dy: CGFloat, wheel: Bool, momentum: Bool) -> Bool { pointer(in: liveFrame) != nil && liveStory?.scroll(by: dy) == true }

  func swipe(_ swipe: PanelSwipe) -> Bool {
    let onTimeline = swipe.zone == Heatmap.timelineZoneID
    guard onTimeline || swipe.zone == Heatmap.zoneID, !swipe.isMomentum else { return false }
    return liveStory?.swipe(dx: swipe.dx, onTimeline: onTimeline, began: swipe.began, ended: swipe.ended, cancelled: swipe.cancelled) == true
  }

  func key(_ event: KeyEvent) -> Bool {
    guard let item else {
      guard event.keyCode == InputMap.escapeKeyCode, !typed.isEmpty else { return false }
      typed = ""
      return true
    }
    if liveStory?.key(event) == true { return true }
    guard event.modifiers.isDisjoint(with: [.command, .option, .control]) else { return false }
    switch event.keyCode {
    case InputMap.escapeKeyCode: close()
    case 123: step(-1)
    case 124: step(1)
    default:
      guard event.charactersIgnoringModifiers == " ", case .motion = item.kind else { return false }
      play(item)
    }
    return true
  }
}
