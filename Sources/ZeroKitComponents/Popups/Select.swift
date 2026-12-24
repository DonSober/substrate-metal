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

extension Kit {
  /// A button that shows one choice and opens a list to change it.
  public func select(_ id: String, _ value: Control<String>, _ options: [SelectOption], label: String? = nil,
                     placeholder: String? = nil, isDisabled: Bool = false, width: CGFloat = 180,
                     keepsState: Bool = false) -> KitBox {
    let entries = options.map { ListEntry.item(ListItem($0.key, label: $0.title, isDisabled: $0.isDisabled)) }
    let control = keeper.select(id, SelectOptions(entries, value: value.selection) {
      $0.label = label
      $0.placeholder = placeholder
      $0.isDisabled = isDisabled
      $0.popup = PopupOptions(placement: below)
    }, staysKept: keepsState)
    float { [self] ctx, page in
      let api = control.api
      let rows = options.map { option in
        PanelRow(option.key, option.title, isEnabled: !option.isDisabled, mark: api.isSelected(option.key) ? theme.icons.chosen : nil, canBeMarked: true)
      }
      drawPanel(ctx, page, id, isOpen: api.popup.state.isMounted, rows: rows, highlighted: control.state.highlighted, minWidth: width,
                place: place(), origin: api.popup.anchorFrame, position: { api.position(for: $0) }, content: control.part(\.content, "")
      ) { control.part(\.item, $0.id) }
    }
    return box(CGSize(width: width, height: theme.fieldHeight.cg)) { [self] frame, layer in
      ui.part(control.part(\.trigger, "", .init(label: label, isDisabled: isDisabled)), frame: frame) { visuals in
        guard let ctx = ui.context else { return }
        let state = visuals.state, look = theme.fieldStates.look(state), colors = ctx.palette
        let radius = min(theme.fieldRadius.cg, frame.height / 2), padding = theme.fieldPadding.cg, icon = theme.icons.opens
        drawWell(ctx, frame, radius: radius, look: look, border: state.isInvalid ? colors.danger : colors.border, layer: layer)
        drawRing(frame, amount: state.focus, radius: radius, layer: layer)
        write(ctx, control.api.text, theme.text, x: frame.minX + padding, midY: frame.midY,
              control.api.showsPlaceholder ? colors.textMuted : colors.textPrimary, opacity: look.opacity,
              maxWidth: frame.width - 2 * padding - icon.size - 6, layer: layer)
        ctx.draw(icon, center: CGPoint(x: frame.maxX - padding - icon.size / 2, y: frame.midY), color: colors.textMuted, opacity: look.opacity,
                 layer: layer)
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
