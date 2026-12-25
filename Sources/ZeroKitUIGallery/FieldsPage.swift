import CoreGraphics
import ZeroKitComponents
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// Fields whose control decides what an edit means: a code in boxes, and text with tokens in it. By themselves on the left, and
/// as the kit draws them on the right.
@MainActor final class FieldsPage {
  final class Model {
    var code = "", tags = TokenText(tags: ["Design", "Metal"])
    var entered: [String] = [], sent: [String] = []
  }

  let model = Model()
  let code: PrimitiveInstance<OTPInputOptions, OTPInputState, OTPInputApi, OTPInputSlots>
  let message: PrimitiveInstance<TokenInputOptions, TokenInputState, TokenInputApi, TokenInputSlots>
  private let ui: ZeroKitRenderer
  private let kit: Kit

  init(ui: ZeroKitRenderer) {
    self.ui = ui
    kit = Kit(ui: ui)
    let model = model
    code = otpInput.make(id: "code", host: ui.runtime, options: OTPInputOptions(Control(initial: "", onCommit: { code, _ in model.entered.append(code) })) {
      $0.length = 4
      $0.label = "Code"
    })
    message = tokenInput.make(
      id: "message", host: ui.runtime,
      options: TokenInputOptions(Control(initial: ["Explain ", .token(InputToken("routes.ts", value: "src/routes.ts", type: "file")), " please"])) {
        $0.label = "Message"
        $0.onSubmit = { value in model.sent.append(TokenCodec.standard.write(value)) }
      })
  }

  func render(_ draw: Draw) {
    draw.string("Code", x: 24, y: 66, muted: true)
    ui.textEditor(code.part(\.control), frame: CGRect(24, 80, 178, 44), editing: code.api, style: TextEditorStyle { $0.drawsText = false }) { _ in
      for (index, slot) in code.state.slots.enumerated() {
        ui.part(code.part(\.slot, "\(index)"), frame: CGRect(24 + CGFloat(index) * 46, 80, 40, 44)) { look in
          draw.fill(look.frame, slot.isActive ? draw.colors.accent : draw.colors.border, radius: 8)
          draw.fill(look.frame.insetBy(dx: 1.5, dy: 1.5), draw.colors.canvasBg, radius: 7)
          draw.string(slot.character.map(String.init) ?? (slot.showsCaret ? "|" : ""), x: look.frame.minX + 16, y: look.frame.midY)
        }
      }
    }

    draw.string("Message", x: 24, y: 152, muted: true)
    let tokens = message.api.value.tokens, widths = tokens.map { draw.width($0.label, size: ui.tokens.textSize) + 34 }
    ui.textEditor(message.part(\.control), frame: CGRect(24, 166, 300, 96), editing: message.api, attachmentWidths: widths, isMultiline: true,
                  style: TextEditorStyle { $0.lineHeightPt = 24 }) { places in
      for (token, place) in zip(message.api.value.tokens, places) {
        ui.part(message.part(\.token, token.id), frame: place.insetBy(dx: 2, dy: 1)) { look in
          draw.fill(look.frame, message.state.isSelected(token.id) ? draw.colors.accent : draw.colors.border, radius: 5)
          draw.string(token.label, x: look.frame.minX + 6, y: look.frame.midY)
          ui.part(message.part(\.remove, token.id), frame: CGRect(look.frame.maxX - 20, look.frame.minY, 20, look.frame.height)) {
            draw.string("x", x: $0.frame.minX + 6, y: $0.frame.midY - 1)
          }
        }
      }
    }

    kit.render(draw.ctx) {
      kit.draw(kit.column(.none) {
        kit.otpInput("f-code", Control(model, \.code), label: "Kit code", groups: [3, 3])
      }, in: CGRect(364, 60, 312, 80))
      let tags = kit.tagInput("f-tags", Control(model, \.tags), label: "Topics", placeholder: "Add a topic", width: 220)
      kit.draw(tags, in: CGRect(364, 150, tags.size.width, tags.size.height))
    }
  }
}
