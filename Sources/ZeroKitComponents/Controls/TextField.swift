import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

extension Kit {
  /// A text field with a label, help and an error message. `isSearch` draws the search capsule. More than one of `lines`
  /// makes it a text area, where Return starts a new line.
  public func textField(_ id: String, _ value: Control<String>, label: String? = nil, placeholder: String? = nil,
                        help: String? = nil, error: String? = nil, isSearch: Bool = false, isDisabled: Bool = false,
                        lines rows: Int = 1, width: CGFloat = 200, showsLabel: Bool = true, keepsState: Bool = false) -> KitBox {
    let field = keeper.field("\(id)/field", isDisabled: isDisabled, staysKept: keepsState), model = field.api.model
    let input = keeper.input("\(id)/input", value, label: label, placeholder: placeholder, isSearch: isSearch, isDisabled: isDisabled,
                             field: model, staysKept: keepsState)
    let isMultiline = rows > 1, height = isMultiline ? CGFloat(rows) * 18 + 16 : theme.field.layout.height ?? LookTokens.standard.controlHeight
    return fieldBox(field, label: showsLabel ? label : nil, help: help, error: error, isDisabled: isDisabled,
                    size: CGSize(width: width, height: height)) { [self] ctx, area in
      ui.part(input.part(\.root), frame: area) { _ in drawInput(ctx, id, input, in: area, isSearch: isSearch, isMultiline: isMultiline) }
    }
  }

  /// A control of any kind with its name over it, and its help or its error under it.
  func fieldBox(_ field: ControlKeeper.FieldInstance, label name: String?, help: String?, error: String?, isDisabled: Bool, size: CGSize,
                _ draw: @escaping @MainActor (RenderContext, CGRect) -> Void) -> KitBox {
    field.api.model.setErrors(error.map { [$0] } ?? [])
    let note = error ?? help, width = size.width
    let gap: CGFloat = 5, nameHeight: CGFloat = name == nil ? 0 : 16 + gap
    let lines = note.flatMap { note in ui.context.map { $0.atlas.layout(Paragraph(note, theme.smallText), widthPt: width) } }
    return box(CGSize(width: width, height: nameHeight + size.height + (lines.map { gap + $0.size.height } ?? 0)), as: .control("Field"),
               look: .style(theme.field), part: field.part(\.root)) { [self] ctx, frame in
      let area = CGRect(x: frame.minX, y: frame.minY + nameHeight, width: frame.width, height: size.height)
      let dimmed = theme.field.settled(ctx, PartState(isDisabled: isDisabled), ink: .zero).opacity
      ui.part(field.part(\.root), frame: frame) { _ in
        if let name {
          let line = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: 16)
          ui.part(field.part(\.label), frame: line) { _ in
            ui.says(name)
            write(ctx, name, theme.smallText, x: line.minX, midY: line.midY, ctx.palette.textSecondary, opacity: dimmed)
          }
        }
        draw(ctx, area)
        guard let lines else { return }
        let below = CGRect(x: frame.minX, y: area.maxY + gap, width: frame.width, height: lines.size.height)
        ui.part(error == nil ? field.part(\.description) : field.part(\.error, "", .init()), frame: below) { _ in
          if let note { ui.says(note) }
          ctx.drawParagraph(lines, xPt: Float(below.minX), yPt: Float(below.minY), color: color(error == nil ? .muted : .danger, ctx),
                            opacity: dimmed)
        }
      }
    }
  }

  private func drawInput(_ ctx: RenderContext, _ id: String, _ input: ControlKeeper.InputInstance, in area: CGRect, isSearch: Bool,
                         isMultiline: Bool) {
    let padding = theme.field.layout.leading, text = theme.text, icons = theme.icons
    let radius = isSearch ? area.height / 2 : min(theme.fieldRadius, area.height / 2)
    let hasClear = !isMultiline && input.state.isFilled && !input.state.isLocked
    let style = TextEditorStyle {
      $0.font = text.role
      $0.fontSizePt = text.size
      $0.drawsField = false
      $0.radiusPt = Float(radius)
      // The editor keeps 12 of its own.
      $0.leadingInsetPt = padding - 12 + (isSearch ? icons.search.size + 7 : 0)
    }
    ui.textEditor(input.part(\.control), frame: area, text: input.api.value, isMultiline: isMultiline, trailingInsetPt: hasClear ? 24 : 0, style: style,
                  background: { look in
      var state = look.state
      let ring = state.focus
      state.focus = Float(motion.eased(id, .focus, to: look.isFocused ? 1 : 0, theme.motions.toggle))
      var shown = theme.field.settled(ctx, state, ink: ctx.palette.textPrimary)
      shown.radius = radius
      ctx.withOpacity(shown.opacity) { theme.field.drawSurface(ctx, area, shown) }
      if isSearch {
        ctx.draw(icons.search, center: CGPoint(x: area.minX + padding + icons.search.size / 2, y: area.midY), color: ctx.palette.textMuted,
                 opacity: shown.opacity)
      }
      drawRing(area, amount: ring, radius: radius)
    }) { input.api.setText($0) }
    if hasClear {
      let clear = CGRect(x: area.maxX - 26, y: area.midY - 10, width: 20, height: 20)
      ui.part(input.part(\.clear), frame: clear) { look in
        let state = KitTokens.States.quiet.look(look.state)
        Surface.wash(ctx, clear, radius: clear.height / 2, state, theme.segments.wash(ctx))
        ctx.draw(icons.clear, center: CGPoint(x: clear.midX, y: clear.midY), color: ctx.palette.textPrimary, opacity: state.ink)
      }
    }
  }
}
