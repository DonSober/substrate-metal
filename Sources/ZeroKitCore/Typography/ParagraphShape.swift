import CoreGraphics
import CoreText
import Foundation

/// Glyphs CoreText placed on one line, ready to be cut into the lines of a paragraph.
final class GlyphRun {
    struct Glyph {
        var x: Float
        var y: Float
        /// Which of `kinds` it is.
        var kind: Int32
        /// Where its characters start, in UTF-16 code units.
        var index: Int32
        /// How many letters and how many spaces between words come before it.
        var letter: Int32
        var space: Int32
    }

    private(set) var glyphs: [Glyph] = []
    private(set) var kinds: [(glyph: CGGlyph, font: CTFont)] = []
    /// Each kind's place in the atlas at each phase, for one scale and one filling of the atlas.
    private var entries: [GlyphEntry?] = []
    private var isLooked: [Bool] = []
    private var scale: Float = 0
    private var generation: UInt64 = 0

    init(_ line: CTLine, font: CTFont) {
        let total = CTLineGetGlyphCount(line)
        guard total > 0 else { return }
        glyphs.reserveCapacity(total)
        let ids = UnsafeMutablePointer<CGGlyph>.allocate(capacity: total), places = UnsafeMutablePointer<CGPoint>.allocate(capacity: total)
        let indices = UnsafeMutablePointer<CFIndex>.allocate(capacity: total)
        defer { ids.deallocate(); places.deallocate(); indices.deallocate() }
        // A line has few kinds of glyph, so where the last one with the same low bits went nearly always answers; `known` has them all.
        var known: [UInt64: Int32] = [:], recent = [Int32](repeating: -1, count: 256), fonts: [CTFont] = []
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run), all = CFRange(location: 0, length: count)
            guard count > 0 else { continue }
            CTRunGetGlyphs(run, all, ids)
            CTRunGetPositions(run, all, places)
            CTRunGetStringIndices(run, all, indices)
            let runFont = ((CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName as String] as! CTFont?) ?? font
            let fontIndex = fonts.firstIndex { CFEqual($0, runFont) } ?? fonts.count
            if fontIndex == fonts.count { fonts.append(runFont) }
            for slot in recent.indices { recent[slot] = -1 }
            for i in 0..<count {
                let slot = Int(ids[i] & 255)
                var kind = recent[slot]
                if kind < 0 || kinds[Int(kind)].glyph != ids[i] {
                    let id = UInt64(fontIndex) << 32 | UInt64(ids[i])
                    kind = known[id] ?? Int32(kinds.count)
                    if kind == kinds.count {
                        known[id] = kind
                        kinds.append((ids[i], runFont))
                    }
                    recent[slot] = kind
                }
                glyphs.append(Glyph(x: Float(places[i].x), y: Float(places[i].y), kind: kind, index: Int32(indices[i]), letter: 0, space: 0))
            }
        }
    }

    /// Counts what tracking and word spacing go after, for a line that's in reading order.
    func count(letters: [Int32], spaces: [Int32]) {
        for i in glyphs.indices {
            glyphs[i].letter = letters[Int(glyphs[i].index)]
            glyphs[i].space = spaces[Int(glyphs[i].index)]
        }
    }

    /// Counts the spaces from the left, for a line that isn't.
    func countSpaces(isSpace: (Int) -> Bool) {
        var spaces: Int32 = 0
        for i in glyphs.indices {
            glyphs[i].space = spaces
            if isSpace(Int(glyphs[i].index)) { spaces += 1 }
        }
    }

    /// The first glyph from `index` in the text on. For lines in reading order.
    func position(ofUTF16 index: Int) -> Int {
        var low = 0, high = glyphs.count
        while low < high {
            let mid = (low + high) / 2
            if glyphs[mid].index < index { low = mid + 1 } else { high = mid }
        }
        return low
    }

    /// Calls `emit` for each glyph with ink in `range`, `x` points from where the line starts on the same grid of half
    /// pixels (quarters at 1x) that `shapeLine` uses.
    @inline(__always)
    func place(_ range: Range<Int>, line: ParagraphLine, atlas: GlyphAtlas, scale: Float, _ emit: (GlyphEntry, _ x: Float, _ y: Float) -> Void) {
        let phases = scale >= 2 ? 2 : 4, shift: UInt8 = scale >= 2 ? 2 : 1
        if scale != self.scale || generation != atlas.generation {
            self.scale = scale
            generation = atlas.generation
            entries = [GlyphEntry?](repeating: nil, count: kinds.count * phases)
            isLooked = [Bool](repeating: false, count: kinds.count * phases)
        }
        let origin = Float(line.originX), tracking = Float(line.trackingPt), spacing = Float(line.wordSpacingPt)
        for glyph in glyphs[range] {
            let x = (glyph.x - origin + tracking * Float(glyph.letter - line.firstLetter) + spacing * Float(glyph.space - line.firstSpace)) * scale
            let base = (x + 0.002).rounded(.down)
            let phase = min(phases - 1, max(0, Int((max(0, x - base) * Float(phases)))))
            let slot = Int(glyph.kind) * phases + phase
            if !isLooked[slot] {
                isLooked[slot] = true
                let kind = kinds[Int(glyph.kind)]
                entries[slot] = atlas.rasterizeGlyphIfNeeded(glyph: kind.glyph, ctFont: kind.font, meta: atlas.fontMeta(for: kind.font), scale: scale,
                                                             scaleTenths: Int((scale * 10).rounded()), subpixelPhase: UInt8(phase) * shift)
            }
            if let entry = entries[slot] { emit(entry, base / scale, glyph.y) }
        }
    }
}

