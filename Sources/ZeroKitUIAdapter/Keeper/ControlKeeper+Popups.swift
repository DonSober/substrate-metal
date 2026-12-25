import CoreGraphics
import ZeroKitCore
import ZeroKitUI

/// What a popup's options are made from. Its closures and its open state aren't in here: they're read as they are now.
struct PopupShape: Equatable {
  var isControlled: Bool
  var modality: PopupModality?
  var placement: PopupPlacement?
  var opensOnHover: Bool
  var delay: Double?
  var closeDelay: Double?
  var isDisabled: Bool
  var isDismissible: Bool
  var animation: Presence.Durations
  var label: String?

  init(_ options: PopupOptions) {
    isControlled = options.open.isControlled
    modality = options.modality
    placement = options.placement
    opensOnHover = options.opensOnHover
    delay = options.delay
    closeDelay = options.closeDelay
    isDisabled = options.isDisabled
    isDismissible = options.isDismissible
    animation = options.animation
    label = options.label
  }
}

extension Latest {
  /// Popup options whose open state and closures are the newest given.
  func popup(_ read: @escaping @MainActor (Input) -> PopupOptions) -> PopupOptions {
    var options = read(input)
    options.open = control { read($0).open }
    options.onOpenChangeComplete = { [self] in read(input).onOpenChangeComplete?($0) }
    options.onPayloadChange = { [self] in read(input).onPayloadChange?($0, $1) }
    options.onDismissAttempt = { [self] in read(input).onDismissAttempt?($0, $1) }
    return options
  }
}

extension ControlKeeper {
  public typealias PopoverInstance = PrimitiveInstance<PopupOptions, PopupState, PopoverApi, PopoverSlots>
  public typealias TooltipInstance = PrimitiveInstance<TooltipOptions, PopupState, TooltipApi, TooltipSlots>
  public typealias DialogInstance = PrimitiveInstance<DialogOptions, DialogState, DialogApi, DialogSlots>
  public typealias MenuInstance = PrimitiveInstance<MenuOptions, MenuState, MenuApi, MenuSlots>
  public typealias ComboboxInstance = PrimitiveInstance<ComboboxOptions, ComboboxState, ComboboxApi, ComboboxSlots>
  public typealias SelectInstance = PrimitiveInstance<SelectOptions, SelectState, SelectApi, SelectSlots>

  /// A popup's `anchor` and focus rules are taken when it's made. The rest of its options may change.
  public func popover(_ id: String, _ options: PopupOptions = PopupOptions(), staysKept: Bool = false) -> PopoverInstance {
    keep(id, ZeroKitUI.popover, shape: PopupShape(options), input: options, staysKept: staysKept) { $0.popup { $0 } }
  }

  public func tooltip(_ id: String, _ options: PopupOptions = PopupOptions(), staysKept: Bool = false) -> TooltipInstance {
    keep(id, ZeroKitUI.tooltip, shape: PopupShape(options), input: options, staysKept: staysKept) { latest in
      TooltipOptions(popup: latest.popup { $0 })
    }
  }

  public func dialog(_ id: String, _ options: PopupOptions = PopupOptions(), staysKept: Bool = false) -> DialogInstance {
    keep(id, ZeroKitUI.dialog, shape: PopupShape(options), input: options, staysKept: staysKept) { latest in
      DialogOptions(popup: latest.popup { $0 })
    }
  }

  // MARK: Menus

  private struct MenuShape: Equatable {
    var popup: PopupShape
    var entries: [MenuEntryShape]
  }

  /// A menu of `options.entries`, read with no payload. What its items do, and what they show, are the newest given.
  public func menu(_ id: String, _ options: MenuOptions, staysKept: Bool = false) -> MenuInstance {
    let entries = options.entries(nil)
    let shape = MenuShape(popup: PopupShape(options.popup), entries: entries.map(MenuEntryShape.init))
    return keep(id, ZeroKitUI.menu, shape: shape, input: (options: options, entries: entries), staysKept: staysKept) { latest in
      var made = options
      let forwarded = entries.map { $0.forwarded { latest.input.entries } }
      made.entries = { _ in forwarded }
      made.popup = latest.popup { $0.options.popup }
      made.onAction = { latest.input.options.onAction?($0, $1) }
      made.onHighlight = { latest.input.options.onHighlight?($0) }
      made.onCheckedChange = { latest.input.options.onCheckedChange?($0, $1, $2) }
      made.onValueChange = { latest.input.options.onValueChange?($0, $1, $2) }
      return made
    }
  }

  // MARK: Select

  private struct SelectShape: Equatable {
    var popup: PopupShape
    var items: [ListEntry]
    var emptyItems: [ListEntry]?
    var status: PickerStatus
    var isControlled: Bool
    var isMultiple: Bool
    var label: String?
    var placeholder: String?
    var isDisabled: Bool
    var isReadOnly: Bool
  }

