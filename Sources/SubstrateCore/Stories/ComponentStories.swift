import CoreGraphics
import Foundation
import SubstrateMotion
import ZeroKitCore
import ZeroKitUI

/// What a table drawn for a story shows: which invoices, and the row states its controls set.
struct DocRowStoryState {
  var docs: [Doc]
  var selected: Set<String>
  var selecting: Bool
  /// The row hovered (by the pointer, or forced by the Hovered control).
  var hovered: Int?
  /// Each row's morph, while its invoice changes.
  var morphs: [RowMorph] = []
  /// The invoice whose menu button is hovered.
  var menuHovered: String?
}

@MainActor
final class DocRowStory: ComponentStory {
  let info = StoryInfo(id: "docRow", name: "DocRow", tier: .component,
                       description: "An invoice in the list layout: client, amount, share paid, status and latest activity.")
  private let env: StoryEnvironment
  private var docIndex = 0
  private var rowCount = 3
  private var selected: Set<String> = []
  private var selecting = false
  private var forceHover = false
  private var forceMenuHover = false
  private var rowRects: [CGRect] = []
  /// Each row morphing to the next invoice; empty until Next is pressed.
  private var morphs: [RowMorph] = []

  init(_ env: StoryEnvironment) { self.env = env }

  private lazy var rows = env.pageControls(info.id) { [unowned self] id in
    guard case .toggleSelected(let doc)? = InputMap.action(forHit: id) else { return }
    selected.formSymmetricDifference([doc])
  }

  private var docs: [Doc] {
    guard !env.docs.isEmpty else { return [] }
    return (0..<min(rowCount, env.docs.count)).map { env.docs[(docIndex + $0) % env.docs.count] }
  }

  private var isSelecting: Bool { selecting || !selected.isEmpty }

  let swaps = Swaps(inks: [AppTokens.Inks.rowFirst, AppTokens.Inks.rowSecond, AppTokens.Inks.rowPaid,
                           AppTokens.Inks.rowMore])

  var controls: [StoryControl] {
    let first = docs.first
    return [
      .slider("doc", "Invoice", Double(docIndex), 0...Double(max(0, env.docs.count - 1)),
              help: "The first invoice shown.") { _ in first?.number ?? "—" },
      .button("next", "Next invoice", help: "Morphs each row into the invoice after it, as when a table's rows change."),
      .slider("rows", "Rows", Double(rowCount), 1...6, help: "How many invoices show."),
      .toggle("selecting", "Selecting", selecting, help: "Shows every row's checkbox, as when picking several."),
      .toggle("hovered", "Hovered", forceHover, help: "Draws the first row as if the pointer were on it."),
      .toggle("menuHovered", "Menu hovered", forceMenuHover, help: "Draws the first row's “…” as if the pointer were on it."),
      .toggle("selected", "First selected", first.map { selected.contains($0.id) } == true, help: "Selects the first row."),
    ]
  }

  var tokens: [Token] { AppTokens.DocRow.own }
  var parts: [String] { ["statusIcon", "paidRing", "clientAvatar", "checkbox"] }
  var paints: [Paint] {
    typealias P = AppTokens.Palette
    return [
      .color(P.ink), .color(P.overdue), .color(P.paid), .color(P.checked), .color(P.selected),
      .strength(P.secondary), .strength(P.hairline), .strength(P.card), .strength(P.stripe),
      .strength(P.rowHover),
      .color(P.checkBorder), .color(P.checkedBorder), .color(P.tick),
      .strength(P.unchecked), .color(P.avatarFill), .strength(P.avatarRing),
      .strength(P.rowButton), .strength(P.muted), .strength(P.ringTrack),
    ]
  }
  var styles: [TextToken] { [AppTokens.Text.primary, AppTokens.Text.secondary, AppTokens.Text.number, AppTokens.Text.inline] }
  var motions: [MotionPreset] { [AppMotion.letters, AppMotion.statusOut, AppMotion.statusIn, AppMotion.ringSweep] }

  private func showNext() {
    guard !env.docs.isEmpty else { return }
    if morphs.isEmpty { morphs = docs.map(RowMorph.init) }
    docIndex = (docIndex + 1) % env.docs.count
    for (i, doc) in docs.enumerated() { morphs[i].show(doc, animate: !env.reduceMotion(), measurer: env.measurer) }
  }

  func advance(dtMs: Double) -> Bool {
    var moving = false
    for i in morphs.indices where morphs[i].isMoving { moving = morphs[i].advance(dtMs: dtMs) || moving }
    return moving
  }