/// A text shaped once, whatever the width: CoreText sets each stretch between line breaks on one long line, and
/// every layout is cut from it.
final class ParagraphShape {
    struct LayoutKey: Hashable {
        var width: Double
        var lineHeight: CGFloat
        var wrap: TextWrap
        var align: TextAlign
        var maxLines: Int
        var settings: Int
    }

    let segments: [Segment]
    /// How long the text is, in UTF-16 code units, and the last frame that asked for it: what `ParagraphCache` goes by.
    let length: Int
    var lastFrame = 0
    let ascent: CGFloat
    let descent: CGFloat
    /// All of it on one line, if it has no breaks of its own.
    var width: Double { segments[0].advance.last ?? 0 }
    private var layouts: [LayoutKey: ParagraphLayout] = [:]
    private var layoutsPrev: [LayoutKey: ParagraphLayout] = [:]

    init(_ text: String, font: CTFont, attributes: [NSAttributedString.Key: Any], isMono: Bool, breaker: LineBreaker, attachmentWidths: [Float] = []) {
        ascent = CTFontGetAscent(font)
        descent = CTFontGetDescent(font)
        let units = Array(text.utf16), attributes = attributes as CFDictionary
        length = units.count
        var segments: [Segment] = [], start = 0, at = 0
        var widths = attachmentWidths[...]
        func add(_ end: Int, _ next: Int) {
            let units = Array(units[start..<end])
            let count = widths.isEmpty ? 0 : units.reduce(0) { $0 + ($1 == TextAttachment.unit ? 1 : 0) }
            segments.append(Segment(units, at: start, end: next, font: font, attributes: attributes, isMono: isMono, breaker: breaker,
                                    attachmentWidths: Array(widths.prefix(count))))
            widths = widths.dropFirst(count)
            start = next
        }
        while at < units.count {
            switch units[at] {
            case 0x0A, 0x2028, 0x2029: add(at, at + 1)
            case 0x0D:
                let next = at + 1 < units.count && units[at + 1] == 0x0A ? at + 2 : at + 1
                add(at, next)
                at = next - 1
            default: break
            }
            at += 1
        }
        add(units.count, units.count)
        self.segments = segments
    }

    /// A window that's being resized asks for a new width each frame, so only a few are kept.
    func layout(_ key: LayoutKey) -> ParagraphLayout? {
        if let found = layouts[key] { return found }
        guard let found = layoutsPrev[key] else { return nil }
        keep(found, key)
        return found
    }
    func keep(_ layout: ParagraphLayout, _ key: LayoutKey) {
        if layouts.count >= 8 {
            layoutsPrev = layouts
            layouts.removeAll(keepingCapacity: true)
        }
        layouts[key] = layout
    }