  /// A button that shows a choice and opens a list to change it.
  public func select(_ id: String, _ options: SelectOptions, staysKept: Bool = false) -> SelectInstance {
    let shape = SelectShape(popup: PopupShape(options.popup), items: options.items, emptyItems: options.emptyItems, status: options.status,
                            isControlled: options.value.isControlled,
                            isMultiple: options.isMultiple, label: options.label, placeholder: options.placeholder,
                            isDisabled: options.isDisabled, isReadOnly: options.isReadOnly)
    return keep(id, ZeroKitUI.select, shape: shape, input: options, staysKept: staysKept) { latest in
      var made = options
      made.value = latest.control { $0.value }
      made.query = latest.control { $0.query }
      made.popup = latest.popup { $0.popup }
      made.onHighlight = { latest.input.onHighlight?($0, $1) }
      made.onLoadMore = { latest.input.onLoadMore?() }
      return made
    }
  }

  /// A field that filters a list as you type.
  public func combobox(_ id: String, _ options: ComboboxOptions, staysKept: Bool = false) -> ComboboxInstance {
    let shape = SelectShape(popup: PopupShape(options.popup), items: options.items, emptyItems: options.emptyItems, status: options.status,
                            isControlled: options.value.isControlled,
                            isMultiple: options.isMultiple, label: options.label, placeholder: options.placeholder,
                            isDisabled: options.isDisabled, isReadOnly: options.isReadOnly)
    return keep(id, ZeroKitUI.combobox, shape: shape, input: options, staysKept: staysKept) { latest in
      var made = options
      made.value = latest.control { $0.value }
      made.query = latest.control { $0.query }
      made.popup = latest.popup { $0.popup }
      made.onHighlight = { latest.input.onHighlight?($0, $1) }
      made.onLoadMore = { latest.input.onLoadMore?() }
      return made
    }
  }
}

/// What an entry of a menu shows, to tell whether a menu has changed.
private indirect enum MenuEntryShape: Equatable {
  case item(String, String, shortcut: String?, isDisabled: Bool, isDestructive: Bool, closes: Bool)
  case checkbox(String, String, isControlled: Bool, isDisabled: Bool, closes: Bool)
  case radios(String, String?, isControlled: Bool, closes: Bool, [ListItem])
  case group(String, String?, [MenuEntryShape])
  case submenu(String, String, isDisabled: Bool, [MenuEntryShape])
  case separator

  init(_ entry: MenuEntry) {
    self = switch entry {
    case .item(let item):
      .item(item.key, item.label, shortcut: item.shortcut, isDisabled: item.isDisabled, isDestructive: item.isDestructive,
            closes: item.closesOnSelect)
    case .checkbox(let box):
      .checkbox(box.key, box.label, isControlled: box.checked.isControlled, isDisabled: box.isDisabled, closes: box.closesOnSelect)
    case .radioGroup(let group):
      .radios(group.key, group.label, isControlled: group.value.isControlled, closes: group.closesOnSelect, group.items)
    case .group(let group): .group(group.key, group.label, group.entries.map(Self.init))
    case .submenu(let menu): .submenu(menu.key, menu.label, isDisabled: menu.isDisabled, menu.entries.map(Self.init))
    case .separator: .separator
    }
  }
}

extension MenuEntry {
  /// This entry, doing what the one with its key in `newest` does now.
  @MainActor fileprivate func forwarded(_ newest: @escaping @MainActor () -> [MenuEntry]) -> MenuEntry {
    switch self {
    case .item(var item):
      let key = item.key
      item.onSelect = { selection in
        let now: MenuItem? = newest().find { if case .item(let item) = $0, item.key == key { item } else { nil } }
        now?.onSelect?(selection)
      }
      return .item(item)
    case .checkbox(var box):
      let first = box
      let now = { @MainActor in
        newest().find { entry -> MenuCheckbox? in if case .checkbox(let box) = entry, box.key == first.key { box } else { nil } } ?? first
      }
      box.checked = Latest(()).control { _ in now().checked }
      return .checkbox(box)
    case .radioGroup(var group):
      let first = group
      let now = { @MainActor in
        newest().find { entry -> MenuRadioGroup? in if case .radioGroup(let group) = entry, group.key == first.key { group } else { nil } } ?? first
      }
      group.value = Latest(()).control { _ in now().value }
      return .radioGroup(group)
    case .group(var group):
      group.entries = group.entries.map { $0.forwarded(newest) }
      return .group(group)
    case .submenu(var menu):
      menu.entries = menu.entries.map { $0.forwarded(newest) }
      return .submenu(menu)
    case .separator:
      return .separator
    }
  }
}

extension [MenuEntry] {
  /// The first entry, however deep, that `match` takes.
  fileprivate func find<Found>(_ match: (MenuEntry) -> Found?) -> Found? {
    for entry in self {
      if let found = match(entry) { return found }
      switch entry {
      case .group(let group): if let found = group.entries.find(match) { return found }
      case .submenu(let menu): if let found = menu.entries.find(match) { return found }
      default: break
      }
    }
    return nil
  }
}
