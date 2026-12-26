import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

extension Kit {
  /// A text field that filters a list as you type, to choose one from. `value` is the chosen key, or empty.
  public func combobox(_ id: String, _ value: Control<String>, _ options: [SelectOption], label: String? = nil, placeholder: String? = nil,
                       isDisabled: Bool = false, width: CGFloat = 180, keepsState: Bool = false) -> KitBox {
    let entries = options.map { ListEntry.item(ListItem($0.key, label: $0.title, isDisabled: $0.isDisabled)) }
    let control = keeper.combobox(id, ComboboxOptions(entries, value: value.selection) {
      $0.label = label
      $0.placeholder = placeholder
      $0.isDisabled = isDisabled
      $0.autoHighlight = .always
      $0.popup = PopupOptions(placement: below)
    }, staysKept: keepsState)
    let api = control.api, text = theme.text, height = theme.field.layout.height ?? LookTokens.standard.controlHeight
    let field = box(CGSize(width: width, height: height), as: .control("Combobox"), look: .style(theme.field), part: control.part(\.root)) { [self] ctx, frame in
      ui.part(control.part(\.root), frame: frame) { _ in
        let style = TextEditorStyle {
          $0.font = text.role
          $0.fontSizePt = text.size
          $0.drawsField = false
          // The editor keeps 12 of its own.
          $0.leadingInsetPt = theme.field.layout.leading - 12
        }
        ui.textEditor(control.part(\.input), frame: frame, text: api.text, trailingInsetPt: 22, style: style, background: { look in
          let now = theme.field.settled(ctx, look.state, ink: ctx.palette.textPrimary)
          ctx.withOpacity(now.opacity) { theme.field.drawSurface(ctx, frame, now) }
          drawRing(frame, amount: look.state.focus, radius: now.radius)
        }) { api.setText($0) }
        let arrow = CGRect(x: frame.maxX - 26, y: frame.midY - 10, width: 20, height: 20)
        ui.part(control.part(\.trigger), frame: arrow) { _ in
          ctx.draw(theme.icons.opens, center: CGPoint(x: arrow.midX, y: arrow.midY), color: ctx.palette.textMuted)
        }
      }
    }
    return attached(field) { [self] _, _ in
      let rows = api.entries.flatMap { entry -> [PanelRow] in
        guard case .item(let item) = entry else { return [] }
        return [PanelRow(item.key, item.label, isEnabled: !item.isDisabled, mark: api.isSelected(item.key) ? theme.icons.chosen : nil, canBeMarked: true)]
      }
      list(id, isOpen: api.popup.state.isMounted, rows: rows, highlighted: control.state.highlighted, minWidth: width,
           origin: api.popup.anchorFrame, position: { api.popup.position(for: $0) }, content: control.part(\.content)) { control.part(\.item, $0.id) }
    }
  }
}
