import CoreGraphics
import ZeroKitComponents
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// The page's controls, as ZeroKitUI primitives. A control keeps the id it is known by (`HitID`);
/// the primitive gives it press, focus, keyboard and VoiceOver, and the scenes go on drawing it.
///
/// A scene calls these where it has drawn the control, with how it is now. They're kept by id and never swept: a row
/// that scrolls back has the control it had.
@MainActor
final class PageControls: ElementControls {
  let ui: ZeroKitRenderer
  /// What state each control is in. The menus' controls share it.
  let states: ControlStates
  /// Keeps a playground story's controls apart from the page's and each other's.
  private let prefix: String
  /// The page's menus, whose triggers are drawn where their buttons are.
  var menus: MenuControls?
  var search: SearchControl?
  /// A control was pressed, by its `HitID`.
  var activate: (String) -> Void = { _ in }

  private let keeper: ControlKeeper

  /// Whether the period list keeps a press outside it from landing. Not in a story, whose panel
  /// stays usable.
  private let isModal: Bool

  init(ui: ZeroKitRenderer = ZeroKitRenderer(), prefix: String = "", isModal: Bool = true) {
    self.ui = ui
    keeper = ControlKeeper(ui)
    // Each invoice brings a checkbox of its own, so they grow with the invoices ever shown.
    keeper.room = 400
    states = ControlStates(ui: ui)
    self.prefix = prefix
    self.isModal = isModal
  }

  private static let railID = "rail"
  private static let layoutID = "toolbar.layout"

  // MARK: Period select

  private var periodShown = (kind: PeriodKind.week, open: false)
  /// The period select asked for something: open, close, pick or highlight.
  var periodAction: (Action) -> Void = { _ in }

  private func period() -> ControlKeeper.SelectInstance {
    let items = PeriodKind.allCases.map { ListEntry.item(ListItem("\($0.rawValue)", label: $0.title)) }
    let value = Control(get: { [unowned self] in ["\(periodShown.kind.rawValue)"] }, set: { [weak self] (keys: [String], _) in
      guard let kind = keys.first.flatMap(Self.periodKind) else { return }
      self?.periodAction(.choosePeriod(kind))
    })
    return keeper.select(prefix + "period", SelectOptions(items, value: value) { options in
      options.label = "Period"
      if !isModal { options.popup.modality = PopupModality.none }
      options.popup.open = Control(get: { [unowned self] in periodShown.open }, set: { [weak self] open, _ in
        guard let self, open != periodShown.open else { return }
        periodAction(open ? .togglePeriodMenu : .closePeriodMenu)
      })
      options.onHighlight = { [weak self] key, _ in
        guard let kind = key.flatMap(Self.periodKind) else { return }
        self?.periodAction(.highlightPeriod(kind))
      }
    })
  }

  private static func periodKind(_ key: String) -> PeriodKind? {
    PeriodKind.allCases.first { "\($0.rawValue)" == key }
  }

  /// Keeps the select on the page's period and whether it's open.
  func syncPeriod(_ kind: PeriodKind, open: Bool) {
    guard periodShown != (kind, open) else { return }
    periodShown = (kind, open)
    ui.sync()
  }

  /// The select: its trigger where the closed one is and, while open, its list (`shell`) and rows.
  func periodSelect(_ ctx: RenderContext, trigger: CGRect, shell: CGRect, rows: [(kind: PeriodKind, frame: CGRect)],
                    open: Bool, z: Int) {
    let period = period()
    ui.part(period.part(\.trigger, "", PopupTriggerProps()), frame: trigger, z: z) { [self] in ring(ctx, $0) }
    guard open else { return }
    ui.part(period.part(\.content), frame: shell, z: z + 1) { [self] _ in
      for (kind, frame) in rows { ui.part(period.part(\.item, "\(kind.rawValue)"), frame: frame) }
    }
  }

  /// The `HitID` a hit region stands for: a part's region is named `instance/slot:key`.
  nonisolated static func control(_ region: String) -> String {
    if region == "menu.filter/trigger" { return HitID.filter }
    if region == "search/control" { return HitID.search }
    if let row = region.wholeMatch(of: /menu\.row\/trigger:(\d+)\.(.+)/), let slot = TableSlot(row.1) {
      return HitID.rowMenu(slot, String(row.2))
    }
    if region.hasSuffix("/root") { return String(region.dropLast("/root".count)) }
    return region.replacingOccurrences(of: "/item:", with: ".")
  }

  // MARK: States

  /// Each control's part, by its `HitID`.
  private var refs: [String: PartRef] = [:]

  private func ref(_ id: String) -> PartRef {
    if let ref = refs[id] { return ref }
    let ref = makeRef(id)
    refs[id] = ref
    return ref
  }

