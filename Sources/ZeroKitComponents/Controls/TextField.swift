import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

extension Kit {
  /// A text field with a label, help and an error message. `isSearch` draws the search capsule.
  public func textField(_ id: String, _ value: Control<String>, label: String? = nil, placeholder: String? = nil,
                        help: String? = nil, error: String? = nil, isSearch: Bool = false, isDisabled: Bool = false,
                        width: CGFloat = 200, showsLabel: Bool = true, keepsState: Bool = false) -> KitBox {
    let field = keeper.field("\(id)/field", isDisabled: isDisabled, staysKept: keepsState), model = field.api.model
    let input = keeper.input("\(id)/input", value, label: label, placeholder: placeholder, isSearch: isSearch, isDisabled: isDisabled,
                             field: model, staysKept: keepsState)
    model.setErrors(error.map { [$0] } ?? [])

    let name = showsLabel ? label : nil, note = error ?? help
    let gap: CGFloat = 5, nameHeight: CGFloat = name == nil ? 0 : 16 + gap
    let height = theme.fieldHeight.cg
    let lines = note.flatMap { note in ui.context.map { $0.atlas.layout(Paragraph(note, theme.smallText), widthPt: width) } }
    let size = CGSize(width: width, height: nameHeight + height + (lines.map { gap + $0.size.height } ?? 0))
    return box(size) { [self] frame, layer in
      guard let ctx = ui.context else { return }
      let area = CGRect(x: frame.minX, y: frame.minY + nameHeight, width: frame.width, height: height)
      let dimmed = theme.fieldStates.look(PartState(isDisabled: isDisabled)).opacity
      ui.part(field.part(\.root), frame: frame) { _ in
        if let name {
          let line = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: 16)
          ui.part(field.part(\.label), frame: line) { _ in
            write(ctx, name, theme.smallText, x: line.minX, midY: line.midY, ctx.palette.textSecondary, opacity: dimmed, layer: layer)
          }
        }
        ui.part(input.part(\.root), frame: area) { _ in drawInput(id, input, in: area, isSearch: isSearch, layer: layer) }
        guard let lines else { return }
        let below = CGRect(x: frame.minX, y: area.maxY + gap, width: frame.width, height: lines.size.height)
        ui.part(error == nil ? field.part(\.description) : field.part(\.error, "", .init()), frame: below) { _ in
          ctx.drawParagraph(lines, xPt: Float(below.minX), yPt: Float(below.minY), color: color(error == nil ? .muted : .danger, ctx),
                            opacity: dimmed, layer: layer)
        }
      }
    }
  }

  private func drawInput(_ id: String, _ input: ControlKeeper.InputInstance, in area: CGRect, isSearch: Bool, layer: RenderLayer) {
    guard let ctx = ui.context else { return }
    let padding = theme.fieldPadding.cg, text = theme.text, icons = theme.icons
    let radius = isSearch ? area.height / 2 : min(theme.fieldRadius.cg, area.height / 2)
    let hasClear = input.state.isFilled && !input.state.isLocked
    let style = TextEditorStyle {
      $0.font = text.role
      $0.fontSizePt = text.size
      $0.drawsField = false
      $0.radiusPt = Float(radius)
      // The editor keeps 12 of its own.
      $0.leadingInsetPt = padding - 12 + (isSearch ? icons.search.size + 7 : 0)
    }
    ui.textEditor(input.part(\.control), frame: area, text: input.api.value, trailingInsetPt: hasClear ? 24 : 0, layer: layer, style: style,
                  background: { look in
      var state = look.state
      let ring = state.focus
      state.focus = Float(motion.eased(id, .focus, to: look.isFocused ? 1 : 0, theme.motions.toggle))
      let shown = theme.fieldStates.look(state)
      drawWell(ctx, area, radius: radius, look: shown, border: state.isInvalid ? ctx.palette.danger : ctx.palette.border, layer: layer)
      if isSearch {
        ctx.draw(icons.search, center: CGPoint(x: area.minX + padding + icons.search.size / 2, y: area.midY), color: ctx.palette.textMuted,
                 opacity: shown.opacity, layer: layer)
      }
      drawRing(area, amount: ring, radius: radius, layer: layer)
    }) { input.api.setText($0) }
    if hasClear {
      let clear = CGRect(x: area.maxX - 26, y: area.midY - 10, width: 20, height: 20)
      ui.part(input.part(\.clear), frame: clear) { look in
        let state = KitTokens.States.quiet.look(look.state)
        Surface.wash(ctx, clear, radius: clear.height / 2, state, theme.segments.wash(ctx), layer: layer)
        ctx.draw(icons.clear, center: CGPoint(x: clear.midX, y: clear.midY), color: ctx.palette.textPrimary, opacity: state.ink, layer: layer)
      }
    }
  }
}