  func set(_ key: String, to value: Double) {
    switch key {
    case "doc":
      docIndex = Int(value)
      morphs = []
    case "next": showNext()
    case "rows":
      rowCount = Int(value)
      morphs = []
    case "selecting": selecting = value == 1
    case "hovered": forceHover = value == 1
    case "menuHovered": forceMenuHover = value == 1
    case "selected":
      guard let first = docs.first else { return }
      if value == 1 { selected.insert(first.id) } else { selected.remove(first.id) }
    default: break
    }
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    let hovered = pointer.flatMap { p in rowRects.firstIndex { $0.contains(p) } } ?? (forceHover || forceMenuHover ? 0 : nil)
    let docs = docs
    let onMenu = pointer.flatMap { p in rowRects.firstIndex { DocTableScene.menuButton(in: $0).contains(p) } } ?? (forceMenuHover ? 0 : nil)
    let menuHovered = onMenu.flatMap { docs.indices.contains($0) ? docs[$0].id : nil }
    rowRects = env.drawRows(ctx, stage, DocRowStoryState(docs: docs, selected: selected, selecting: isSelecting,
                                                          hovered: hovered, morphs: morphs, menuHovered: menuHovered), rows)
  }

  /// A press on a row's lead track (its checkbox), or on any row while selecting, toggles it.
  func press(at point: CGPoint) {
    guard let i = rowRects.firstIndex(where: { $0.contains(point) }), docs.indices.contains(i),
          isSelecting || point.x < rowRects[i].minX + TableTracks.lead else { return }
    selected.formSymmetricDifference([docs[i].id])
  }
}

@MainActor
final class SelectionBarStory: ComponentStory {
  let info = StoryInfo(id: "selectionBar", name: "SelectionBar", tier: .component,
                       description: "Floats at the bottom of the page while invoices are selected.")
  private let env: StoryEnvironment
  private var shown = true
  private var count = 3
  private var backdrop = StoryBackdrop.invoices
  private var motion = SelectionBarMotion()
  private var hover = HoverFades()
  private var layout: SelectionBarLayout?
  private var lastPress: String?
  let swaps = Swaps(glass: [.selectionBar, .selectionButtons],
                    inks: [AppTokens.Inks.barCount, AppTokens.Inks.barButton])

  init(_ env: StoryEnvironment) {
    self.env = env
    motion.update(count: count, reduceMotion: true)
  }

  var controls: [StoryControl] {
    [
      .toggle("shown", "Shown", shown, help: "Brings the bar in or sends it away, as selecting and clearing do."),
      .slider("count", "Selected", Double(count), 1...Double(max(1, env.docs.count)), help: "How many invoices the bar counts."),
      StoryBackdrop.control(backdrop),
    ]
  }

  /// How far it floats above the page's edge takes a page to see, so Shape and space tunes it.
  var tokens: [Token] { AppTokens.SelectionBar.all.filter { $0 != AppTokens.SelectionBar.bottomInset } }
  var paints: [Paint] {
    typealias P = AppTokens.Palette
    return [
      .color(P.ink), .strength(P.label), .strength(P.secondary),
      .strength(P.buttonHover),
    ]
  }
  var styles: [TextToken] { [AppTokens.Text.count, AppTokens.Text.action] }
  var motions: [MotionPreset] { [AppMotion.selectionEnter, AppMotion.selectionExit, AppMotion.selectionFade, AppMotion.hoverFade] }
  /// The fade is what reduced motion plays in place of the springs.
  private var demoesFade = false
  func demo(_ transition: String) -> [DemoStep] {
    demoesFade = transition == AppMotion.selectionFade.name
    if transition == AppMotion.hoverFade.name {
      return [DemoStep(0) { [unowned self] in set("shown", to: 1) }]
        + hoverDemo([HitID.selectionActions, HitID.selectionAgent, HitID.selectionClear]) { [unowned self] in hover.hover($0) }
    }
    return [(0.0, 1), (400, 0), (1100, 1), (2000, 0), (2700, 1)].map { at, shown in
      DemoStep(at) { [unowned self] in set("shown", to: Double(shown)) }
    }
  }
  var note: String? { shown ? lastPress : "Nothing selected, so the bar is hidden." }

  func set(_ key: String, to value: Double) {
    switch key {
    case "shown": shown = value == 1
    case "count":
      count = Int(value)
      shown = true
    case "behind": backdrop = StoryBackdrop(rawValue: Int(value)) ?? .canvas
    default: return
    }
    lastPress = nil
    motion.update(count: shown ? count : 0, reduceMotion: demoesFade || env.reduceMotion())
  }

