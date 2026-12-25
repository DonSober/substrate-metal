import CoreGraphics
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUI
import ZeroKitUIAdapter

extension Kit {
  /// A one-time code, one box for each character. `onCommit` on `value` runs once it's whole. Its boxes are `theme.codeSlot`.
  ///
  /// - Parameter groups: How many boxes go together, like `[3, 3]`, with a dash between. They say how long the code is.
  public func otpInput(_ id: String, _ value: Control<String>, label: String? = nil, groups: [Int] = [6], pattern: OTPPattern = .digits,
                       help: String? = nil, error: String? = nil, isDisabled: Bool = false, showsLabel: Bool = true,
                       keepsState: Bool = false) -> KitBox {
    let field = keeper.field("\(id)/field", isDisabled: isDisabled, staysKept: keepsState)
    let input = keeper.otpInput("\(id)/input", OTPInputOptions(value) {
      $0.length = groups.reduce(0, +)
      $0.pattern = pattern
      $0.label = label
      $0.isDisabled = isDisabled
      $0.field = field.api.model
    }, staysKept: keepsState)
    let style = theme.codeSlot, slot = CGSize(width: style.layout.width ?? 36, height: style.layout.height ?? 42), gap = style.layout.gap
    let dash: CGFloat = 8
    let ends = groups.reduce(into: [Int]()) { $0.append(($0.last ?? 0) + $1) }.dropLast()
    let width = CGFloat(input.state.length) * (slot.width + gap) - gap + CGFloat(ends.count) * (dash + gap)
    return fieldBox(field, label: showsLabel ? label : nil, help: help, error: error, isDisabled: isDisabled,
                    size: CGSize(width: width, height: slot.height)) { [self] ctx, area in
      ui.textEditor(input.part(\.control), frame: area, editing: input.api, style: TextEditorStyle { $0.drawsText = false }) { _ in
        var x = area.minX
        for (index, content) in input.state.slots.enumerated() {
          if ends.contains(index) {
            ctx.addRect(CGRect(x: x, y: area.midY - 0.75, width: dash, height: 1.5), radiusPt: 0.75, fill: ctx.palette.textMuted)
            x += dash + gap
          }
          let frame = CGRect(origin: CGPoint(x: x, y: area.minY), size: slot)
          ui.part(input.part(\.slot, "\(index)"), frame: frame) { _ in
            draw(ctx, content, in: frame, id: "\(id)/\(index)", isDisabled: input.state.isDisabled, isInvalid: error != nil)
          }
          x += slot.width + gap
        }
      }
    }
  }

  private func draw(_ ctx: RenderContext, _ slot: OTPInputState.Slot, in frame: CGRect, id: String, isDisabled: Bool, isInvalid: Bool) {
    var state = PartState(isDisabled: isDisabled)
    state.isInvalid = isInvalid
    state.focus = Float(motion.eased(id, .focus, to: slot.isActive ? 1 : 0, theme.motions.toggle))
    let style = theme.codeSlot, look = style.settled(ctx, state, ink: ctx.palette.textPrimary)
    ctx.withOpacity(look.opacity) {
      style.drawSurface(ctx, frame, look)
      if let character = slot.character {
        let text = style.draft.text?.value ?? theme.titleText, letter = String(character)
        write(ctx, letter, text, x: frame.midX - labelWidth(letter, text) / 2, midY: frame.midY, look.ink ?? ctx.palette.textPrimary)
      } else if slot.showsCaret {
        ctx.addRect(CGRect(x: frame.midX - 0.875, y: frame.midY - 9, width: 1.75, height: 18), radiusPt: 0.8, fill: ctx.palette.accent)
      }
    }
    drawRing(frame, amount: state.focus, radius: min(look.radius, frame.height / 2))
  }
}
