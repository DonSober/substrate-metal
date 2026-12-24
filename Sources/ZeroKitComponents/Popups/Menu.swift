import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

extension Kit {
  /// A button that opens a menu. `entries` may be items, checkboxes, groups, submenus and separators.
  ///
  /// - Parameter onAction: Told the key of an item that's chosen, after the item's own `onSelect`.
  public func menu(_ id: String, _ title: String, entries: [MenuEntry], variant: ButtonVariant = .standard, icon: Symbol? = nil,
                   isDisabled: Bool = false, keepsState: Bool = false, onAction: @escaping (String) -> Void = { _ in }) -> KitBox {
    var options = MenuOptions(entries, popup: PopupOptions(placement: below))
    options.onAction = { key, _ in onAction(key) }
    let control = keeper.menu(id, options, staysKept: keepsState)
    let face = ButtonFace(title: title, icon: icon, end: theme.icons.opens), style = theme[button: variant]
    float { [self] in drawMenu($0, $1, id, control) }
    return box(size(face, style)) { [self] frame, layer in
      ui.part(control.part(\.trigger, "", .init(label: title, isDisabled: isDisabled)), frame: frame) { drawButton($0, face, style, layer: layer) }
    }
  }

  /// A button that opens a menu of plain items.
  public func menu(_ id: String, _ title: String, items: [MenuItem], variant: ButtonVariant = .standard, icon: Symbol? = nil,
                   isDisabled: Bool = false, keepsState: Bool = false, onAction: @escaping (String) -> Void) -> KitBox {
    menu(id, title, entries: items.map { .item($0) }, variant: variant, icon: icon, isDisabled: isDisabled, keepsState: keepsState, onAction: onAction)
  }

  /// Where a popup opens from its button: under it, from its start.
  var below: PopupPlacement { PopupPlacement(side: .bottom, align: .start, sideOffset: theme.popupOffset.cg) }

  private func drawMenu(_ ctx: RenderContext, _ page: CGRect, _ id: String, _ control: ControlKeeper.MenuInstance) {
    let api = control.api, mounted = api.mounted
    // The root's panel remembers which submenus are still closing.
    let root = motion.panel(id)
    var keys = root?.submenus ?? []
    for key in mounted where !key.isEmpty && !keys.contains(key) { keys.append(key) }
    var showing: [String] = []
    for (depth, key) in ([""] + keys).enumerated() {
      let origin = key.isEmpty ? api.popup.anchorFrame : ui.runtime.part(control.part(\.item, key).ref)?.frame
      let shows = drawPanel(
        ctx, page, key.isEmpty ? id : "\(id)/\(key)", isOpen: mounted.contains(key), rows: rows(api.entries(in: key), in: key, api),
        highlighted: api.tree.highlighted(in: key), place: place(above: depth), origin: origin,
        position: { [self] in api.position(of: key, for: $0, inset: theme.panel.inset.cg) }, content: control.part(\.content, key)
      ) { row in row.isSeparator ? control.part(\.separator, row.id) : control.part(\.item, row.id) }
      if shows, !key.isEmpty { showing.append(key) }
    }
    motion.panel(id)?.submenus = showing
  }

  private func rows(_ entries: [MenuEntry], in menu: String, _ api: MenuApi, section: String? = nil) -> [PanelRow] {
    let icons = theme.icons
    var rows: [PanelRow] = []
    for (index, entry) in entries.enumerated() {
      switch entry {
      case .item(let item):
        rows.append(PanelRow(item.key, item.label, detail: item.shortcut, section: section, isEnabled: !item.isDisabled, isDestructive: item.isDestructive))
      case .checkbox(let box):
        rows.append(PanelRow(box.key, box.label, section: section, isEnabled: !box.isDisabled, mark: api.isChecked(box.key) ? icons.chosen : nil,
                             canBeMarked: true))
      case .radioGroup(let group):
        for item in group.items {
          let key = group.itemKey(item.key)
          rows.append(PanelRow(key, item.label, section: group.label ?? section, isEnabled: !item.isDisabled,
                               mark: api.isChecked(key) ? icons.chosen : nil, canBeMarked: true))
        }
      case .group(let group):
        rows += self.rows(group.entries, in: "\(menu)/\(group.key)", api, section: group.label ?? section)
      case .submenu(let submenu):
        rows.append(PanelRow(submenu.key, submenu.label, section: section, isEnabled: !submenu.isDisabled, end: icons.submenu))
      case .separator:
        rows.append(PanelRow("\(menu)/line-\(index)", isSeparator: true))
      }
    }
    return rows
  }
}