  /// `control(_:)` the other way.
  private func makeRef(_ id: String) -> PartRef {
    if id == HitID.filter { return PartRef(prefix + "menu.filter", "trigger") }
    if id == HitID.periodTrigger { return PartRef(prefix + "period", "trigger") }
    for group in [Self.railID, Self.layoutID] where id.hasPrefix("\(group).") {
      return PartRef(prefix + group, "item", String(id.dropFirst(group.count + 1)))
    }
    if let row = id.wholeMatch(of: /table\.(\d+)\.menu\.(.+)/) {
      return PartRef(prefix + "menu.row", "trigger", "\(row.1).\(row.2)")
    }
    return PartRef(prefix + id, "root")
  }

  /// What a control is doing, by its `HitID`, before or after it's rendered.
  func state(_ style: StateStyle, _ id: String, isOn: Bool = false) -> PartState {
    states.state(style, ref(id), isOn: isOn)
  }

  /// One of the period select's rows, whose highlight the select moves itself.
  func periodRow(_ kind: PeriodKind, hover: Float) -> PartState {
    states.state(AppTokens.States.periodRow, PartRef(prefix + "period", "item", "\(kind.rawValue)"), hover: hover)
  }

  /// Puts a stand-in pointer on a control, or presses it, for a transition's run.
  func point(at id: String?, _ phase: PartPhase = .hover) { states.point(at: id.map(ref), phase) }

  // MARK: Buttons

  func button(_ ctx: RenderContext, id: String, frame: CGRect, label: String) {
    button(ctx, id: id, frame: frame, label: label, clip: nil)
  }

  func button(_ ctx: RenderContext, id: String, frame: CGRect, label: String, clip: CGRect?, z: Int? = nil) {
    let button = keeper.button(prefix + id, label: label) { [weak self] in self?.activate(id) }
    ui.part(button.part(\.root), frame: frame, clip: clip, z: z) { [self] in ring(ctx, $0) }
  }

  // MARK: Menu buttons

  func filterMenu(_ ctx: RenderContext, frame: CGRect, label: String) {
    menus?.filterTrigger(frame: frame, label: label) { [self] in ring(ctx, $0) }
  }

  func rowMenu(_ ctx: RenderContext, slot: TableSlot, doc: String, frame: CGRect, label: String, clip: CGRect?) {
    menus?.rowTrigger(slot, doc, frame: frame, label: label, clip: clip) { [self] in ring(ctx, $0) }
  }

  // MARK: Checkboxes

  func checkbox(_ ctx: RenderContext, id: String, frame: CGRect, label: String, isChecked: Bool, clip: CGRect? = nil) {
    let checked = Control(value: CheckedState(isChecked), onChange: { [weak self] _, _ in self?.activate(id) })
    ui.part(keeper.checkbox(prefix + id, checked, label: label).part(\.root), frame: frame, clip: clip) { [self] in ring(ctx, $0) }
  }

  // MARK: Rail

  /// A toolbar: one Tab stop, arrows between the sections.
  func rail(_ ctx: RenderContext, bounds: CGRect, items: [(item: NavItem, frame: CGRect)], active: NavItem) {
    let rail = keeper.toolbar(prefix + Self.railID, axis: .vertical)
    ui.part(rail.part(\.root), frame: bounds) { [self] _ in
      for (item, frame) in items {
        let props = Toolbar.ItemProps(Semantics { $0.label = item.label; $0.isSelected = item == active }) {
          [weak self] _ in self?.activate(HitID.nav(item))
        }
        ui.part(rail.part(\.item, "\(item.rawValue)", props), frame: frame) { [self] in ring(ctx, $0, radius: AppTokens.Page.railRadius.cg) }
      }
    }
  }

  // MARK: Layout toggle

  func layoutToggle(_ ctx: RenderContext, bounds: CGRect, items: [(mode: LayoutMode, frame: CGRect)],
                    selected: LayoutMode, layer: RenderLayer) {
    let layoutControl = keeper.segmented(
      prefix + Self.layoutID, LayoutMode.allCases.map { NavigationItem("\($0.rawValue)", label: $0.accessibilityLabel) },
      Control(value: "\(selected.rawValue)", onChange: { [weak self] value, _ in
        guard let mode = value.flatMap(Int.init).flatMap(LayoutMode.init) else { return }
        self?.activate(HitID.layout(mode))
      }), label: nil)
    ui.part(layoutControl.part(\.root), frame: bounds) { [self] _ in
      for (mode, frame) in items {
        ui.part(layoutControl.part(\.item, "\(mode.rawValue)"), frame: frame) { [self] in ring(ctx, $0, layer: layer) }
      }
    }
  }

  // MARK: Focus

  /// The keyboard's focus ring, on the control it's on.
  private func ring(_ ctx: RenderContext, _ look: PartVisuals, radius: CGFloat? = nil, layer: RenderLayer = .overlay) {
    guard look.showsFocus else { return }
    ctx.addRect(look.frame, radiusPt: Float(radius ?? min(look.frame.width, look.frame.height) / 2), fill: .zero,
                border: Theme.color(.action.border.focused), borderWidthPt: Float(AppTokens.Size.focusRing.value), layer: layer)
  }
}
