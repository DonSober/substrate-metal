import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

struct MenuShape: Equatable {
  var title: String
  var isDisabled: Bool
  var items: [String]
}

@MainActor final class MenuSlot {
  typealias Instance = PrimitiveInstance<MenuOptions, MenuState, MenuApi, MenuSlots>
  let instance: Instance
  var shape: MenuShape
  var onAction: (String) -> Void = { _ in }

  init(_ instance: Instance, shape: MenuShape) {
    self.instance = instance
    self.shape = shape
  }
}

extension Kit {
  /// A button that opens a panel of menu items.
  public func menu(_ id: String, _ title: String, items: [MenuItem], variant: ButtonVariant = .standard,
                   isDisabled: Bool = false, keepsState: Bool = false,
                   onAction: @escaping (String) -> Void) -> KitBox {
    let signature = items.map { "\($0.key)|\($0.label)|\($0.isDisabled)|\($0.isDestructive)" }
    let shape = MenuShape(title: title, isDisabled: isDisabled, items: signature)
    let slot = touch(&menus, id, keep: keepsState) {
      var options = MenuOptions(items.map { .item($0) }, popup: PopupOptions(placement: PopupPlacement(side: .bottom, sideOffset: 4)))
      options.onAction = { [weak self] key, _ in self?.menus[id]?.value.onAction(key) }
      let instance = ZeroKitUI.menu.make(id: id, host: ui.runtime, options: options)
      return SlotBox(MenuSlot(instance, shape: shape)) { $0.instance.destroy() }
    }
    slot.value.onAction = onAction
    if slot.value.shape != shape {
      slot.value.shape = shape
      var options = MenuOptions(items.map { .item($0) }, popup: PopupOptions(placement: PopupPlacement(side: .bottom, sideOffset: 4)))
      options.onAction = { [weak self] key, _ in self?.menus[id]?.value.onAction(key) }
      slot.value.instance.setOptions(options)
    }
    let buttonStyle = resolvedButtonStyle(variant, nil)
    let width = max(ceil(labelWidth(title) + buttonStyle.padding * 2 + 14), 60)
    queue(PopupDraw(id: "menu/\(id)", order: 200) { [weak self] ctx, _ in
      guard let self, let instance = self.menus[id]?.value.instance else { return }
      self.drawMenu(instance, width: max(self.theme.panel.minWidth, 180))
    })
    return box(CGSize(width: width, height: buttonStyle.height)) { [weak self] frame, layer in
      guard let self, let ctx = self.ui.context else { return }
      let instance = slot.value.instance
      self.ui.part(instance.part(\.trigger, "", .init(label: title, isDisabled: isDisabled)), frame: frame) { look in
        self.drawButton(look, title: title, icon: nil, style: buttonStyle, layer: layer)
        // Caret.
        let caret = "⌄"
        Surface.label(ctx, caret, self.theme.text, x: frame.maxX - 15, in: frame,
                      color: self.color(.secondary, ctx), opacity: 0.8, layer: layer)
      }
    }
  }

  func drawMenu(_ instance: MenuSlot.Instance, width: CGFloat) {
    guard let ctx = ui.context else { return }
    let api = instance.api
    let inset: CGFloat = theme.panel.padding
    let rowHeight = theme.row.height
    for key in api.mounted {
      let entries = api.entries(in: key)
      let height = CGFloat(entries.count) * rowHeight + inset * 2
      guard let place = api.position(of: key, for: CGSize(width: width, height: height), inset: inset) else { continue }
      ui.part(instance.part(\.content, key), frame: place.frame, z: 200) { look in
        ctx.withOpacity(look.presence) {
          self.drawPanel(ctx, look.frame, layer: .glassChrome)
          var y = look.frame.minY + inset
          for entry in entries {
            let row = CGRect(x: look.frame.minX + inset, y: y, width: look.frame.width - inset * 2, height: rowHeight)
            switch entry {
            case .item(let item):
              self.menuRow(instance, item.key, item.label, row: row, shortcut: item.shortcut, destructive: item.isDestructive,
                           highlighted: api.isHighlighted(item.key), disabled: item.isDisabled)
            case .separator:
              self.ui.part(instance.part(\.separator, "\(key)-\(Int(y))"), frame: row) { _ in
                ctx.addRect(CGRect(x: row.minX + 4, y: row.midY, width: row.width - 8, height: 1), fill: ctx.palette.border,
                            layer: .glassChrome)
              }
            case .checkbox(let box):
              self.menuRow(instance, box.key, box.label, row: row, mark: api.isChecked(box.key) ? "✓" : nil,
                           highlighted: api.isHighlighted(box.key), disabled: box.isDisabled)
            case .submenu(let submenu):
              self.menuRow(instance, submenu.key, submenu.label, row: row, detail: "›",
                           highlighted: api.isHighlighted(submenu.key), disabled: submenu.isDisabled)
            case .radioGroup(let group):
              for item in group.items {
                let key = group.itemKey(item.key)
                self.menuRow(instance, key, item.label, row: row, mark: api.isChecked(key) ? "•" : nil,
                             highlighted: api.isHighlighted(key), disabled: item.isDisabled)
              }
            case .group(let group):
              for item in group.entries {
                if case .item(let menuItem) = item {
                  self.menuRow(instance, menuItem.key, menuItem.label, row: row,
                               highlighted: api.isHighlighted(menuItem.key), disabled: menuItem.isDisabled)
                }
              }
            }
            y += rowHeight
          }
        }
      }
    }
  }

  private func menuRow(_ instance: MenuSlot.Instance, _ key: String, _ label: String, row: CGRect, mark: String? = nil,
                       detail: String? = nil, shortcut: String? = nil, destructive: Bool = false,
                       highlighted: Bool, disabled: Bool) {
    guard let ctx = ui.context else { return }
    let colors = ctx.palette
    ui.part(instance.part(\.item, key), frame: row) { look in
      if highlighted {
        ctx.addRect(row, radiusPt: Float(theme.row.radius), fill: colors.accentSoft, layer: .glassChrome)
      }
      var x = row.minX + theme.row.padding
      if let mark {
        Surface.label(ctx, mark, theme.text, x: x, in: row, color: color(.primary, ctx), layer: .glassChrome)
        x += 16
      }
      let ink: Ink = destructive ? .danger : disabled ? .muted : .primary
      Surface.label(ctx, label, theme.text, x: x, in: row, color: color(ink, ctx), layer: .glassChrome)
      if let detail {
        Surface.label(ctx, detail, theme.text, x: row.maxX - 16, in: row, color: color(.muted, ctx), layer: .glassChrome)
      } else if let shortcut {
        let width = labelWidth(shortcut, theme.smallText)
        Surface.label(ctx, shortcut, theme.smallText, x: row.maxX - theme.row.padding - width, in: row,
                      color: color(.muted, ctx), layer: .glassChrome)
      }
    }
  }
}
