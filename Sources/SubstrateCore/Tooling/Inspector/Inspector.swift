import CoreGraphics
import Foundation
import ZeroKitComponents
import ZeroKitCore
import ZeroKitMotion
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

/// What a change to anything on screen is made with, over the app itself: a small circle in a corner that opens into a bar of
/// sections, whose panel edits what's picked on the page. Nothing on the page needs code for it. A kit's element says all there
/// is to say with its `Style`, and a screen the app draws by hand has a story that does (`Page.regions`).
@MainActor
final class Inspector {
  /// What the page lends it.
  struct Host {
    /// The kit that draws the open page, if one does.
    var elements: () -> Kit?
    /// The pieces of the screens the app draws by hand, the outermost first.
    var regions: () -> [PageRegion]
    var story: (String) -> (any ComponentStory)?
    /// Keeps the app's own controls in a state.
    var states: ControlStates
    /// What each token is called in the list of changes.
    var names: () -> [String: String]
    var copy: (String) -> Void
    /// The playground is open, which has one thing on its stage at a time and no need to pick it.
    var isPlayground: () -> Bool
    /// What's on that stage.
    var item: () -> CatalogItem?
    var preview: () -> Preview
    /// Opens a `CatalogItem` in the playground, by its id.
    var open: (String) -> Void
  }

