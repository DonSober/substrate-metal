import CoreGraphics
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// Paragraphs: the ways lines break, side by side in columns whose edge can be dragged, other languages, text cut
/// short, and boxes that fit the text in them.
@MainActor final class TextPage {
  private let ui: ZeroKitRenderer
  let panels: PrimitiveInstance<ResizableOptions, ResizableState, ResizableApi, ResizableSlots>

  private static let group = CGRect(24, 62, 648, 446)
  private static let gap: CGFloat = 20
  private static let heading = "Reminders are sent on the morning they are due"
  private static let body = """
    When a payment arrives we match it to the oldest open invoice for that client, and carry what’s left over to the next \
    one that’s due.
    """
  private static let modes: [(name: String, wrap: TextWrap)] = [("wrap", .wrap), ("balance", .balance), ("pretty", .pretty)]
  private static let others: [(name: String, text: String, lines: Int)] = [
    ("Arabic", "كل ما تغيره هنا يحفظ على هذا الجهاز أولا ثم يرسل إلى بقية فريقك.", 0),
    ("Japanese", "ここで変更した内容は、まずこのMacに保存され、その後チームに送信されます。", 0),
    ("maxLines: 2", "Deleting a client removes their contact details, but it keeps the invoices you have already sent.", 2),
  ]

  /// What the boxes at the bottom hold.
  private enum Piece {
    case text(ParagraphLayout, String, muted: Bool)
    case dot
    case card
  }

  init(ui: ZeroKitRenderer) {
    self.ui = ui
    panels = resizable.make(id: "columns", host: ui.runtime, options: ResizableOptions(
      panels: [.init("text", minSize: .percent(72), handleLabel: "Resize columns"), .init("room", minSize: .percent(2))],
      layout: Control(initial: [72, 28])))
    panels.api.setSpace(ResizableLayout.space(for: 2, in: Self.group, .horizontal, handleSize: 2))
  }

  func render(_ draw: Draw) {
    let frames = panels.api.frames(in: Self.group, handleSize: 2), text = frames.panels[0]
    ui.part(panels.part(\.root), frame: Self.group) { _ in
      ui.part(panels.part(\.panel, "text"), frame: text) { _ in renderColumns(draw, text) }
      ui.part(panels.part(\.panel, "room"), frame: frames.panels[1]) { _ in }
      ui.part(panels.part(\.handle, "text"), frame: frames.hits[0]) { look in
        let isLit = look.isHovered || look.isPressed || look.showsFocus, handle = frames.handles[0]
        draw.fill(isLit ? handle.insetBy(dx: -1, dy: 0) : handle, isLit ? draw.colors.accent : draw.colors.borderStrong)
      }
    }
  }

  private func renderColumns(_ draw: Draw, _ area: CGRect) {
    let width = ((area.width - Self.gap * 3) / 3).rounded(.down)
    var bottom: CGFloat = 0
    for (index, mode) in Self.modes.enumerated() {
      let x = area.minX + CGFloat(index) * (width + Self.gap)
      draw.string(mode.name, x: x, y: area.minY + 8, muted: true)
      var y = area.minY + 22
      y += paragraph(draw, Paragraph(Self.heading, role: .semibold, sizePt: 15, wrap: mode.wrap), "\(mode.name)-heading", CGPoint(x: x, y: y), width) + 4
      y += paragraph(draw, Paragraph(Self.body, wrap: mode.wrap), mode.name, CGPoint(x: x, y: y), width)
      bottom = max(bottom, y)
    }
    var y = bottom + 20
    for (index, other) in Self.others.enumerated() {
      let x = area.minX + CGFloat(index) * (width + Self.gap)
      draw.string(other.name, x: x, y: y, muted: true)
      bottom = max(bottom, y + 14 + paragraph(draw, Paragraph(other.text, maxLines: other.lines), other.name, CGPoint(x: x, y: y + 14), width))
    }
    y = bottom + 20
    draw.string("A box as wide as its text, and one that fills the rest", x: area.minX, y: y, muted: true)
    renderBoxes(draw, CGPoint(x: area.minX, y: y + 14), area.width - Self.gap)
  }

  /// A paragraph VoiceOver reads, in a column tinted as wide as it is. Returns its height.
  private func paragraph(_ draw: Draw, _ paragraph: Paragraph, _ key: String, _ at: CGPoint, _ width: CGFloat) -> CGFloat {
    let layout = draw.ctx.atlas.layout(paragraph, widthPt: width)
    let frame = CGRect(x: at.x, y: at.y, width: width, height: layout.size.height)
    ui.part(draw.area.part(\.text, key, paragraph.text), frame: frame) { _ in
      draw.fill(frame, draw.colors.surfaceSubtle)
      draw.ctx.drawParagraph(layout, xPt: Float(at.x), yPt: Float(at.y), widthPt: width, color: draw.colors.textPrimary)
    }
    return layout.size.height
  }

  private func renderBoxes(_ draw: Draw, _ at: CGPoint, _ width: CGFloat) {
    let atlas = draw.ctx.atlas
    func text(_ string: String, _ role: FontRole = .regular, muted: Bool = false) -> Box<Piece> {
      Box(Paragraph(string, role: role, wrap: role == .regular ? .pretty : .balance), atlas) { .text($0, string, muted: muted) }
    }
    func card(_ title: String, _ body: String, _ width: BoxLength) -> Box<Piece> {
      Box(.row, gap: 10, align: .start, [
        Box(.dot, size: CGSize(width: 8, height: 18)),
        Box(.column, gap: 2, align: .start, [text(title, .medium), text(body, muted: true)]),
      ], in: .card).padding(x: 12, y: 9).sized(width: width)
    }
    let row = Box(.row, gap: 10, align: .start, [
      card("Payment matched", "Applied to invoice 1042.", .hug),
      card("Reminder sent this morning", "We stop as soon as the invoice is paid, and tell you when it is.", .fill),
    ]).fitted(to: width)
    row.place(in: CGRect(origin: at, size: row.size)) { piece, frame in
      switch piece {
      case .card: draw.panel(frame)
      case .dot: draw.fill(CGRect(x: frame.minX, y: frame.midY - 4, width: 8, height: 8), draw.colors.accent, radius: 4)
      case .text(let lines, let string, let muted):
        ui.part(draw.area.part(\.text, "box-\(string)", string), frame: frame) { _ in
          draw.ctx.drawParagraph(lines, xPt: Float(frame.minX), yPt: Float(frame.minY), widthPt: frame.width,
                                 color: muted ? draw.colors.textMuted : draw.colors.textPrimary)
        }
      }
    }
  }
}
