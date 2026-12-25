import CoreGraphics
import CoreText
import Foundation
import ZeroKitCore

/// An invoice as a one-page PDF (Download PDF): who it's for, its dates, its total, the payments
/// received and what's left to pay. The invoices only know how many line items they have, so that's
/// all it says of them.
public enum InvoicePDF {
  public struct File: Sendable {
    /// "Invoice 26-0899.pdf".
    public let name: String
    public let data: Data
  }

  /// US Letter.
  private static let page = CGRect(x: 0, y: 0, width: 612, height: 792)
  private static let margin: CGFloat = 56
  private static var ink: CGColor { color(Theme.color(.data.text.primary)) }
  private static var quiet: CGColor { color(Theme.color(.data.text.secondary)) }
  private static var rule: CGColor { color(Theme.color(.data.border.subtle)) }
  private static func color(_ c: SIMD4<Float>) -> CGColor {
    CGColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: CGFloat(c.w))
  }

  static func file(_ doc: Doc, days: Days) -> File {
    File(name: "Invoice \(doc.number).pdf", data: data(doc, days: days))
  }

  static func data(_ doc: Doc, days: Days) -> Data {
    let out = NSMutableData()
    var box = page
    let info = [kCGPDFContextTitle: "Invoice \(doc.number)", kCGPDFContextCreator: "Substrate"] as CFDictionary
    guard let consumer = CGDataConsumer(data: out), let ctx = CGContext(consumer: consumer, mediaBox: &box, info) else { return Data() }
    ctx.beginPDFPage(nil)
    draw(doc, days, ctx)
    ctx.endPDFPage()
    ctx.closePDF()
    return out as Data
  }

  private static func draw(_ doc: Doc, _ days: Days, _ ctx: CGContext) {
    let left = margin, right = page.width - margin
    /// Baselines run down from the page's top.
    func text(_ s: String, x: CGFloat, y: CGFloat, size: CGFloat = 11, bold: Bool = false, color: CGColor = ink, trailing: Bool = false,
              maxWidth: CGFloat = .infinity) {
      let face = bold ? "Geist-SemiBold" : "Geist-Regular"
      let font = GeistFonts.font(postScriptName: face, sizePt: size)
        ?? CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil)!
      let attributes = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color] as CFDictionary
      var line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, s as CFString, attributes))
      if CTLineGetTypographicBounds(line, nil, nil, nil) > maxWidth {
        let dots = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, "…" as CFString, attributes))
        line = CTLineCreateTruncatedLine(line, maxWidth, .end, dots) ?? line
      }
      let width = CTLineGetTypographicBounds(line, nil, nil, nil)
      ctx.textPosition = CGPoint(x: trailing ? x - width : x, y: page.height - y)
      CTLineDraw(line, ctx)
    }
    func line(_ y: CGFloat) {
      ctx.setFillColor(rule)
      ctx.fill(CGRect(x: left, y: page.height - y, width: right - left, height: 0.75))
    }
    /// Always with the year, which the app leaves out of this year's dates.
    func date(_ iso: String) -> String {
      let short = Format.date(iso, .ordinal, days: days), d = days.date(iso)
      return days.year(d) == days.year(days.today) ? "\(short), \(days.year(d))" : short
    }

    text("Invoice", x: left, y: 84, size: 26, bold: true)
    text(doc.number, x: right, y: 84, size: 14, color: quiet, trailing: true)

    text("Billed to", x: left, y: 132, color: quiet)
    text(doc.name, x: left, y: 150, size: 14, bold: true, maxWidth: 260)
    let facts = [("Issued", doc.issuedAt.map(date) ?? "Not issued"), ("Due", date(doc.dueAt)), ("Status", doc.cells.status)]
    for (i, fact) in facts.enumerated() {
      let y = 132 + CGFloat(i) * 18
      text(fact.0, x: 380, y: y, color: quiet)
      text(fact.1, x: right, y: y, trailing: true)
    }

    var y: CGFloat = 220
    func row(_ name: String, _ amount: Int, bold: Bool = false, color: CGColor = ink) {
      line(y)
      text(name, x: left, y: y + 22, size: 12, bold: bold, color: color)
      text(Format.money(cents: amount), x: right, y: y + 22, size: 12, bold: bold, color: color, trailing: true)
      y += 34
    }
    row(Format.plural(doc.items, "item"), doc.amount)
    row("Total", doc.amount, bold: true)
    for payment in doc.payments { row("Paid \(date(payment.at))", -payment.amount, color: quiet) }
    if doc.status == .void {
      row("Voided, nothing to pay", 0, bold: true)
    } else {
      row("Left to pay", doc.openBalance, bold: true)
    }
    line(y)
  }
}