  enum Corner: String, CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight
    var isLeft: Bool { self == .topLeft || self == .bottomLeft }
    var isTop: Bool { self == .topLeft || self == .topRight }
  }

  /// Off, it isn't there at all.
  var isEnabled = false
  var corner = Corner.bottomRight
  /// It was put in another corner.
  var onMove: (Corner) -> Void = { _ in }
  private(set) var isOpen = false
  var reduceMotion = false

  let host: Host
  let help = DialHelp()
  private let ui: ZeroKitRenderer
  private let keeper: ControlKeeper
  private let panel: PanelControls
  private let entry: DialEntry
  private let history: TuningHistory

  // What's picked, and what's open.
  private var picked: InspectorTarget?
  /// The one thing on the playground's stage, or what's picked on any other page.
  var target: InspectorTarget? { host.isPlayground() ? host.item().map { InspectorTarget(kind: .item($0)) } : picked }
  /// What was on the playground's stage in the last frame.
  private var shownItem: String?
  /// Closed while something was on the stage: what's opened after that doesn't open it.
  private var staysClosed = false
  private var section: InspectorSection?
  /// The one whose panel shows, kept while that closes.
  private var shown = InspectorSection.layout
  private var isPicking = false
  private var openGroups: [String: String] = [:]
  /// How many padding sliders each style shows, if more than it needs.
  var paddingChoice: [String: Int] = [:]
  /// The picker's own numbers, by what they were set on.
  var colorMemory: [String: InspectorForm.Color] = [:]
  var styleState: Style.States? = nil
  var tunedPhase: PartPhase?
  var storyState: String?
  private var transition: String?
  private var status: String?
  /// What's kept in a state for the panel, as asked for last frame and this one.
  private var heldParts: (PartRef, PartPhase)?
  private var heldStyle: (id: String, sources: [ControlStates])?
  private var wantsPart: (PartRef, PartPhase)?
  private var wantsStyle: (String, PartPhase)?

  // Motion.
  private var opening = MotionValue(0)
  private var barLength = MotionValue(0)
  private var panelIn = MotionValue(0)
  private var panelHeight = MotionValue(0)
  private var dragX = MotionValue(0), dragY = MotionValue(0)

  // Input.
  private var pointer: CGPoint?
  private var press: (at: CGPoint, isMoving: Bool)?
  private var handle: String?
  /// It took the press that's down, so its drag and release aren't the page's.
  private(set) var isPressed = false
  private var isSliding = false
  private var hits: [DialHit] = []
  private var form: InspectorForm?
  private let words = InspectorForm.Words()
  private var viewport = CGSize.zero

  // What it types in, for a glass preset.
  /// The preset whose name the field has.
  var renamed = ""
  private var typesIn: String?
  private(set) lazy var copyField = field("copy", "Text behind the glass", Control(
    get: { [unowned self] in host.preview().glass.backdrop.text.text }, set: { [unowned self] text, _ in host.preview().glass.backdrop.text.setText(text) }))
  private(set) lazy var nameField = field("name", "Preset name", Control(
    get: { [unowned self] in GlassPresetLibrary.shared.preset(renamed)?.name ?? "" }, set: { [unowned self] name, _ in GlassPresetLibrary.shared.rename(renamed, to: name) }))

  private func field(_ key: String, _ label: String, _ text: Control<String>) -> FieldControl {
    FieldControl(ui: ui, id: "in.field.\(key)", label: label, placeholder: label, text: text, isFocused: { [unowned self] in typesIn == key },
                 focusChanged: { [unowned self] in if $0 { typesIn = key } else if typesIn == key { typesIn = nil } })
  }

  // What there is to save.
  private var changes: [Change] = []
  /// What isn't saved, by `Change.id`.
  private(set) var changed: Set<String> = []
  private var changedAt: [Int] = []

  init(ui: ZeroKitRenderer, history: TuningHistory, host: Host) {
    (self.ui, self.history, self.host) = (ui, history, host)
    keeper = ControlKeeper(ui)
    panel = PanelControls(ui: ui)
    entry = DialEntry(ui: ui, id: "in.value")
    panel.send = { [weak self] in self?.handle($0) }
    entry.left = { [weak self] in self?.finishEntry() }
    ui.runtime.layers.persistent += [PartRef("in.bar", "root"), PartRef("in.sheet", "root")]
  }

  private var isShown: Bool { isEnabled }

  // MARK: Opening and closing

  func open(_ section: InspectorSection? = nil) {
    isOpen = true
    staysClosed = false
    isPicking = target == nil && !host.isPlayground()
    move(&opening, to: 1, MotionToken.morph)
    if let section { show(section) } else if host.isPlayground() { show(sections.first) }
  }

  /// Something else is on the playground's stage. The bar opens for it at the first thing it has, or stays at the same one.
  func itemChanged() {
    let item = host.isPlayground() ? host.item() : nil
    guard item?.id != shownItem else { return }
    let isFirst = shownItem == nil
    shownItem = item?.id
    if entry.isEditing { finishEntry() }
    (styleState, tunedPhase, storyState, status) = (nil, nil, nil, nil)
    guard host.isPlayground() else { return }
    guard item != nil else { return show(nil) }
    guard isOpen else { return staysClosed ? () : open() }
    let sections = sections
    if isFirst || section.map(sections.contains) == false { show(sections.first) } else if section != nil { panel.scroll("in.panel.\(shown)", to: 0) }
  }

  func close() {
    finishEntry()
    help.setHeld(false)
    show(nil)
    isOpen = false
    isPicking = false
    picked = nil
    staysClosed = host.isPlayground() && host.item() != nil
    move(&opening, to: 0, MotionToken.morph)
  }

  private func show(_ section: InspectorSection?) {
    if entry.isEditing { finishEntry() }
    let wasOpen = self.section != nil
    self.section = section
    status = nil
    if let section {
      if section != shown || !wasOpen { panel.scroll("in.panel.\(section)", to: 0) }
      shown = section
    }
    guard wasOpen != (section != nil) else { return }
    move(&panelIn, to: section == nil ? 0 : 1, section == nil ? MotionToken.exit : MotionToken.enter)
  }

  private func move(_ value: inout MotionValue, to end: Double, _ token: MotionPreset) {
    if reduceMotion { value.snap(to: end) } else { value.animate(to: end, spec: token.spec, holdsFirstFrame: false) }
    ui.runtime.onInvalidate()
  }

  // MARK: Picking

  private func pick(_ target: InspectorTarget?) {
    if entry.isEditing { finishEntry() }
    if target?.id != picked?.id {
      (styleState, tunedPhase, storyState) = (nil, nil, nil)
      if case .element? = target?.kind {} else { transition = nil }
    }
    picked = target
    if target != nil, section == nil { show(shown == .changes ? .layout : shown) }
  }

  /// One of a component's parts, in the same place on the page.
  func pick(part story: any ComponentStory) {
    if host.isPlayground() { return host.open("components/\(story.info.id)") }
    guard case .story(let region, _)? = target?.kind else { return }
    pick(InspectorTarget(kind: .story(region, story)))
  }

  /// What a press at `point` picks: the innermost thing with a style of its own. `isExact`: the innermost thing.
  private func target(at point: CGPoint, isExact: Bool) -> InspectorTarget? {
    let regions = host.regions().filter { $0.frame.contains(point) && $0.clip?.contains(point) != false }
    let top = regions.map(\.floor).max()
    if let path = host.elements()?.tree?.path(at: point), let last = path.last, last.floor >= top ?? 0 {
      let end = isExact ? path.count - 1 : path.lastIndex { $0.namedStyle != nil || $0.button != nil } ?? path.count - 1
      return InspectorTarget(kind: .element(path[end], path: Array(path[...end])))
    }
    return regions.last { $0.floor == top }.flatMap { region in host.story(region.component).map { InspectorTarget(kind: .story(region, $0)) } }
  }

  /// Finds what's picked in this frame. Nil: it isn't on screen.
  private func found(_ target: InspectorTarget) -> InspectorTarget? {
    switch target.kind {
    case .element(let node, _):
      guard let path = host.elements()?.tree?.path(to: node.id), let now = path.last else { return nil }
      return InspectorTarget(kind: .element(now, path: path))
    case .story(let region, let story):
      return host.regions().first { $0.id == region.id }.map { InspectorTarget(kind: .story($0, story)) }
    case .item: return target
    }
  }

  /// Another page is opening.
  func leavePage() {
    if entry.isEditing { finishEntry() }
    pick(nil)
    if host.isPlayground() { show(nil) }
    shownItem = nil
    isPicking = isOpen
  }

  // MARK: States held for the panel

  func hold(_ phase: PartPhase, on part: PartRef) { wantsPart = (part, phase) }
  func hold(_ phase: PartPhase, _ style: StateStyle) { wantsStyle = (style.id, phase) }

  private func settleHeld() {
    if let old = heldParts?.0, old != wantsPart?.0 { ui.hold(nil, on: old) }
    if let (part, phase) = wantsPart { ui.hold(phase, on: part) }
    heldParts = wantsPart
    // On the playground's stage a component has controls of its own.
    let sources = host.isPlayground() ? target?.story?.stateSources ?? [] : [host.states]
    if let old = heldStyle, old.id != wantsStyle?.0 || !old.sources.elementsEqual(sources, by: ===) { old.sources.forEach { $0.held[old.id] = nil } }
    if let (style, phase) = wantsStyle {
      for source in sources where source.held[style] != phase {
        source.held[style] = phase
        ui.runtime.onInvalidate()
      }
    }
    heldStyle = wantsStyle.map { ($0.0, sources) }
  }

  // MARK: Where it is

  private static let inset: CGFloat = 16, height: CGFloat = 40, button: CGFloat = 30, padding: CGFloat = 5, gap: CGFloat = 2, line: CGFloat = 11
  private static let panelGap: CGFloat = 8, panelMost: CGFloat = 440

  /// Those there are for what's picked.
  private var sections: [InspectorSection] {
    guard host.isPlayground() else { return [.layout, .shape, .color, .text, .states, .motion] }
    return host.item().map(sections) ?? []
  }

  /// Where the bar and an open panel are going, for the playground to leave them room.
  var room: (bar: CGRect, sheet: CGRect?)? {
    guard isEnabled else { return nil }
    let width = isOpen ? barWidth : Self.height, left = corner.isLeft ? Self.inset : viewport.width - Self.inset - width
    let bar = CGRect(x: left, y: corner.isTop ? Self.inset : viewport.height - Self.inset - Self.height, width: width, height: Self.height)
    let wide = DialStyle.panelWidth
    return (bar, section == nil ? nil : CGRect(x: corner.isLeft ? Self.inset : viewport.width - Self.inset - wide, y: 0, width: wide, height: viewport.height))
  }

  private enum Item: Equatable { case pick, section(InspectorSection), line, close }
  /// The button that closes it is where the circle was.
  private var items: [Item] {
    let sections = sections.map(Item.section), pick: [Item] = host.isPlayground() ? [] : [.pick, .line]
    let items: [Item] = pick + sections + (sections.isEmpty ? [] : [.line]) + [.section(.changes)]
    return corner.isLeft ? [.close] + items : items + [.close]
  }

  private var barWidth: CGFloat {
    items.reduce(Self.padding * 2 - Self.gap) { $0 + ($1 == .line ? Self.line : Self.button) + Self.gap }
  }

  /// The circle, or the bar it has opened into, in a corner.
  private func bar(in corner: Corner) -> CGRect {
    let open = CGFloat(max(0, opening.value)), width = Self.height + (CGFloat(barLength.value) - Self.height) * open
    return CGRect(x: corner.isLeft ? Self.inset : viewport.width - Self.inset - width, y: corner.isTop ? Self.inset : viewport.height - Self.inset - Self.height,
                  width: width, height: Self.height)
  }

  private var bar: CGRect { bar(in: corner).offsetBy(dx: dragX.value, dy: dragY.value) }

  private var sheet: CGRect {
    let bar = bar, height = CGFloat(panelHeight.value), width = DialStyle.panelWidth
    let x = max(8, min(viewport.width - width - 8, corner.isLeft ? bar.minX : bar.maxX - width))
    return CGRect(x: x, y: corner.isTop ? bar.maxY + Self.panelGap : bar.minY - Self.panelGap - height, width: width, height: height)
  }

  /// Whether a point is on it, and so not on the page.
  func covers(_ point: CGPoint) -> Bool {
    guard isShown else { return false }
    return bar.contains(point) || section != nil && sheet.contains(point)
  }

  // MARK: Drawing

  func draw(_ ctx: RenderContext, viewport: CGSize) {
    self.viewport = viewport
    // It only listens to what's drawn while it's open.
    if let kit = host.elements(), (kit.tree != nil) != (isShown && isOpen) {
      kit.tree = isShown && isOpen ? ElementTree() : nil
      ui.runtime.onInvalidate()
    }
    (wantsPart, wantsStyle) = (nil, nil)
    defer { settleHeld() }
    guard isShown else { return }
    findChanges()
    itemChanged()
    if let picked { self.picked = found(picked) ?? picked }
    // It grows and shrinks with what it holds.
    if barLength.target != barWidth { if opening.value < 0.5 { barLength.snap(to: barWidth) } else { move(&barLength, to: barWidth, MotionToken.morph) } }
    ui.floor("in.marks", isTopmost: true) { drawMarks(ctx) }
    ui.floor("in.floor", isTopmost: true) {
      ctx.withAppearance(isLight: false) {
        DialStyle.wearing(.dark) {
          if panelIn.value > 0.001 { ctx.withOpacity(Float(min(1, panelIn.value))) { drawSheet(ctx) } } else { hits = [] }
          drawBar(ctx)
        }
      }
    }
  }

  private static let mark = DisplayColor.srgb(0x26 / 255.0, 0x7a / 255.0, 1)

  /// An outline round what's picked, with its name and size, and a fainter one round what a press would pick.
  private func drawMarks(_ ctx: RenderContext) {
    guard isOpen else { return }
    if isPicking, let pointer, !covers(pointer), press == nil, let over = target(at: pointer, isExact: false), over.id != picked?.id {
      drawMark(ctx, over, isPicked: false)
    }
    if let target = picked, found(target) != nil { drawMark(ctx, target, isPicked: true) }
  }

  private func drawMark(_ ctx: RenderContext, _ target: InspectorTarget, isPicked: Bool) {
    let all = CGRect(origin: .zero, size: viewport), clip = target.clip.map { $0.insetBy(dx: -2, dy: -2).intersection(all) } ?? all
    let frame = target.frame.insetBy(dx: -1, dy: -1)
    guard frame.intersects(clip) else { return }
    ctx.addRect(frame, radiusPt: 2, fill: isPicked ? .zero : SIMD4(Self.mark.x, Self.mark.y, Self.mark.z, 0.06), border: Self.mark, borderWidthPt: isPicked ? 1.5 : 1,
                opacity: isPicked ? 1 : 0.7, clipPt: clip)
    let seen = frame.intersection(clip)
    func tag(_ words: String, atEnd: Bool) {
      let width = ctx.atlas.measureWidth(text: words, role: .systemMedium, sizePt: 11) + 10, height: CGFloat = 18
      let x = max(2, min(viewport.width - width - 2, atEnd ? seen.maxX - width : seen.minX))
      // Outside it, or inside where the window ends.
      let y = atEnd ? (seen.maxY + height + 3 > viewport.height ? seen.maxY - height - 3 : seen.maxY + 3) : (seen.minY - height - 3 < 0 ? seen.minY + 3 : seen.minY - height - 3)
      let box = CGRect(x: x.rounded(), y: y.rounded(), width: width, height: height)
      ctx.addRect(box, radiusPt: 5, fill: Self.mark)
      _ = ctx.drawText(words, xPt: Float(box.minX + 5), yPt: DialStyle.top(centringCapsOn: box.midY, size: 11, scale: CGFloat(ctx.scale)), role: .systemMedium, sizePt: 11,
                       color: SIMD4(1, 1, 1, 1))
    }
    tag(target.name, atEnd: false)
    if isPicked { tag("\(Self.points(target.frame.width)) × \(Self.points(target.frame.height))", atEnd: true) }
  }

  private static func points(_ v: CGFloat) -> String { String(format: "%g", (Double(v) * 10).rounded() / 10) }

  private func drawBar(_ ctx: RenderContext) {
    let bar = bar, open = Float(max(0, min(1, opening.value))), root = keeper.toolbar("in.bar", label: "Inspector"), tip = tip
    ui.part(root.part(\.root), frame: bar) { _ in
      let radius = Float(bar.height / 2)
      ctx.addSoftShadow(bar, radiusPt: radius, sigmaPt: 6 + 5 * open, offsetYPt: 4, color: SIMD4(0, 0, 0, 0.22))
      ctx.addRect(bar, radiusPt: radius, fill: DialStyle.glass, border: DialStyle.border, borderWidthPt: 1)
      if open < 0.5 {
        trigger(ctx, tip, "open", isOpen ? "" : "Inspect", "Opens the inspector. Drag it to any corner.", bar, symbol: "slider.horizontal.3", opacity: 1 - open * 2,
                hasDot: !changes.isEmpty) { [weak self] in self?.open() }
      } else {
        // They come out of the corner with the bar.
        ctx.withClip(bar) { ctx.withOpacity(open * 2 - 1) { drawItems(ctx, tip, from: corner.isLeft ? bar.minX : bar.maxX - barWidth, bar) } }
      }
    }
    drawTip(ctx, tip)
  }

  private func drawItems(_ ctx: RenderContext, _ tip: ControlKeeper.TooltipInstance, from left: CGFloat, _ bar: CGRect) {
    var x = left + Self.padding
    for item in items {
      let width = item == .line ? Self.line : Self.button
      let frame = CGRect(x: x, y: bar.minY + Self.padding, width: width, height: Self.button)
      x += width + Self.gap
      switch item {
      case .line: ctx.addRect(CGRect(x: frame.midX.rounded(), y: bar.midY - 9, width: 1, height: 18), fill: DialStyle.border)
      case .pick:
        trigger(ctx, tip, "pick", "Pick", "While it's lit, a press on the page picks what's there. ⌘ picks the innermost thing. Escape ends it.", frame, symbol: "cursorarrow.rays",
                isOn: isPicking) { [weak self] in self?.isPicking.toggle() }
      case .section(let section):
        trigger(ctx, tip, section.rawValue, section.title, section.help, frame, symbol: section.symbol, isOn: self.section == section, hasDot: section == .changes && !changes.isEmpty) {
          [weak self] in self?.show(self?.section == section ? nil : section)
        }
      case .close: trigger(ctx, tip, "close", "Close", "Back to the circle. What you've changed stays.", frame, symbol: "xmark") { [weak self] in self?.close() }
      }
    }
  }

  // MARK: Its buttons, and their names

  private var tip: ControlKeeper.TooltipInstance {
    keeper.tooltip("in.tip", PopupOptions(placement: PopupPlacement(side: corner.isTop ? .bottom : .top, sideOffset: 10), animation: .init(MotionToken.fade, MotionToken.exit)))
  }

  private func trigger(_ ctx: RenderContext, _ tip: ControlKeeper.TooltipInstance, _ key: String, _ name: String, _ help: String, _ frame: CGRect, symbol: String, isOn: Bool = false,
                       opacity: Float = 1, hasDot: Bool = false, _ press: @escaping () -> Void) {
    // Held, H has it say what it does.
    let words = self.help.isHeld ? help : name
    ui.part(tip.part(\.trigger, key, .init(words, trigger: .init(label: name, onPress: { _ in press() }))), frame: frame) { look in
      let radius = Float(min(frame.width, frame.height) / 2)
      if isOn || look.isHovered || look.isPressed {
        ctx.addRect(frame, radiusPt: radius, fill: isOn ? DialStyle.chosen : look.isPressed ? DialStyle.surfaceActive : DialStyle.surfaceHover, opacity: opacity)
      }
      if look.showsFocus { ctx.addRect(frame, radiusPt: radius, fill: .zero, border: DialStyle.focus, borderWidthPt: 2) }
      _ = ctx.drawSymbol(symbol, centerXPt: Float(frame.midX), centerYPt: Float(frame.midY), pointSize: 13, role: .medium, color: isOn ? DialStyle.textPrimary : DialStyle.textLabel,
                         opacity: opacity)
      if hasDot { ctx.addDot(CGPoint(x: frame.midX + 9, y: frame.midY - 9), radiusPt: 3, color: DialStyle.focus, opacity: opacity) }
    }
  }

  private func drawTip(_ ctx: RenderContext, _ tip: ControlKeeper.TooltipInstance) {
    guard press?.isMoving != true, tip.api.popup.state.isMounted, let words = tip.api.text, !words.isEmpty else { return }
    let text = ctx.atlas.layout(Paragraph(words, role: .systemMedium, sizePt: 12, wrap: .pretty, lineHeightPt: 16), widthPt: 230)
    let size = CGSize(width: (text.size.width + 18).rounded(.up), height: text.size.height + 12)
    guard let spot = tip.api.position(for: size) else { return }
    ui.floor("in.tip", isTopmost: true) {
      ui.part(tip.part(\.content, ""), frame: spot.frame) { look in
        ctx.addSoftShadow(spot.frame, radiusPt: 8, sigmaPt: 7, offsetYPt: 4, color: SIMD4(0, 0, 0, 0.2))
        ctx.addRect(spot.frame, radiusPt: 8, fill: DialStyle.glass, border: DialStyle.border, borderWidthPt: 1)
        ctx.drawParagraph(text, xPt: Float(spot.frame.minX + 9), yPt: Float(spot.frame.minY + 6), color: DialStyle.textPrimary)
      }
    }
  }

  // MARK: The panel

  private func drawSheet(_ ctx: RenderContext) {
    let id = "in.panel.\(shown)", known = panel.contentHeight(id)
    let room = (corner.isTop ? viewport.height - bar.maxY : bar.minY) - Self.panelGap - Self.inset
    let wanted = Double(max(80, min(room, Self.panelMost, known + 2 + help.footerHeight)))
    if panelHeight.target != wanted {
      // Its height isn't known until it has been drawn once.
      if panelIn.value < 0.2 || known == 0 { panelHeight.snap(to: wanted) } else { move(&panelHeight, to: wanted, MotionToken.settle) }
    }
    // It comes up out of the bar.
    let sheet = sheet.offsetBy(dx: 0, dy: (1 - panelIn.value) * (corner.isTop ? -8 : 8))
    let hovered = pointer.flatMap { p in hits.last { $0.rect.contains(p) }?.id }
    entry.beginFrame()
    defer { entry.endFrame() }
    entry.pointer = pointer
    let root = keeper.toolbar("in.sheet", axis: .vertical, label: shown.title)
    ui.part(root.part(\.root), frame: sheet) { _ in
      ctx.addSoftShadow(sheet, radiusPt: DialStyle.panelRadius, sigmaPt: 14, offsetYPt: 8, color: SIMD4(0, 0, 0, 0.3))
      ctx.addRect(sheet, radiusPt: DialStyle.panelRadius, fill: DialStyle.glass, border: DialStyle.border, borderWidthPt: 1)
      let clip = help.content(of: sheet)
      var controls: [DialControl] = []
      panel.scroll(ctx, id, box: clip) { [self] offset in
        let b = DialBuilder(ctx: ctx, x: sheet.minX + DialStyle.insetX, width: sheet.width - DialStyle.insetX * 2, top: sheet.minY + 4 - offset, clip: clip, hovered: hovered,
                            panel: panel, pressed: handle, entry: entry) { [words] in words.help[$0] }
        let start = b.y, form = InspectorForm(words, unsaved: changed, restore: { [weak self] in self?.restore($0) }, b)
        ctx.withClip(clip) {
          draw(shown, form)
          b.space(4)
        }
        self.form = form
        hits = b.hits
        controls = b.controls
        return b.y - start + 6
      }
      help.draw(ctx, ui, panel: sheet, controls: controls, pointer: pointer, pressed: handle != nil || panel.isDragging)
    }
  }

  private func draw(_ section: InspectorSection, _ form: InspectorForm) {
    let b = form.b
    b.title(section.title, note: section == .changes ? changes.isEmpty ? "Nothing unsaved" : "\(changes.count) unsaved" : target?.name)
    if let status { b.note(status) }
    switch section {
    case .changes: changeRows(form)
    case .motion where target?.isTransition != true: motionRows(form)
    default:
      guard let target else { return b.note("Press something on the page to pick it.") }
      switch target.kind {
      case .story(_, let story):
        rows(form, section, story)
        if section == .layout {
          form.buttons([("isolate", "Open in the playground", "Shows it by itself, with everything it's made of.", .plain, { [weak self] in self?.host.open("components/\(story.info.id)") })])
        }
      case .item(let item): rows(form, section, item)
      case .element(let node, let path): rows(form, section, node, path)
      }
    }
    if section != .changes, form.isUnsaved(form.covered) {
      let ids = form.covered
      form.buttons([("reset.\(section)", "Reset \(section.title.lowercased())", "Puts everything here back to what's saved.", .plain, { [weak self] in self?.restore(ids) })])
    }
  }

  private func rows(_ form: InspectorForm, _ section: InspectorSection, _ node: ElementTree.Node, _ path: [ElementTree.Node]) {
    if let edit = Editing(node) {
      switch section {
      case .layout: layoutRows(form, edit)
      case .shape: shapeRows(form, edit)
      case .color: colorRows(form, edit)
      case .text: textRows(form, edit)
      case .states: stateRows(form, edit)
      default: break
      }
    } else if let button = node.button {
      let kind = button.kind
      switch section {
      case .layout:
        form.readout("button.height", "Height", "\(Self.points(button.height)) pt", help: "Its kind of tray says how tall it is.")
        form.readout("button.padding", "Padding", "\(Self.points(button.padding?.cg ?? kind.pillPadding)) pt", help: "The space each side of what's on it.")
      case .color:
        form.readout("button.ink", "Text and icons", button.ink?.summary ?? "From its kind", help: "The colour of its words.")
      case .text: form.readout("button.text", "Text", kind.text.summary, help: "Its kind of tray says what its words are set in.")
      case .states: tunedRows(form, button.states ?? kind.style, part: node.part)
      case .shape: form.note("Its corners are its kind of tray's.")
      default: break
      }
    } else {
      switch section {
      case .layout:
        form.readout("plain.width", "Width", "\(Self.points(node.frame.width)) pt", help: "How wide it is now.")
        form.readout("plain.height", "Height", "\(Self.points(node.frame.height)) pt", help: "How tall it is now.")
      case .text where node.firstText != nil: form.readout("plain.text", "Text", node.firstText!.summary, help: "What its words are set in.")
      default: break
      }
      form.note("No named style: only code changes it.")
    }
    guard section == .layout else { return }
    // What it shares its look with, and the way out to what it's in.
    if let name = node.namedStyle?.name {
      var count = 0
      host.elements()?.tree?.roots.forEach { $0.forEach { if $0.namedStyle?.name == name { count += 1 } } }
      if count > 1 { form.note("All \(count) in this style change together.") }
    }
    if let outer = path.dropLast().lastIndex(where: { $0.namedStyle != nil }) {
      form.listRow("outer", "In \(path[outer].title)", help: "Picks what this one is in.") { [weak self] in
        self?.pick(InspectorTarget(kind: .element(path[outer], path: Array(path[...outer]))))
      }
    }
  }

  /// A row that opens, one at a time in each section.
  func group(_ form: InspectorForm, _ key: String, _ label: String, detail: String, swatch: SIMD4<Float>? = nil, help: String, covers ids: [String] = [], _ body: () -> Void) {
    let place = shown.rawValue, isOpen = openGroups[place] == key
    form.group(key, label, detail: detail, swatch: swatch, help: help, covers: ids, isOpen: isOpen, toggle: { [weak self] in self?.openGroups[place] = isOpen ? nil : key }, body)
  }

  private func motionRows(_ form: InspectorForm) {
    let own = target?.story?.motions ?? []
    if let preset = (own + MotionToken.all).first(where: { $0.name == transition }) {
      form.buttons([("motion.back", "Back", "Back to the list.", .plain, { [weak self] in self?.transition = nil })])
      return presetRows(form, preset) { [weak self] in self?.transition = $0.name }
    }
    func list(_ title: String, _ presets: [MotionPreset]) {
      form.b.caption(title)
      for preset in presets {
        form.listRow("motion.\(preset.name)", preset.label, detail: preset.detail, help: "Opens its curve and timing.", covers: ["motion.\(preset.name)"]) { [weak self] in
          self?.transition = preset.name
        }
      }
    }
    if !own.isEmpty, let target { list("\(target.name) plays", own) }
    if let story = target?.story { timingRows(form, story) }
    list("Shared by everything", MotionToken.all)
  }

  private func changeRows(_ form: InspectorForm) {
    if PresetFile.folder == nil { form.b.notice(PresetFile.NoFolder().description) }
    for (name, why) in PresetFile.unread.sorted(by: { $0.key < $1.key }) {
      form.b.notice("\(name) couldn't be read. \(why) The app is on built-in values for it, and Save won't write it.")
    }
    let none = changes.isEmpty
    form.buttons([("save", "Save", "Writes the files that hold something unsaved, and only those.", none ? .disabled : .primary, { [weak self] in self?.save() }),
                  ("copy", "Copy", "Copies the list as text.", none ? .disabled : .plain, { [weak self] in
                    guard let self else { return }
                    host.copy(Change.text(changes))
                    status = "Copied the list."
                  })])
    form.buttons([("undo", "Undo", "Takes back the last change. ⌘Z does too.", history.canUndo ? .plain : .disabled, {}),
                  ("redo", "Redo", "Makes it again. ⇧⌘Z does too.", history.canRedo ? .plain : .disabled, {})])
    for change in changes { form.change(change) { change.restore(from: .saved) } }
  }

  // MARK: What there is to save

  private func findChanges() {
    let revisions = [TokenLibrary.shared.revision, MotionLibrary.shared.revision, GlassPresetLibrary.shared.revision, StyleLibrary.revision]
    guard revisions != changedAt else { return }
    changedAt = revisions
    changes = Change.between(.saved, .current, names: host.names())
    changed = Set(changes.map(\.id))
  }

  private func restore(_ ids: [String]) {
    for change in changes where ids.contains(change.id) { change.restore(from: .saved) }
    colorMemory = [:]
  }

  private func save() {
    do {
      status = "Saved to \(try Tuning.save().joined(separator: " and "))"
      changedAt = []
    } catch is PresetFile.Unread, is PresetFile.NoFolder {
      // The note above the buttons says which file and why, or that there's nowhere to save to.
      status = "Nothing was saved."
    } catch {
      status = "Couldn't save: \(error)"
    }
  }

  /// In the playground it shows what the change was made to.
  private func revisit(_ move: () -> String?) {
    if let item = move(), host.isPlayground() { host.open(item) }
    colorMemory = [:]
  }

  // MARK: What its controls ask for

  private var place: String? { host.isPlayground() ? host.item()?.id : nil }

  private func step(_ change: () -> Void) {
    history.begin(at: place)
    change()
    history.end()
  }

  private func handle(_ event: PanelControls.Event) {
    switch event {
    case .press(let id):
      if entry.isEditing { finishEntry() }
      if id.hasSuffix(".type"), let hit = hits.last(where: { $0.id == id.dropLast(".type".count) }) { return entry.begin(hit) }
      // Undo and Redo aren't steps themselves.
      if id == "in.undo" { return revisit(history.undo) }
      if id == "in.redo" { return revisit(history.redo) }
      step { form?.presses[id]?() }
    case .choose(let id, let i): step { form?.choices[id]?(i) }
    case .set(let id, let value):
      if !isSliding { history.begin(at: place) }
      isSliding = true
      form?.sets[id]?(value)
    case .commit:
      isSliding = false
      history.end()
    case .type: break
    }
    ui.runtime.onInvalidate()
  }

  private func finishEntry() {
    guard let (id, value) = entry.finish() else { return }
    step { form?.sets[id]?(value) }
  }

  // MARK: Input. It has the first say, and what it takes isn't the page's.

  func pointerMoved(to point: CGPoint?) -> Bool {
    guard isShown, pointer != point else { return false }
    let wasOver = pointer.map(covers) == true
    pointer = point
    return isPicking || wasOver || point.map(covers) == true
  }

  func press(at point: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
    isPressed = takesPress(at: point, clickCount: clickCount, modifiers: modifiers)
    return isPressed
  }

  private func takesPress(at point: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
    guard isShown else { return false }
    pointer = point
    if covers(point) {
      if entry.isEditing, !entry.rect.contains(point) { finishEntry() }
      if let hit = hits.last(where: { if case .handle = $0.kind { $0.rect.contains(point) } else { false } }), !bar.contains(point) {
        handle = hit.id
        history.begin(at: place)
        form?.drags[hit.id]?(hit, point)
        return true
      }
      if bar.contains(point) { press = (point, false) }
      _ = ui.pointerDown(at: point, clickCount: clickCount, modifiers: modifiers)
      return true
    }
    if entry.isEditing { finishEntry() }
    guard isPicking else { return false }
    pick(target(at: point, isExact: modifiers.contains(.command)))
    return true
  }

  func drag(to point: CGPoint) {
    if let id = handle {
      pointer = point
      if let hit = hits.last(where: { $0.id == id }) { form?.drags[id]?(hit, point) }
      return
    }
    guard let press else { return }
    if !press.isMoving {
      guard hypot(point.x - press.at.x, point.y - press.at.y) > 4 else { return }
      // It's being moved, not pressed.
      ui.runtime.cancelInput()
      self.press = (point, true)
      show(nil)
      return
    }
    pointer = point
    dragX.snap(to: dragX.value + point.x - press.at.x)
    dragY.snap(to: dragY.value + point.y - press.at.y)
    self.press = (point, true)
  }

  func release() {
    isPressed = false
    if handle != nil {
      handle = nil
      return history.end()
    }
    guard let press else { return }
    self.press = nil
    guard press.isMoving else { return }
    // To the nearest corner, from where it was let go.
    let from = bar, x = from.midX < viewport.width / 2, y = from.midY < viewport.height / 2
    corner = x ? (y ? .topLeft : .bottomLeft) : (y ? .topRight : .bottomRight)
    let home = bar(in: corner)
    dragX.snap(to: from.minX - home.minX)
    dragY.snap(to: from.minY - home.minY)
    move(&dragX, to: 0, MotionToken.settle)
    move(&dragY, to: 0, MotionToken.settle)
    onMove(corner)
  }

  func wantsCrosshair(at point: CGPoint) -> Bool { isShown && isPicking && !covers(point) }

  func key(_ event: KeyEvent) -> Bool {
    guard isShown, isOpen || entry.isEditing else { return false }
    if entry.isEditing { return entryKey(event) }
    guard ui.activeEditor == nil else { return false }
    let key = event.charactersIgnoringModifiers.lowercased()
    if event.keyCode == InputMap.escapeKeyCode {
      if host.isPlayground() {
        // Once the panel is closed, it's the page's: back to the grid.
        guard section != nil else { return false }
        show(nil)
      } else if isPicking { isPicking = false } else if picked != nil { pick(nil) } else if section != nil { show(nil) } else { close() }
      return true
    }
    if key == "z", event.modifiers.contains(.command), event.modifiers.subtracting([.command, .shift]).isEmpty {
      let isRedo = event.modifiers.contains(.shift)
      guard isRedo ? history.canRedo : history.canUndo else { return false }
      revisit(isRedo ? history.redo : history.undo)
      return true
    }
    guard key == "h", event.modifiers.isEmpty else { return false }
    help.reduceMotion = reduceMotion
    help.setHeld(true)
    return true
  }

  func keyUp(_ event: KeyEvent) -> Bool {
    guard help.isHeld, event.charactersIgnoringModifiers.lowercased() == "h" else { return false }
    help.setHeld(false)
    return true
  }

  private func entryKey(_ event: KeyEvent) -> Bool {
    switch event.keyCode {
    case InputMap.returnKeyCode, InputMap.enterKeyCode: finishEntry()
    case InputMap.escapeKeyCode: entry.cancel()
    case InputMap.tabKeyCode:
      let sliders = hits.filter { $0.valueRect != nil }
      let next = sliders.firstIndex { $0.id == entry.id }.map { $0 + (event.modifiers.contains(.shift) ? -1 : 1) }
      finishEntry()
      if let next, sliders.indices.contains(next) { entry.begin(sliders[next]) }
    default: return !entry.isReady
    }
    return true
  }

  // MARK: Frames

  func advance(dtMs: Double) -> Bool {
    guard isShown else { return false }
    var moving = help.advance(dtMs: dtMs)
    for value in [\Inspector.opening, \.barLength, \.panelIn, \.panelHeight, \.dragX, \.dragY] { moving = self[keyPath: value].advance(dtMs: dtMs) || moving }
    return moving
  }
}
