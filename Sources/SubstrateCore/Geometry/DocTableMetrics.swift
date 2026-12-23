import CoreGraphics
import ZeroKitCore

/// A run of text as the web sets it: weight, size and letter spacing.
public struct TextStyle: Sendable {
  public let role: FontRole
  public let size: CGFloat
  public let features: TextFeatures

  public init(_ role: FontRole = .medium, _ size: CGFloat, tracking: CGFloat = 0, tabular: Bool = false) {
    self.role = role
    self.size = size
    features = TextFeatures(trackingPt: tracking, tabularFigures: tabular)
  }

  public func width(_ text: String, _ measurer: TextMeasuring) -> CGFloat {
    measurer.width(of: text, role: role, sizePt: size, features: features)
  }

  /// Geist's ascent and cap height, in ems.
  static let ascent: CGFloat = 1.005
  static let capHeight: CGFloat = 0.71
  static let descent: CGFloat = 0.295

  /// The `drawText` top for text in a line box `lineHeight` tall starting at `lineTop`, with no
  /// cap trim (`--cap-trim: normal`): Chrome rounds the font's ascent and descent to whole CSS
  /// pixels, splits the leading evenly, and puts the baseline on the nearest device pixel.
  public func top(lineTop: CGFloat, lineHeight: CGFloat, scale: CGFloat) -> CGFloat {
    let ascent = (size * Self.ascent).rounded(), descent = (size * Self.descent).rounded()
    let baseline = lineTop + (lineHeight - ascent - descent) / 2 + ascent
    return (baseline * scale).rounded() / scale - size * Self.ascent
  }

  /// The `drawText` top that centres the capitals on `y`, as the web's `text-box: trim-both cap
  /// alphabetic` does inside a line box. The browser puts the baseline on the device pixel at or
  /// below its exact place (measured against the reference: 13, 12 and 11 pt lines all agree),
  /// where `drawText` rounds to the nearest, so the top is chosen to land there exactly.
  public func top(centringCapsOn y: CGFloat, scale: CGFloat) -> CGFloat {
    let baseline = y + size * Self.capHeight / 2
    let snapped = (baseline * scale - 0.001).rounded(.up) / scale
    return snapped - size * Self.ascent
  }
}

/// The list's tables, from `styles.css` ("Pinned sections", `.doc-*`). Points.
public enum DocTableMetrics {
  // MARK: Text

  /// `.doc-primary`: 500 13px.
  public static var primary: TextStyle { AppTokens.Text.primary.value }
  /// `.doc-secondary`: 500 11px at 60% ink.
  public static var secondary: TextStyle { AppTokens.Text.secondary.value }
  /// `.doc-number`, `.doc-note`: secondary with 0.12 px tracking.
  public static var secondaryTracked: TextStyle { AppTokens.Text.number.value }
  /// `.doc-inline`: 500 13px, tabular figures.
  public static var inline: TextStyle { AppTokens.Text.inline.value }
  /// `.doc-th`: 500 12px, 0.24 px tracking, at 50% ink.
  public static var header: TextStyle { AppTokens.Text.header.value }
  /// `.section-title`: 500 12px, 0.24 px tracking.
  public static var sectionTitle: TextStyle { AppTokens.Text.section.value }
  /// `.date-range`: as the title, with tabular figures.
  public static var dateRange: TextStyle { AppTokens.Text.range.value }
  /// `.doc-more`: 500 13px, 0.12 px tracking, at 60% ink.
  public static var more: TextStyle { AppTokens.Text.more.value }

  // MARK: Section (`.group`, `.doc-pin`)

  /// `.section-header`: 19 tall, its text 8 in and 4 down (11 pt line boxes).
  public static var labelHeight: CGFloat { AppTokens.SectionHeader.height.cg }
  public static var labelInset: CGFloat { AppTokens.SectionHeader.inset.cg }
  public static var labelGap: CGFloat { AppTokens.SectionHeader.gapBelow.cg }
  public static var titleGap: CGFloat { AppTokens.SectionHeader.titleGap.cg }
  /// The pin: label, gap and the 35 pt tray head.
  public static var pinHeight: CGFloat { labelHeight + labelGap + headHeight }
  public static var headHeight: CGFloat { trayInset + headerRowHeight + cardPadding }
  public static var groupBottom: CGFloat { AppTokens.DocTable.gapBelow.cg }

  // MARK: Tray and card

  public static var trayInset: CGFloat { AppTokens.DocTable.trayInset.cg }
  public static var trayRadius: CGFloat { AppTokens.DocTable.trayRadius.cg }
  public static var cardRadius: CGFloat { AppTokens.DocTable.cardRadius.cg }
  /// The card pads its rows 2 pt all round; the header row matches.
  public static var cardPadding: CGFloat { AppTokens.DocTable.cardPadding.cg }
  public static var rowHeight: CGFloat { AppTokens.DocRow.height.cg }
  public static var rowRadius: CGFloat { AppTokens.DocRow.radius.cg }
  /// `.doc-cell-check`'s padding at the end of the 30 pt lead track.
  public static let checkInset: CGFloat = 2
  public static var headerRowHeight: CGFloat { AppTokens.TableHeader.height.cg }
  /// "Show more": 3 pt under the card, 28 tall.
  public static var moreGap: CGFloat { AppTokens.DocTable.moreGap.cg }
  public static var moreHeight: CGFloat { AppTokens.DocTable.moreHeight.cg }
  /// Between "Show less" and "Show more" (`.doc-more-bar` gap).
  public static var moreButtonGap: CGFloat { AppTokens.DocTable.moreButtonGap.cg }
  /// `.doc-more` corners.
  public static var moreRadius: CGFloat { AppTokens.DocTable.moreRadius.cg }
  /// `.doc-more-label` pads its text 3 pt each side; the chevron box is 14.
  public static let moreLabelPadding: CGFloat = 3
  public static let moreChevron: CGFloat = 14

