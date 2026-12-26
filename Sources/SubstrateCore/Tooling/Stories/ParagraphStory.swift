import CoreGraphics
import Foundation
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUIAdapter

/// Text over several lines, as ZeroKit sets it, beside the same text with each line simply filled. What the wrapping weighs is
/// tuned here, for every paragraph in the app.
@MainActor
final class ParagraphStory: ComponentStory {
  let info = StoryInfo(id: "paragraph", name: "Paragraph", tier: .primitive,
                       description: "Text broken into lines where it reads best, beside the same text wrapped plainly.")
  private static let texts = [
    (name: "Email", text: """
      Hi Maya, this is a reminder that invoice 1042 for $620.00 was due on the 3rd of December. If you’ve already sent the \
      payment, thank you, and you can ignore this. If not, the link below takes you to a page where you can pay by card or bank \
      transfer. Reply to this email if anything on the invoice looks wrong, and we’ll sort it out before the end of the week.
      """),
    (name: "Help", text: """
      When a payment arrives we match it to the oldest open invoice for that client, and carry what’s left over to the next one \
      that’s due.
      """),
    (name: "Names", text: """
      Juniper Supply moved from 48 Penn Avenue to a larger studio on Harbor Street in March. Dr. Chen signs for anything over \
      $5,000, and Mr. Alvarez in accounts answers most questions within 2 days.
      """),
  ]
  /// What the boxes on the stage hold.
  private enum Piece {
    case column
    case name(ParagraphLayout)
    case text(ParagraphLayout)
  }

  private var text = 0
  private var width: CGFloat = 240
  private var size: CGFloat = 13
  private var showsEdge = true
  private(set) var note: String?

  var controls: [StoryControl] {
    [
      .choice("text", "Text", Self.texts.map(\.name), text, showsLabel: false, help: "What the paragraph says."),
      .slider("width", "Column width", Double(width), 140...420, help: "The width the lines are broken to fit.") { "\(Int($0)) pt" },
      .slider("size", "Text size", Double(size), 11...18, help: "The size of the paragraph's text.") { "\(Int($0)) pt" },
      .toggle("edge", "Column edge", showsEdge, help: "A line where each column ends, to judge the right side of the text against."),
    ]
  }

  var tokens: [Token] { AppTokens.Wrapping.all }
  var colors: [ColorRole] {
    [.data.text.primary]
  }

  func set(_ key: String, to value: Double) {
    switch key {
    case "text": text = Int(value)
    case "width": width = CGFloat(value)
    case "size": size = CGFloat(value)
    case "edge": showsEdge = value == 1
    default: break
    }
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    let gap: CGFloat = 40, column = min(width, stage.width)
    let columns = [("Pretty", TextWrap.pretty), ("Plain", .wrap)].map { name, wrap in
      let words = Paragraph(Self.texts[text].text, sizePt: size, wrap: wrap, lineHeightPt: (size * 1.5).rounded())
      return Box<Piece>(.column, gap: 8, align: .start, [
        Box(Paragraph(name, role: .systemMedium, sizePt: 11), ctx.atlas) { .name($0) },
        Box(.column, align: .start, [Box(words, ctx.atlas) { .text($0) }], in: .column).sized(width: .fixed(column)),
      ])
    }
    // Side by side where there's room.
    let box = Box(stage.width >= column * 2 + gap ? .row : .column, gap: gap, align: .start, columns).fitted(to: stage.width)
    let origin = CGPoint(x: (stage.midX - box.size.width / 2).rounded(), y: max(stage.minY, stage.midY - box.size.height / 2).rounded())
    var set: [ParagraphLayout] = []
    box.place(in: CGRect(origin: origin, size: box.size)) { piece, frame in
      switch piece {
      case .column:
        guard showsEdge else { return }
        ctx.addRect(CGRect(x: frame.maxX, y: frame.minY, width: 0.5, height: frame.height), fill: DialStyle.focus)
      case .name(let lines):
        ctx.drawParagraph(lines, xPt: Float(frame.minX), yPt: Float(frame.minY), widthPt: frame.width, color: DialStyle.textSecondary)
      case .text(let lines):
        ctx.drawParagraph(lines, xPt: Float(frame.minX), yPt: Float(frame.minY), widthPt: frame.width, color: Theme.black)
        set.append(lines)
      }
    }
    // How far the letters moved is hard to see, and it's the price of a better edge.
    let moved = (set[0].lines.map { abs($0.trackingPt) }.max() ?? 0) / size
    note = "Letters moved by \(String(format: "%.3f", moved)) em at most · \(set[0].lines.count) lines, and \(set[1].lines.count) wrapped plainly"
  }
}
