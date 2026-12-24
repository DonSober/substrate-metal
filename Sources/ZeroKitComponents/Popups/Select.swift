import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

public struct SelectOption: Hashable, Sendable {
  public var key: String
  public var title: String
  public var isDisabled: Bool

  public init(_ key: String, _ title: String? = nil, isDisabled: Bool = false) {
    self.key = key
    self.title = title ?? key
    self.isDisabled = isDisabled
  }
}

struct SelectShape: Equatable {
  var items: [String]
  var label: String?
  var placeholder: String?
  var isDisabled: Bool
}

@MainActor final class SelectSlot {
  typealias Instance = PrimitiveInstance<SelectOptions, SelectState, SelectApi, SelectSlots>
  let instance: Instance
  var shape: SelectShape

  init(_ instance: Instance, shape: SelectShape) {
    self.instance = instance
    self.shape = shape
  }
}

extension Kit {
  func selection(_ source: Control<String>) -> Control<[String]> {
    if let current = source.value {
      return Control(get: {
        let value = source.value ?? ""
        return value.isEmpty ? [] : [value]
      }, set: { values, details in
        source.onChange?(values.first ?? "", details)
      }, onCommit: { values, details in
        source.onCommit?(values.first ?? "", details)
      })
    }
    return Control(initial: source.initial.isEmpty ? [] : [source.initial], onChange: { values, details in
      source.onChange?(values.first ?? "", details)
    }, onCommit: { values, details in
      source.onCommit?(values.first ?? "", details)
    })
  }

  /// A button that shows one choice and opens a list to change it.
  public func select(_ id: String, _ value: Control<String>, _ options: [SelectOption], label: String? = nil,
                     placeholder: String? = nil, isDisabled: Bool = false, width: CGFloat = 180,
                     keepsState: Bool = false) -> KitBox {
    let shape = SelectShape(items: options.map { "\($0.key)|\($0.title)|\($0.isDisabled)" }, label: label,
                            placeholder: placeholder, isDisabled: isDisabled)
    let entries = options.map { ListEntry.item(ListItem($0.key, label: $0.title, isDisabled: $0.isDisabled)) }
    let mapped = selection(value)
    let slot = touch(&selects, id, keep: keepsState) {
      let selectOptions = SelectOptions(entries, value: mapped, {
        $0.label = label
        $0.placeholder = placeholder
        $0.isDisabled = isDisabled
        $0.popup = PopupOptions(placement: PopupPlacement(side: .bottom, sideOffset: 4))
      })
      let instance = ZeroKitUI.select.make(id: id, host: ui.runtime, options: selectOptions)
      return SlotBox(SelectSlot(instance, shape: shape)) { $0.instance.destroy() }
    }
    if slot.value.shape != shape {
      slot.value.shape = shape
      let selectOptions = SelectOptions(entries, value: mapped, {
        $0.label = label
        $0.placeholder = placeholder
        $0.isDisabled = isDisabled
        $0.popup = PopupOptions(placement: PopupPlacement(side: .bottom, sideOffset: 4))
      })
      slot.value.instance.setOptions(selectOptions)
    }
    let field = theme.field
    queue(PopupDraw(id: "select/\(id)", order: 200) { [weak self] ctx, _ in
      guard let self, let slot = self.selects[id]?.value else { return }
      let instance = slot.instance
      guard instance.api.popup.state.isMounted else { return }
      let api = instance.api
      let rowHeight = self.theme.row.height
      let inset = self.theme.panel.padding
      let keys = api.listbox.visibleKeys
      let height = CGFloat(max(1, keys.count)) * rowHeight + inset * 2
      guard let place = api.position(for: CGSize(width: max(width, 140), height: height)) else { return }
      self.ui.part(instance.part(\.content, ""), frame: place.frame, z: 200) { look in
        ctx.withOpacity(look.presence) {
          self.drawPanel(ctx, look.frame, layer: .glassChrome)
          let colors = ctx.palette
          if api.isEmpty && keys.isEmpty {
            let row = CGRect(x: look.frame.minX + inset, y: look.frame.minY + inset,
                             width: look.frame.width - inset * 2, height: rowHeight)
            Surface.label(ctx, "No results", self.theme.text, x: row.minX + self.theme.row.padding, in: row,
                          color: self.color(.muted, ctx), layer: .glassChrome)
            return
          }
          var y = look.frame.minY + inset
          for key in keys {
            let row = CGRect(x: look.frame.minX + inset, y: y, width: look.frame.width - inset * 2, height: rowHeight)
            let label = api.entries.compactMap { entry -> String? in
              switch entry {
              case .item(let item): return item.key == key ? (item.label ?? key) : nil
              case .group(let group): return group.items.first { $0.key == key }.map { $0.label ?? key }
              case .separator: return nil
              }
            }.first ?? key
            self.ui.part(instance.part(\.item, key), frame: row) { itemLook in
              if api.isHighlighted(key) {
                ctx.addRect(row, radiusPt: Float(self.theme.row.radius), fill: colors.accentSoft, layer: .glassChrome)
              }
              let color = self.color(itemLook.isDisabled ? .muted : .primary, ctx)
              Surface.label(ctx, label, self.theme.text, x: row.minX + self.theme.row.padding, in: row, color: color,
                            layer: .glassChrome)
              if api.isSelected(key) {
                Surface.label(ctx, "✓", self.theme.text, x: row.maxX - 18, in: row, color: self.color(.primary, ctx),
                              layer: .glassChrome)
              }
            }
            y += rowHeight
          }
        }
      }
    })
    return box(CGSize(width: width, height: field.height)) { [weak self] frame, layer in
      guard let self, let ctx = self.ui.context else { return }
      let instance = slot.value.instance
      self.ui.part(instance.part(\.trigger, "", .init(label: label, isDisabled: isDisabled)), frame: frame) { look in
        let state = look.state
        let radius = self.theme.field.radius
        self.drawFieldBackground(ctx, frame, state: state, radius: radius, layer: layer)
        let color = self.color(look.isDisabled ? .muted : instance.api.showsPlaceholder ? .muted : .primary, ctx)
        Surface.label(ctx, instance.api.text, self.theme.text, x: frame.minX + field.padding, in: frame, color: color,
                      layer: layer)
        Surface.label(ctx, "⌄", self.theme.text, x: frame.maxX - 18, in: frame, color: self.color(.muted, ctx), layer: layer)
        self.drawRing(ctx, frame, amount: state.focus, radius: radius, layer: layer)
      }
    }
  }

  /// A select whose options are strings, each its own key and label.
  public func select(_ id: String, _ value: Control<String>, _ options: [String], label: String? = nil,
                     placeholder: String? = nil, isDisabled: Bool = false, width: CGFloat = 180,
                     keepsState: Bool = false) -> KitBox {
    select(id, value, options.map { SelectOption($0) }, label: label, placeholder: placeholder, isDisabled: isDisabled,
           width: width, keepsState: keepsState)
  }

  /// A select from any list of items, with a closure giving each one's text (used as key and label).
  public func select<Item>(_ id: String, _ value: Control<String>, _ items: [Item], label: String? = nil,
                           placeholder: String? = nil, isDisabled: Bool = false, width: CGFloat = 180,
                           keepsState: Bool = false, display: (Item) -> String) -> KitBox {
    select(id, value, items.map { SelectOption(display($0)) }, label: label, placeholder: placeholder,
           isDisabled: isDisabled, width: width, keepsState: keepsState)
  }
}