  private lazy var buttons = env.pageControls(info.id) { [unowned self] id in
    switch id {
    case HitID.selectionClear: set("shown", to: 0)
    case HitID.selectionActions: lastPress = "Pressed Actions"
    case HitID.selectionAgent: lastPress = "Pressed the agent"
    default: break
    }
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    backdrop.draw(ctx, stage, env)
    layout = nil
    guard motion.isDocked else { return }
    typealias M = SelectionBarLayout
    // The bar sits on its panel's bottom edge: a panel whose bottom puts it mid-stage.
    let bottom = (stage.midY + M.height / 2).rounded() + M.bottomInset
    let bar = M(count: M.countText(motion.count),
                panel: CGRect(x: stage.minX, y: stage.minY, width: stage.width, height: bottom - stage.minY),
                measurer: env.measurer)
    layout = bar
    SelectionBarScene(layout: bar, count: motion.count, opacity: motion.opacity, offsetY: motion.offsetY,
                      scale: motion.scale, hover: hover, appearance: env.appearance, controls: buttons).draw(in: ctx)
  }

  private func button(at point: CGPoint?) -> String? {
    guard let layout, let point else { return nil }
    return [(HitID.selectionActions, layout.actions), (HitID.selectionAgent, layout.agent), (HitID.selectionClear, layout.clear)]
      .first { $0.1.contains(point) }?.0
  }

  func pointerMoved(to point: CGPoint?) { hover.hover(button(at: point)) }

  func advance(dtMs: Double) -> Bool {
    let fading = hover.advance(dtMs: dtMs)
    return motion.advance(dtMs: dtMs) || fading
  }
}

@MainActor
final class SearchFieldStory: ComponentStory {
  let info = StoryInfo(id: "searchField", name: "SearchField", tier: .component,
                       description: "Finds invoices by name, email, amount or ID. Click it and type.")
  private let env: StoryEnvironment
  private var text = ""
  private var focused = false
  private lazy var search = SearchControl(
    ui: env.ui, id: "\(env.idPrefix)story.searchField",
    text: Control(get: { [unowned self] in text }, set: { [unowned self] new, _ in text = new }),
    isFocused: { [unowned self] in focused },
    focusChanged: { [unowned self] in focused = $0 })
  private var width: CGFloat = 320
  private var backdrop = StoryBackdrop.canvas
  private var field: CGRect = .zero
  let swaps = Swaps(glass: [.searchField], inks: [AppTokens.Inks.searchIcon])

  init(_ env: StoryEnvironment) { self.env = env }

  var controls: [StoryControl] {
    [
      .toggle("focused", "Focused", focused, help: "Puts the caret in the field, as a click does. Escape clears the text, then leaves."),
      .slider("width", "Width", Double(width), 160...560, step: 4,
              help: "The field's width here. On the page it fills the rest of the toolbar.") { "\(Int($0)) pt" },
      StoryBackdrop.control(backdrop),
    ]
  }

  var tokens: [Token] { AppTokens.SearchField.all }
  var paints: [Paint] {
    typealias P = AppTokens.Palette
    return [
      .color(P.ink), .strength(P.muted), .strength(P.searchEdge),
    ]
  }

  var note: String? {
    let query = text.trimmingCharacters(in: .whitespaces)
    guard !query.isEmpty else { return nil }
    return "\(env.docs.count { DocGrouping.matches($0, query) }) of \(env.docs.count) invoices match"
  }

  func set(_ key: String, to value: Double) {
    switch key {
    case "focused": focused = value == 1
    case "width": width = CGFloat(value)
    case "behind": backdrop = StoryBackdrop(rawValue: Int(value)) ?? .canvas
    default: break
    }
  }

  func contentBounds(in stage: CGRect) -> CGRect? {
    let w = min(width, stage.width), h = PeriodBarMetrics.height
    return CGRect(x: stage.midX - w / 2, y: stage.midY - h / 2, width: w, height: h)
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    backdrop.draw(ctx, stage, env)
    let w = min(width, stage.width), h = PeriodBarMetrics.height
    field = CGRect(x: (stage.midX - w / 2).rounded(), y: (stage.midY - h / 2).rounded(), width: w, height: h)
    search.draw(ctx, field: field)
  }


  func key(_ event: KeyEvent) -> Bool {
    guard focused, event.keyCode == InputMap.escapeKeyCode else { return false }
    if text.isEmpty { focused = false } else { text = "" }
    return true
  }

  func leave() { focused = false }
}
