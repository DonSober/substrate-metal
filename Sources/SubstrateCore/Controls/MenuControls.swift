import CoreGraphics
import ZeroKitComponents
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// The menus' behaviour: ZeroKitUI's `menu` for the filter and row menus, and `dialog` with
/// `command` for the ⌘ Actions palette. `Menus` draws them; what's open and highlighted stays the
/// `PageState`'s.
@MainActor
final class MenuControls {
  /// Where a menu story or the page keeps its state.
  struct Owner {
    var state: () -> PageState
    var send: (Action) -> Void
    /// The palette's field changed.
    var type: (String) -> Void
    /// The arrow keys moved the palette's highlight.
    var reveal: () -> Void
  }

  private typealias MenuInstance = PrimitiveInstance<MenuOptions, MenuState, MenuApi, MenuSlots>
  private typealias SheetInstance = PrimitiveInstance<DialogOptions, DialogState, DialogApi, DialogSlots>
  private typealias PaletteInstance = PrimitiveInstance<CommandOptions, CommandState, CommandApi, CommandSlots>

  let ui: ZeroKitRenderer
  private let owner: Owner
  /// Whether the palette keeps the rest of the page out while it's open. Not in a story, whose
  /// panel stays usable.
  private let isModal: Bool
  private var filterItems: [MenuItem] = []
  private var rowItems: [MenuItem] = []
  private var commandItems: [MenuItem] = []
  /// The row whose trigger was pressed, for the menu that press opens.
  private var pressed: OpenMenu?
  private var isSyncing = false

  private let prefix: String
  private lazy var filter: MenuInstance = menu.make(id: prefix + "menu.filter", host: ui.runtime, options: filterOptions())
  private lazy var row: MenuInstance = menu.make(id: prefix + "menu.row", host: ui.runtime, options: rowOptions())
  private lazy var sheet: SheetInstance = dialog.make(id: prefix + "menu.commands", host: ui.runtime, options: sheetOptions())
  private lazy var palette: PaletteInstance = command.make(id: prefix + "menu.palette", host: ui.runtime, options: paletteOptions())

  /// What state each row is in.
  let states: ControlStates

  init(ui: ZeroKitRenderer, prefix: String = "", isModal: Bool = true, states: ControlStates, owner: Owner) {
    self.ui = ui
    self.states = states
    self.prefix = prefix
    self.isModal = isModal
    self.owner = owner
  }

  // MARK: Following the state

  /// Hands the open menu its rows. Call after they, or the state, changed.
  func sync(_ items: [MenuItem]) {
    guard !isSyncing else { return }
    isSyncing = true
    defer { isSyncing = false }
    switch owner.state().menu {
    case .filter where items != filterItems:
      filterItems = items
      filter.setOptions(filterOptions())
    case .row where items != rowItems:
      rowItems = items
      row.setOptions(rowOptions())
    case .commands where items != commandItems:
      commandItems = items
      palette.setOptions(paletteOptions())
    default:
      break
    }
  }

  // MARK: Options

  private func opened(_ isThis: @escaping (OpenMenu) -> Bool, opening: @escaping () -> OpenMenu?) -> Control<Bool> {
    let owner = owner
    return Control(get: { owner.state().menu.map(isThis) ?? false }, set: { open, _ in
      let current = owner.state().menu
      if open {
        guard let menu = opening(), current != menu else { return }
        owner.send(.toggleMenu(menu))
      } else if current.map(isThis) == true {
        owner.send(.closeMenu)
      }
    })
  }

  private func menuOptions(_ items: [MenuItem], label: String, open: Control<Bool>,
                           isThis: @escaping (OpenMenu) -> Bool) -> MenuOptions {
    let owner = owner
    let entries = items.map { MenuEntry.item(ZeroKitUI.MenuItem($0.id, label: $0.title, isDisabled: !$0.isEnabled)) }
    let isModal = isModal
    return MenuOptions(entries) { options in
      // In a story the panel stays usable: a press on it closes the menu and still lands.
      if !isModal { options.popup.modality = PopupModality.none }
      options.popup.label = label
      options.popup.open = open
      options.onAction = { key, _ in owner.send(.chooseMenuItem(key)) }
      options.onHighlight = { key in
        if owner.state().menu.map(isThis) == true { owner.send(.highlightMenuItem(key)) }
      }
    }
  }

  private static func isRow(_ menu: OpenMenu) -> Bool { if case .row = menu { true } else { false } }

  private func filterOptions() -> MenuOptions {
    menuOptions(filterItems, label: "Status", open: opened({ $0 == .filter }, opening: { .filter }), isThis: { $0 == .filter })
  }

  private func rowOptions() -> MenuOptions {
    menuOptions(rowItems, label: "Invoice actions", open: opened(Self.isRow, opening: { [unowned self] in pressed }),
                isThis: Self.isRow)
  }

  private func sheetOptions() -> DialogOptions {
    var options = DialogOptions()
    options.popup.label = "Actions"
    options.popup.open = opened({ $0 == .commands }, opening: { .commands })
    if !isModal { options.popup.modality = PopupModality.none }
    return options
  }