    /// `ellipsisWidth` is asked for only if some of it is left out.
    func lines(width: Double, wrap: TextWrap, maxLines: Int, settings: RagSettings, search: LineSearch, ellipsisWidth: () -> Double) -> [ParagraphLine] {
        var lines: [ParagraphLine] = [], filled: [ParagraphLine] = []
        if maxLines > 0, wrap != .nowrap {
            for segment in segments where filled.count <= maxLines { segment.addFirstFit(to: &filled, width: width, limit: maxLines + 1 - filled.count) }
        }
        if maxLines == 0 || filled.count <= maxLines {
            for segment in segments { segment.addLines(to: &lines, width: width, wrap: wrap, settings: settings, search: search) }
        }
        guard maxLines > 0 else { return lines }
        if wrap != .nowrap, lines.isEmpty || lines.count > maxLines { lines = filled }
        let isCut = lines.count > maxLines
        if isCut { lines.removeLast(lines.count - maxLines) }
        for i in lines.indices where isCut && i == maxLines - 1 || wrap == .nowrap && Double(lines[i].widthPt) > width + 0.01 {
            let from = lines[i].utf16Range.lowerBound
            lines[i] = segments.last { $0.start <= from }!.shortened(from: from, width: width, ellipsisWidth: ellipsisWidth())
        }
        return lines
    }
}

/// Finds where the system allows a line to end. Making the tokenizer costs more than running it, so there's one.
final class LineBreaker {
    private var tokenizer: CFStringTokenizer?

    func ends(in text: CFString) -> [Int] {
        let all = CFRange(location: 0, length: CFStringGetLength(text))
        if let tokenizer { CFStringTokenizerSetString(tokenizer, text, all) } else {
            tokenizer = CFStringTokenizerCreate(nil, text, all, kCFStringTokenizerUnitLineBreak, nil)
        }
        guard let tokenizer else { return [] }
        var ends: [Int] = []
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            let token = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            ends.append(token.location + token.length)
        }
        // It holds on to its text otherwise.
        CFStringTokenizerSetString(tokenizer, "" as CFString, CFRange(location: 0, length: 0))
        return ends
    }
}

/// The text between two line breaks.
final class Segment {
    /// Where it starts in the whole text, and where the next one does.
    let start: Int
    private let end: Int
    private let units: [UInt16]
    private let string: CFAttributedString
    /// Says where lines break. It breaks them with its tabs as they fell on the last line it made, so it makes none: `cutter` does.
    private let typesetter: CTTypesetter
    private lazy var cutter = CTTypesetterCreateWithAttributedString(string)
    private let font: CTFont
    let glyphs: GlyphRun
    /// How far along the line each character starts, in reading order, whichever way it's drawn.
    private(set) var advance: [Double]
    private var letters: [Int32]
    private var spaces: [Int32]
    /// Whether its glyphs are in reading order and stay where they are when it's cut. Not so with right-to-left text or tabs.
    private var isPlain = true
    private var isRTL = false
    private let isMono: Bool
    private lazy var pieces = makePieces()
    private let breaker: LineBreaker
    /// Everywhere a line may end.
    private lazy var breaks = breaker.ends(in: CFAttributedStringGetString(string))
    private let hasTabs: Bool