  // MARK: Header row (`.doc-th`)

  /// Sortable headers: padding before the label, and after the glyph.
  static func headerPadding(_ c: DocColumn) -> (start: CGFloat, end: CGFloat) {
    switch c {
    case .client: (13, 8)
    case .amount, .paid: (16, 8)
    case .issued: (8, 12) // reversed: the glyph comes first
    case .status: (14, 16)
    }
  }

  /// Status's label carries 2 pt for its icon's optical inset.
  static let statusLabelInset: CGFloat = 2
  public static var sortGlyph: CGFloat { AppTokens.TableHeader.glyph.cg }
  public static var sortGlyphGap: CGFloat { AppTokens.TableHeader.glyphGap.cg }
  /// The glyph and the divider are centred down the header cell, on a whole point (8 of 30).
  public static var sortGlyphTop: CGFloat { ((headerRowHeight - sortGlyph) / 2).rounded() }
  public static var dividerTop: CGFloat { ((headerRowHeight - dividerHeight) / 2).rounded() }
  public static var dividerHeight: CGFloat { AppTokens.TableHeader.divider.cg }
  /// The end headers reach over the room beside them: the checkbox track and the row's padding
  /// before Client, the actions track and the padding after the last column.
  public static let reachStart: CGFloat = 32
  public static let reachEnd: CGFloat = 46

  // MARK: Cells (`.doc-cell-*`)

  static func cellPadding(_ c: DocColumn) -> CGFloat {
    switch c {
    case .client, .issued: 12
    case .amount, .paid: 16
    case .status: 14
    }
  }

  public static var avatar: CGFloat { AppTokens.DocRow.avatar.cg }
  public static var avatarGap: CGFloat { AppTokens.DocRow.avatarGap.cg }
  public static var ring: CGFloat { AppTokens.DocRow.ring.cg }
  public static var ringGap: CGFloat { AppTokens.DocRow.ringGap.cg }
  public static var statusIcon: CGFloat { AppTokens.DocRow.statusIcon.cg }
  public static var statusGap: CGFloat { AppTokens.DocRow.statusGap.cg }
  public static var checkbox: CGFloat { AppTokens.DocRow.checkbox.cg }
  public static var checkboxRadius: CGFloat { AppTokens.DocRow.checkboxRadius.cg }
  public static let moreButton: CGFloat = 26
  public static var moreIconRight: CGFloat { AppTokens.DocRow.moreInset.cg }
  /// Two-line cells: capitals centred 18 and 34 pt down the 52 pt row; one-line cells at 26.
  public static var primaryCentre: CGFloat { AppTokens.DocRow.primaryCentre.cg }
  public static var secondaryCentre: CGFloat { AppTokens.DocRow.secondaryCentre.cg }

  // MARK: Widths

  /// The header's natural width for column `c` (the measuring pass leaves the reach out).
  static func headerWidth(_ c: DocColumn, _ m: TextMeasuring) -> CGFloat {
    let label = snapWidth(header.width(c.title, m))
    let pad = headerPadding(c)
    if c == .status { return pad.start + statusLabelInset + label + pad.end }
    return pad.start + label + sortGlyphGap + sortGlyph + pad.end
  }

  /// One row's cell for column `c` at natural width.
  static func cellWidth(_ c: DocColumn, _ d: Doc, _ m: TextMeasuring) -> CGFloat {
    let pad = cellPadding(c) * 2
    switch c {
    case .client:
      return pad + avatar + avatarGap + max(primary.width(d.name, m), secondaryTracked.width(d.number, m))
    case .amount:
      return pad + max(primary.width(d.cells.amount, m), secondary.width(d.cells.items, m))
    case .paid:
      return pad + ring + ringGap + inline.width(d.cells.paid, m)
    case .status:
      return pad + statusIcon + statusGap + inline.width(d.cells.status, m)
    case .issued:
      return pad + max(primary.width(d.cells.issued, m), secondaryTracked.width(d.cells.note, m))
    }
  }

  /// Every column's widest cell across `docs` and the header, each rounded up as `table-fit.ts`
  /// reads them.
  public static func contentWidths(_ docs: [Doc], measurer m: TextMeasuring) -> [DocColumn: CGFloat] {
    var widths: [DocColumn: CGFloat] = [:]
    for c in DocColumn.allCases {
      var widest = headerWidth(c, m).rounded(.up)
      for d in docs { widest = max(widest, cellWidth(c, d, m).rounded(.up)) }
      widths[c] = widest
    }
    return widths
  }
}