  private func paletteOptions() -> CommandOptions {
    let owner = owner
    let commands = commandItems.map { CommandEntry.item(CommandItem($0.id, label: $0.title, isDisabled: !$0.isEnabled)) }
    return CommandOptions(commands) { options in
      options.label = "Command"
      options.placeholder = "Find a command"
      // The rows come already cut to what was typed.
      options.filter = ListFilter(id: "all") { _, _ in 1 }
      options.query = Control(get: { owner.state().commandQuery.text }, set: { text, _ in owner.type(text) })
      options.highlight = Control(get: { owner.state().menuHighlight }, set: { key, _ in
        if owner.state().menu == .commands { owner.send(.highlightMenuItem(key)) }
      })
      options.onAction = { key, _ in owner.send(.chooseMenuItem(key)) }
      options.onHighlight = { _, details in
        if details.event?.source == .keyboard { owner.reveal() }
      }
    }
  }

  // MARK: Parts

  /// The filter menu's button, where the bar has it or, open, as the menu's first row.
  func filterTrigger(frame: CGRect, label: String, z: Int? = nil, ring: (PartVisuals) -> Void = { _ in }) {
    ui.part(filter.part(\.trigger, "", PopupTriggerProps(label: label)), frame: frame, z: z, content: ring)
  }

  /// A row's "…".
  func rowTrigger(_ slot: TableSlot, _ doc: String, frame: CGRect, label: String, clip: CGRect? = nil,
                  ring: (PartVisuals) -> Void = { _ in }) {
    let props = PopupTriggerProps(label: label, onPress: { [weak self] _ in self?.pressed = .row(slot, doc) })
    ui.part(row.part(\.trigger, "\(slot).\(doc)", props), frame: frame, clip: clip, content: ring)
  }

  /// `draw`, inside the filter or row menu while it's open, so its rows are that menu's.
  func inMenu(_ menu: OpenMenu, shell: CGRect, z: Int, _ draw: () -> Void) {
    let instance = menu == .filter ? filter : row
    if !ui.part(instance.part(\.content), frame: shell, z: z, content: { _ in draw() }) { draw() }
  }

  /// What a panel's rows and header are, for the menu it shows.
  struct Parts: PanelParts {
    let controls: MenuControls
    let menu: OpenMenu

    func trigger(frame: CGRect, label: String, z: Int) { controls.filterTrigger(frame: frame, label: label, z: z) }
    func list(frame: CGRect, _ draw: () -> Void) { controls.inList(menu, frame: frame, draw) }
    func row(_ row: PanelRow, frame: CGRect, clip: CGRect, z: Int) { controls.item(menu, row.id, frame: frame, clip: clip, z: z) }
    func state(_ row: PanelRow, hover: Float) -> PartState { controls.state(menu, row.id, isEnabled: row.isEnabled, hover: hover) }
  }

  func parts(of menu: OpenMenu) -> Parts { Parts(controls: self, menu: menu) }

  /// The palette's rows are in its list; a menu's are straight in its content.
  private func inList(_ menu: OpenMenu, frame: CGRect, _ draw: () -> Void) {
    guard menu == .commands else { return draw() }
    ui.part(palette.part(\.list), frame: frame) { _ in draw() }
  }

  private func item(_ menu: OpenMenu, _ id: String, frame: CGRect, clip: CGRect, z: Int) {
    if menu == .commands {
      ui.part(palette.part(\.item, id), frame: frame, clip: clip, z: z)
    } else {
      ui.part((menu == .filter ? filter : row).part(\.item, id), frame: frame, clip: clip, z: z)
    }
  }

  /// A row's state. `hover` is how far the highlight has come to it.
  private func state(_ menu: OpenMenu, _ id: String, isEnabled: Bool, hover: Float) -> PartState {
    let instance = menu == .commands ? "menu.palette" : menu == .filter ? "menu.filter" : "menu.row"
    return states.state(AppTokens.States.menuRow, PartRef(prefix + instance, "item", id), isDisabled: !isEnabled, hover: hover)
  }

  /// `draw`, inside the palette while it's open.
  func inPalette(shell: CGRect, z: Int, _ draw: () -> Void) {
    let shown = ui.part(sheet.part(\.content), frame: shell, z: z) { _ in
      ui.part(palette.part(\.root), frame: shell) { _ in draw() }
    }
    if !shown { draw() }
  }

  /// The palette's field. Returns false while the palette is closed, for the caller to draw it still.
  func field(_ ctx: RenderContext, frame: CGRect, size: CGFloat, leadingInset: CGFloat, layer: RenderLayer) -> Bool {
    let part = palette.part(\.input)
    guard sheet.api.isOpen else { return false }
    let style = TextEditorStyle {
      $0.fontSizePt = size
      $0.drawsField = false
      $0.leadingInsetPt = leadingInset
      $0.colors = Theme.fieldColors(ctx)
    }
    ui.textEditor(part, frame: frame, text: palette.api.text, layer: layer, style: style) { [unowned self] in
      palette.api.setText($0)
    }
    return true
  }
}