    init(_ units: [UInt16], at start: Int, end: Int, font: CTFont, attributes: CFDictionary, isMono: Bool, breaker: LineBreaker,
         attachmentWidths: [Float]) {
        self.start = start
        self.end = end
        self.units = units
        self.font = font
        self.isMono = isMono
        self.breaker = breaker
        let count = units.count
        let plain: CFAttributedString = CFAttributedStringCreate(nil, CFStringCreateWithCharacters(nil, units, count), attributes)
        string = attachmentWidths.isEmpty ? plain : Self.reserving(attachmentWidths, in: units, plain)
        typesetter = CTTypesetterCreateWithAttributedString(string)
        hasTabs = units.contains(9)
        // The typesetter has shaped it already, but remembers the tabs of a line it makes.
        let line = hasTabs ? CTLineCreateWithAttributedString(string) : CTTypesetterCreateLine(typesetter, CFRange(location: 0, length: 0))
        glyphs = GlyphRun(line, font: font)
        if hasTabs { isPlain = false }
        var steps = [Double](repeating: 0, count: count + 1), starts = [Bool](repeating: false, count: count + 1), sizes: [CGSize] = [], first = 0
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let glyphCount = CTRunGetGlyphCount(run)
            guard glyphCount > 0 else { continue }
            if sizes.count < glyphCount { sizes = [CGSize](repeating: .zero, count: glyphCount) }
            CTRunGetAdvances(run, CFRange(location: 0, length: glyphCount), &sizes)
            for i in 0..<glyphCount {
                let index = Int(glyphs.glyphs[first + i].index)
                steps[index] += sizes[i].width
                starts[index] = true
            }
            first += glyphCount
            if CTRunGetStatus(run).contains(.rightToLeft) { isPlain = false }
        }
        advance = [Double](repeating: 0, count: count + 1)
        letters = [Int32](repeating: 0, count: count + 1)
        spaces = [Int32](repeating: 0, count: count + 1)
        // A letter is what a reader sees as one and the font drew as one: "ffi" set as a ligature counts once.
        var x = 0.0
        func add(_ from: Int, _ to: Int) {
            for i in from..<to {
                x += steps[i]
                advance[i + 1] = x
                letters[i + 1] = letters[i] + (i == from && starts[from] ? 1 : 0)
            }
        }
        // Below U+0300, and in common punctuation, nothing joins what's before it.
        if units.allSatisfy({ $0 < 0x300 || $0 >= 0x2010 && $0 <= 0x2027 }) {
            for i in 0..<count { add(i, i + 1) }
        } else {
            var at = 0
            for character in String(decoding: units, as: UTF16.self) {
                let to = min(count, at + character.utf16.count)
                add(at, to)
                at = to
            }
        }
        if !isPlain { isRTL = Self.startsRightToLeft(units) }
    }

    /// The same text with each attachment's room in it.
    private static func reserving(_ widths: [Float], in units: [UInt16], _ string: CFAttributedString) -> CFAttributedString {
        let string = CFAttributedStringCreateMutableCopy(nil, 0, string)!
        for (at, width) in zip(units.indices.filter { units[$0] == TextAttachment.unit }, widths) {
            var callbacks = CTRunDelegateCallbacks(
                version: kCTRunDelegateVersion1, dealloc: { $0.deallocate() }, getAscent: { _ in 0 }, getDescent: { _ in 0 },
                getWidth: { $0.load(as: CGFloat.self) })
            let room = UnsafeMutableRawPointer.allocate(byteCount: MemoryLayout<CGFloat>.size, alignment: MemoryLayout<CGFloat>.alignment)
            room.storeBytes(of: CGFloat(width), as: CGFloat.self)
            guard let delegate = CTRunDelegateCreate(&callbacks, room) else { room.deallocate(); continue }
            CFAttributedStringSetAttribute(string, CFRange(location: at, length: 1), kCTRunDelegateAttributeName, delegate)
        }
        return string
    }

    private static func isSpace(_ unit: UInt16) -> Bool {
        unit == 0x20 || unit == 0x09 || unit == 0x3000 || unit == 0x1680 || (unit >= 0x2000 && unit <= 0x200A && unit != 0x2007) || unit == 0x205F
    }
    private static func startsRightToLeft(_ units: [UInt16]) -> Bool {
        for scalar in String(decoding: units, as: UTF16.self).unicodeScalars where scalar.properties.isAlphabetic {
            let v = scalar.value
            return (v >= 0x0590 && v <= 0x08FF) || (v >= 0xFB1D && v <= 0xFDFF) || (v >= 0xFE70 && v <= 0xFEFF) || (v >= 0x10800 && v <= 0x10FFF) || (v >= 0x1E800 && v <= 0x1EFFF)
        }
        return false
    }
    /// Where what shows of `from..<to` ends.
    private func visibleEnd(_ from: Int, _ to: Int) -> Int {
        var end = to
        while end > from, Self.isSpace(units[end - 1]) { end -= 1 }
        return end
    }

    // MARK: Lines

    func addLines(to lines: inout [ParagraphLine], width: Double, wrap: TextWrap, settings: RagSettings, search: LineSearch) {
        let count = units.count
        if wrap == .nowrap || (wrap == .balance || wrap == .pretty) && advance[visibleEnd(0, count)] <= width + 0.01 {
            return lines.append(line(0, count))
        }
        // A tab is as wide as where it falls on its line makes it, so there's no knowing before the lines are.
        guard wrap == .balance || wrap == .pretty, !hasTabs, pieces.count > 0 else { return addFirstFit(to: &lines, width: width) }
        let pieces = fitted(pieces, width)
        guard pieces.count > 1 else { return addFirstFit(to: &lines, width: width) }
        let found: [LineSearch.Line]? = wrap == .balance ? search.balance(pieces, width: width, settings: settings)
            : pieces.isSquare && !endsBadly(pieces, width) ? nil
            : search.solve(pieces, width: width, em: Double(CTFontGetSize(font)), settings: settings)
        guard let found else { return addFirstFit(to: &lines, width: width) }
        for l in found {
            lines.append(line(l.from == 0 ? 0 : Int(pieces.start[l.from]), l.to == pieces.count ? count : Int(pieces.start[l.to]), tracking: l.tracking, spacing: l.wordSpacing))
        }
    }

    /// Fills each line, breaking where CoreText does, inside a word only if the word is longer than a line.
    func addFirstFit(to lines: inout [ParagraphLine], width: Double, limit: Int = .max) {
        guard !units.isEmpty else { return lines.append(line(0, 0)) }
        var from = 0
        let last = limit == .max ? limit : lines.count + limit
        while from < units.count, lines.count < last {
            let to = lineEnd(from, width)
            lines.append(line(from, to))
            from = to
        }
    }

    /// Where CoreText ends a line that starts at `from`. The further on that is, the longer it takes to say: a tenth of a
    /// millisecond by the 1,500th word. So well into a text its answer is worked out from `breaks`, if there's no doubt.
    private func lineEnd(_ from: Int, _ width: Double) -> Int {
        if from > 500, isPlain {
            let full = min(units.count, from + max(1, CTTypesetterSuggestClusterBreak(typesetter, from, width)))
            // The first break past what fits, which still does if only spaces stick out, or the one before.
            var low = 0, high = breaks.count
            while low < high {
                let mid = (low + high) / 2
                if breaks[mid] > full { high = mid } else { low = mid + 1 }
            }
            if low == breaks.count || visibleEnd(from, breaks[low]) > full { low -= 1 }
            // CoreText alone breaks after some spaces, like one before a full stop or a no-break space.
            if low >= 0, breaks[low] > from,
               !units[breaks[low]..<min(units.count, max(full, breaks[low]) + 1)].contains(where: { Self.isSpace($0) || $0 == 0xA0 }) { return breaks[low] }
        }
        return min(units.count, from + max(1, CTTypesetterSuggestLineBreak(typesetter, from, width)))
    }

    /// The line from `from`, cut to leave room for the ellipsis that ends it.
    func shortened(from: Int, width: Double, ellipsisWidth: Double) -> ParagraphLine {
        let from = from - start, room = max(0, width - ellipsisWidth)
        var to = min(units.count, from + max(0, CTTypesetterSuggestClusterBreak(typesetter, from, room)))
        if to > from, advanced(from, visibleEnd(from, to)) > room + 0.01 { to = from }
        var cut = line(from, visibleEnd(from, to))
        cut.utf16Range = cut.utf16Range.lowerBound..<end
        cut.ellipsisXPt = isRTL ? 0 : cut.widthPt
        cut.insetPt = isRTL ? CGFloat(ellipsisWidth) : 0
        cut.widthPt += CGFloat(ellipsisWidth)
        return cut
    }
    /// Whether a line may be cut at `index` without cutting a ligature.
    private func isWhole(_ index: Int) -> Bool { index == units.count || letters[index + 1] > letters[index] }
    private func advanced(_ from: Int, _ to: Int) -> Double { advance[to] - advance[from] }

    private func line(_ from: Int, _ to: Int, tracking: Double = 0, spacing: Double = 0) -> ParagraphLine {
        let visible = visibleEnd(from, to), range = start + from..<(to == units.count ? end : start + to)
        if isPlain, isWhole(from), isWhole(visible) {
            let first = glyphs.position(ofUTF16: from), last = glyphs.position(ofUTF16: visible)
            let letterCount = max(0, letters[visible] - letters[from] - 1), spaceCount = spaces[visible] - spaces[from]
            return ParagraphLine(utf16Range: range, visibleUTF16Range: start + from..<start + visible,
                                 widthPt: CGFloat(advanced(from, visible) + tracking * Double(letterCount) + spacing * Double(spaceCount)),
                                 trackingPt: CGFloat(tracking), wordSpacingPt: CGFloat(spacing), glyphs: glyphs, glyphRange: first..<max(first, last),
                                 originX: advance[from], firstLetter: letters[from], firstSpace: spaces[from])
        }
        // CoreText puts the parts of a line of mixed directions in order, its tabs in place, and a ligature's letters apart.
        let cut = CTTypesetterCreateLine(cutter, CFRange(location: from, length: max(0, visible - from)))
        let own = visible > from ? GlyphRun(cut, font: font) : glyphs
        var spaceCount = 0
        if spacing != 0 {
            own.countSpaces { Self.isSpace(units[$0]) }
            for i in from..<visible where Self.isSpace(units[i]) { spaceCount += 1 }
        }
        return ParagraphLine(utf16Range: range, visibleUTF16Range: start + from..<start + visible,
                             widthPt: visible > from ? CGFloat(CTLineGetTypographicBounds(cut, nil, nil, nil) + spacing * Double(spaceCount)) : 0,
                             wordSpacingPt: CGFloat(spacing), isRTL: isRTL, glyphs: own, glyphRange: 0..<(visible > from ? own.glyphs.count : 0))
    }

    // MARK: Pieces

    /// What no line may break: a word, with the space after it, or less where the language or a hyphen allows it.
    private func makePieces() -> LinePieces {
        var ends: [Int] = []
        ends.reserveCapacity(breaks.count)
        for end in breaks {
            // Korean may break inside a word, but reads better broken between them.
            if end < units.count, LineBonds.isHangul(units[end - 1]), LineBonds.isHangul(units[end]) { continue }
            // The space a text starts with belongs to its first word.
            if visibleEnd(0, end) == 0 { continue }
            ends.append(end)
        }
        if ends.last != units.count { ends.append(units.count) }
        let isEnglish = (CFStringTokenizerCopyBestStringLanguage(CFAttributedStringGetString(string), CFRange(location: 0, length: min(400, units.count))) as String?).map { $0 == "en" } ?? true
        let bonds = LineBonds.all(units: units, ends: ends, isEnglish: isEnglish, isSpace: Self.isSpace)
        var pieces = LinePieces()
        pieces.isSquare = LineBonds.isMostlySquare(units)
        // Joined letters come apart when tracked, and full-width and fixed-width ones leave their grid.
        pieces.canTrack = isPlain && !isMono && !units.contains(where: LineBonds.keepsItsSpacing)
        pieces.canSpace = !isMono && !pieces.isSquare
        // What word spacing goes to: each space that isn't at the start.
        var count: Int32 = 0
        let first = units.firstIndex { !Self.isSpace($0) } ?? 0
        for i in units.indices {
            if i > first, Self.isSpace(units[i]), i + 1 == units.count || !Self.isSpace(units[i + 1]) { count += 1 }
            spaces[i + 1] = count
        }
        if isPlain { glyphs.count(letters: letters, spaces: spaces) }
        var from = 0
        for (i, end) in ends.enumerated() {
            add(from, end, bonds[i], to: &pieces)
            from = end
        }
        return pieces
    }

    private func add(_ from: Int, _ to: Int, _ join: LineBonds.Join, to pieces: inout LinePieces) {
        let visible = visibleEnd(from, to)
        pieces.append(start: from, width: advanced(from, visible), space: advanced(visible, to), letters: Int(letters[visible] - letters[from] - (spaces[visible] - spaces[from])),
                      spaces: Int(spaces[to] - spaces[from]), join: join)
    }

    /// `pieces`, with each that's wider than a line cut to fit.
    private func fitted(_ pieces: LinePieces, _ width: Double) -> LinePieces {
        guard pieces.widest > width else { return pieces }
        var out = LinePieces()
        out.isSquare = pieces.isSquare
        out.canTrack = pieces.canTrack
        out.canSpace = pieces.canSpace
        for i in 0..<pieces.count {
            var from = Int(pieces.start[i])
            let to = i + 1 < pieces.count ? Int(pieces.start[i + 1]) : units.count, visible = visibleEnd(from, to)
            while advanced(from, visible) > width {
                var next = from + max(1, CTTypesetterSuggestClusterBreak(typesetter, from, width))
                while next > from + 1, !isWhole(next) { next -= 1 }
                guard next < visible else { break }
                add(from, next, .none, to: &out)
                from = next
            }
            add(from, to, pieces.joins[i], to: &out)
        }
        return out
    }

    /// Chinese and Japanese fill their lines by themselves, so they're left as they fall unless a long word leaves a
    /// hole or a character is alone on the last line.
    private func endsBadly(_ pieces: LinePieces, _ width: Double) -> Bool {
        var from = 0, shortest = Double.infinity, longest = 0.0
        while from < pieces.count {
            var to = from + 1
            while to < pieces.count, pieces.natural(from, to + 1) <= width { to += 1 }
            if to == pieces.count { return to - from == 1 || longest - shortest > Double(CTFontGetSize(font)) * 1.1 }
            shortest = min(shortest, pieces.natural(from, to))
            longest = max(longest, pieces.natural(from, to))
            from = to
        }
        return false
    }
}
