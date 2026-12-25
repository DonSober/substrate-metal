import CoreGraphics
import CoreText
import Foundation

/// Where a paragraph's lines break: CSS `text-wrap`.
public enum TextWrap: Hashable, Sendable {
    /// Only at the text's own line breaks. With `maxLines`, a line too wide ends in an ellipsis.
    case nowrap
    /// Fills each line before starting the next.
    case wrap
    /// Lines as even as they can be without adding one, for headings. Past 10 lines it's `wrap`.
    case balance
    /// The whole paragraph set at once: a soft right edge, no last line of one word, and small words kept with what
    /// they belong to. Spacing gives a little to get there. For body text.
    case pretty
    /// For text being edited: fills each line, so typing never moves the lines above.
    case stable
}

/// Which side lines keep to.
public enum TextAlign: Hashable, Sendable {
    /// The side the text starts from: left, or right for Arabic and Hebrew.
    case natural
    case left, center, right
}

/// Text on as many lines as it needs, in one style. `GlyphAtlas.layout` breaks it for a width, and
/// `RenderContext.drawParagraph` draws it.
public struct Paragraph: Sendable {
    public var text: String
    public var role: FontRole
    public var sizePt: CGFloat
    public var features: TextFeatures
    public var wrap: TextWrap
    public var align: TextAlign
    /// From one baseline to the next. Nil: the font's own, as `GlyphAtlas.lineHeight` has it.
    public var lineHeightPt: CGFloat?
    /// The most lines it takes, the last ending in an ellipsis if there's more. 0: no limit. Text cut short fills
    /// each line whatever `wrap` says, since it has no last line to get right.
    public var maxLines: Int
    /// How wide each U+FFFC in the text is, in order, for something else set among it. Only for finding where lines
    /// break: `drawParagraph` leaves no room for them.
    var attachmentWidths: [Float] = []

    public init(_ text: String, role: FontRole = .regular, sizePt: CGFloat = 13, features: TextFeatures = .none,
                wrap: TextWrap = .pretty, align: TextAlign = .natural, lineHeightPt: CGFloat? = nil, maxLines: Int = 0) {
        self.text = text
        self.role = role
        self.sizePt = sizePt
        self.features = features
        self.wrap = wrap
        self.align = align
        self.lineHeightPt = lineHeightPt
        self.maxLines = maxLines
    }

    /// In a style that has its weight, size and letter spacing.
    public init(_ text: String, _ style: TextStyle, wrap: TextWrap = .pretty, align: TextAlign = .natural, lineHeightPt: CGFloat? = nil,
                maxLines: Int = 0) {
        self.init(text, role: style.role, sizePt: style.size, features: style.features, wrap: wrap, align: align,
                  lineHeightPt: lineHeightPt, maxLines: maxLines)
    }
}

/// One line of a paragraph.
public struct ParagraphLine {
    /// What it took from the text, in UTF-16 code units, with the spaces and line break that end it.
    public internal(set) var utf16Range: Range<Int>
    /// What shows, without those.
    public internal(set) var visibleUTF16Range: Range<Int>
    /// How wide it's drawn, spacing and ellipsis included.
    public internal(set) var widthPt: CGFloat
    /// What `pretty` added after each letter, and to each space.
    public internal(set) var trackingPt: CGFloat = 0
    public internal(set) var wordSpacingPt: CGFloat = 0

    var isRTL = false
    /// Its glyphs, and where the first one's place is in them.
    var glyphs: GlyphRun
    var glyphRange: Range<Int>
    var originX: Double = 0
    var firstLetter: Int32 = 0
    var firstSpace: Int32 = 0
    /// Where the text starts, and the ellipsis, if it has one.
    var insetPt: CGFloat = 0
    var ellipsisXPt: CGFloat?
}

/// A paragraph broken into lines for one width. Keep it for the frame, not longer: the atlas has it.
public final class ParagraphLayout {
    public let lines: [ParagraphLine]
    /// The widest line, by all of them.
    public let size: CGSize
    public let lineHeightPt: CGFloat
    /// From the top to where the first line's letters stand.
    public let firstBaselinePt: CGFloat
    public let align: TextAlign
    public let sizePt: CGFloat
    /// Whether `maxLines` or `nowrap` left some out.
    public let isTruncated: Bool
    let ellipsis: GlyphRun?

    init(lines: [ParagraphLine], lineHeightPt: CGFloat, ascent: CGFloat, descent: CGFloat, align: TextAlign, sizePt: CGFloat, ellipsis: GlyphRun?) {
        self.lines = lines
        self.lineHeightPt = lineHeightPt
        self.align = align
        self.sizePt = sizePt
        self.ellipsis = ellipsis
        isTruncated = lines.contains { $0.ellipsisXPt != nil }
        firstBaselinePt = (lineHeightPt - ascent - descent) / 2 + ascent
        size = CGSize(width: lines.reduce(0) { max($0, $1.widthPt) }, height: lineHeightPt * CGFloat(lines.count))
    }

    /// How far a line starts from the left of a column `width` wide.
    public func xPt(of line: ParagraphLine, in width: CGFloat) -> CGFloat {
        switch align {
        case .left: 0
        case .center: (width - line.widthPt) / 2
        case .right: width - line.widthPt
        case .natural: line.isRTL ? width - line.widthPt : 0
        }
    }
}

// MARK: - Layout

