import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

extension Kit {
  /// A list of tags to type: a comma, Return or leaving the field makes one, and it grows by a line when they don't fit. A tag it
  /// already has isn't added again.
  ///
  ///     kit.tagInput("topics", Control(model, \.topics), label: "Topics")   // topics: TokenText = TokenText(tags: ["design"])
  public func tagInput(_ id: String, _ value: Control<TokenText>, label: String? = nil, placeholder: String? = nil, help: String? = nil,
                       error: String? = nil, isDisabled: Bool = false, width: CGFloat = 260, showsLabel: Bool = true,
                       keepsState: Bool = false) -> KitBox {
    tokenInput(id, TokenInputOptions(value) {
      $0.makeToken = { text, before in before.labels.contains(text) ? nil : InputToken(text) }
      $0.label = label
      $0.placeholder = placeholder
      $0.isDisabled = isDisabled
    }, help: help, error: error, width: width, showsLabel: showsLabel, keepsState: keepsState)
  }

  /// Text with tokens in it, like files in a prompt or people in a message. Its tokens are `theme.tag`.
  ///
  /// - Parameter lines: The fewest it's tall enough for, and the most before it scrolls.
  public func tokenInput(_ id: String, _ options: TokenInputOptions, help: String? = nil, error: String? = nil, lines: ClosedRange<Int> = 1...6,
                         width: CGFloat = 260, showsLabel: Bool = true, keepsState: Bool = false) -> KitBox {
    let field = keeper.field("\(id)/field", isDisabled: options.isDisabled, staysKept: keepsState)
    var options = options
    options.field = field.api.model
    let input = keeper.tokenInput("\(id)/input", options, staysKept: keepsState)
    let tag = theme.tag, text = theme.text, tagText = tag.draft.text?.value ?? theme.smallText
    let lineHeight = (tag.layout.height ?? 20) + 4, inset = max(2, ((theme.field.layout.height ?? LookTokens.standard.controlHeight) - lineHeight) / 2)
    let isLocked = input.state.isLocked, tokens = input.api.value.tokens
    // A little room after each, so two of them don't touch.
    let widths = tokens.map { token in
      min(width - 28, tag.layout.leading + labelWidth(token.label, tagText) + (isLocked ? tag.layout.leading : tag.layout.gap + 18)) + 4
    }
    let style = TextEditorStyle {
      $0.font = text.role
      $0.fontSizePt = text.size
      $0.drawsField = false
      $0.leadingInsetPt = theme.field.layout.leading - 12
      $0.lineHeightPt = lineHeight
      $0.verticalInsetPt = inset
    }
    let count = ui.lineCount(input.api.content.text, attachmentWidths: widths, width: width, style: style)
    let height = CGFloat(min(max(count, lines.lowerBound), lines.upperBound)) * lineHeight + inset * 2
    return fieldBox(field, label: showsLabel ? options.label : nil, help: help, error: error, isDisabled: options.isDisabled,
                    size: CGSize(width: width, height: height)) { [self] ctx, area in
      let radius = min(theme.fieldRadius, area.height / 2)
      ui.textEditor(input.part(\.control), frame: area, editing: input.api, attachmentWidths: widths, isMultiline: true, style: style,
                    background: { look in
        var state = look.state
        let ring = state.focus
        state.focus = Float(motion.eased(id, .focus, to: look.isFocused ? 1 : 0, theme.motions.toggle))
        var shown = theme.field.settled(ctx, state, ink: ctx.palette.textPrimary)
        shown.radius = radius
        ctx.withOpacity(shown.opacity) { theme.field.drawSurface(ctx, area, shown) }
        drawRing(area, amount: ring, radius: radius)
      }) { places in
        for (token, place) in zip(input.api.value.tokens, places) {
          let height = tag.layout.height ?? 20
          draw(ctx, token, of: input, in: CGRect(x: place.minX, y: place.midY - height / 2, width: place.width - 4, height: height), tagText)
        }
      }
    }
  }

  private func draw(_ ctx: RenderContext, _ token: InputToken, of input: ControlKeeper.TokenInputInstance, in frame: CGRect, _ text: TextStyle) {
    let style = theme.tag
    ui.part(input.part(\.token, token.id), frame: frame) { look in
      let shown = style.settled(ctx, look.state, on: input.state.isSelected(token.id) ? 1 : 0, ink: ctx.palette.textPrimary)
      ctx.withOpacity(shown.opacity * (token.status == .pending ? 0.6 : 1)) {
        style.drawSurface(ctx, frame, shown)
        let hasRemove = !input.state.isLocked, end = hasRemove ? style.layout.gap + 18 : style.layout.leading
        write(ctx, token.label, text, x: frame.minX + style.layout.leading, midY: frame.midY, shown.ink ?? ctx.palette.textPrimary,
              maxWidth: frame.width - style.layout.leading - end + 1)
        let button = CGRect(x: frame.maxX - 18, y: frame.midY - 8, width: 16, height: 16)
        ui.part(input.part(\.remove, token.id), frame: button) { look in
          let state = KitTokens.States.quiet.look(look.state)
          Surface.wash(ctx, button, radius: 5, state, theme.segments.wash(ctx))
          ctx.draw(theme.icons.clear, center: CGPoint(x: button.midX, y: button.midY), color: ctx.palette.textPrimary, opacity: state.ink)
        }
      }
    }
  }
}