extension GlyphAtlas {
    /// `paragraph` broken into lines at most `widthPt` wide. Shaped once for each text and style, and broken once for
    /// each width; after that it costs a lookup.
    public func layout(_ paragraph: Paragraph, widthPt: CGFloat) -> ParagraphLayout {
        let shape = paragraphShape(paragraph)
        let lineHeight = paragraph.lineHeightPt ?? CGFloat(self.lineHeight(role: paragraph.role, sizePt: paragraph.sizePt))
        let isFree = paragraph.wrap == .nowrap && paragraph.maxLines == 0
        let width = isFree || widthPt.isNaN ? .greatestFiniteMagnitude : Double(max(1, widthPt))
        let key = ParagraphShape.LayoutKey(width: width, lineHeight: lineHeight, wrap: paragraph.wrap, align: paragraph.align,
                                           maxLines: paragraph.maxLines, settings: RagSettings.version)
        if let found = shape.layout(key) { return found }
        var ellipsis: GlyphRun?
        let lines = shape.lines(width: width, wrap: paragraph.wrap, maxLines: paragraph.maxLines, settings: RagSettings.standard, search: lineSearch) {
            let dots = paragraphShape(Paragraph("…", role: paragraph.role, sizePt: paragraph.sizePt, features: paragraph.features))
            ellipsis = dots.segments[0].glyphs
            return dots.width
        }
        let layout = ParagraphLayout(lines: lines, lineHeightPt: lineHeight, ascent: shape.ascent, descent: shape.descent, align: paragraph.align,
                                     sizePt: paragraph.sizePt, ellipsis: ellipsis)
        shape.keep(layout, key)
        return layout
    }

    private func paragraphShape(_ paragraph: Paragraph) -> ParagraphShape {
        let sizeTenths = Int((max(6, paragraph.sizePt * systemTextScale) * 10).rounded())
        let key = ParagraphKey(text: paragraph.text, role: paragraph.role, sizeTenths: sizeTenths, features: paragraph.features,
                               attachmentWidths: paragraph.attachmentWidths)
        if let found = paragraphs.find(key) { return found }
        let shape = ParagraphShape(paragraph.text, font: font(role: paragraph.role, sizePt: paragraph.sizePt, tabularFigures: paragraph.features.tabularFigures),
                                   attributes: lineAttributes(role: paragraph.role, sizePt: paragraph.sizePt, features: paragraph.features),
                                   isMono: paragraph.role == .mono || paragraph.role == .monoMedium, breaker: lineBreaker,
                                   attachmentWidths: paragraph.attachmentWidths)
        paragraphs.add(shape, key)
        return shape
    }
}

/// The texts shaped so far. Shaping one again takes hundreds of times what finding it here does, so what the last frames
/// asked for stays, however much that is. The rest goes once there's a lot of it: an editor makes a new text with every
/// letter typed.
struct ParagraphCache {
    private var shapes: [ParagraphKey: ParagraphShape] = [:]
    /// How long they all are, in UTF-16 code units. Each takes about 60 bytes.
    private var length = 0
    private var frame = 0
    /// What there may be before old ones are looked for.
    private var mostShapes = 800, mostLength = 200_000

    func find(_ key: ParagraphKey) -> ParagraphShape? {
        let found = shapes[key]
        found?.lastFrame = frame
        return found
    }

    mutating func add(_ shape: ParagraphShape, _ key: ParagraphKey) {
        // Only measuring a very long list in one go gets this far, and none of it is worth keeping.
        if shapes.count > mostShapes * 5 || length > mostLength * 5 {
            shapes.removeAll()
            length = 0
        }
        shape.lastFrame = frame
        shapes[key] = shape
        length += shape.length
    }

    mutating func beginFrame() {
        frame += 1
        guard shapes.count > mostShapes || length > mostLength else { return }
        for (key, shape) in shapes where shape.lastFrame < frame - 2 {
            shapes[key] = nil
            length -= shape.length
        }
        // Twice what's in use, so a crowded page isn't gone through again every frame.
        mostShapes = max(800, shapes.count * 2)
        mostLength = max(200_000, length * 2)
    }
}

/// A text and its style. Compares bytes, so "é" as one character or two are different texts.
struct ParagraphKey: Hashable {
    let text: String
    let role: FontRole
    let sizeTenths: Int
    let features: TextFeatures
    let attachmentWidths: [Float]
    private let textHash: UInt64

    init(text: String, role: FontRole, sizeTenths: Int, features: TextFeatures, attachmentWidths: [Float] = []) {
        self.attachmentWidths = attachmentWidths
        self.role = role
        self.sizeTenths = sizeTenths
        self.features = features
        var text = text
        textHash = text.withUTF8 { bytes in
            // Eight bytes at a time: a page of paragraphs is looked up every frame.
            var hash = UInt64(bytes.count) &* 0x9E37_79B9_7F4A_7C15, at = 0
            while at < bytes.count {
                var word: UInt64 = 0
                if at + 8 <= bytes.count {
                    word = UnsafeRawBufferPointer(bytes).loadUnaligned(fromByteOffset: at, as: UInt64.self)
                } else {
                    for i in at..<bytes.count { word = word << 8 | UInt64(bytes[i]) }
                }
                hash = (hash ^ word) &* 0xFF51_AFD7_ED55_8CCD
                hash ^= hash >> 32
                at += 8
            }
            return hash
        }
        self.text = text
    }

    static func == (a: ParagraphKey, b: ParagraphKey) -> Bool {
        guard a.textHash == b.textHash, a.role == b.role, a.sizeTenths == b.sizeTenths, a.features == b.features,
              a.attachmentWidths == b.attachmentWidths else { return false }
        let same = a.text.utf8.withContiguousStorageIfAvailable { x in
            b.text.utf8.withContiguousStorageIfAvailable { y in x.count == y.count && (x.count == 0 || memcmp(x.baseAddress!, y.baseAddress!, x.count) == 0) }
        }
        return (same ?? nil) ?? a.text.utf8.elementsEqual(b.text.utf8)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(textHash)
        hasher.combine(role)
        hasher.combine(sizeTenths)
    }
}
