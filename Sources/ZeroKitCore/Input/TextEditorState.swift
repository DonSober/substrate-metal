import CoreGraphics
import Foundation
import simd

public struct KeyModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let shift   = KeyModifiers(rawValue: 1 << 0)
    public static let control = KeyModifiers(rawValue: 1 << 1)
    public static let option  = KeyModifiers(rawValue: 1 << 2)
    public static let command = KeyModifiers(rawValue: 1 << 3)
}

public struct KeyEvent: Equatable, Sendable {
    public let keyCode: UInt16
    public let characters: String
    public let charactersIgnoringModifiers: String
    public let modifiers: KeyModifiers
    public let isRepeat: Bool

    public init(
        keyCode: UInt16,
        characters: String = "",
        charactersIgnoringModifiers: String = "",
        modifiers: KeyModifiers = [],
        isRepeat: Bool = false
    ) {
        self.keyCode = keyCode
        self.characters = characters
        self.charactersIgnoringModifiers = charactersIgnoringModifiers
        self.modifiers = modifiers
        self.isRepeat = isRepeat
    }
}

public enum TextEditorCommand: Equatable, Sendable {
    case moveLeft, moveRight, moveUp, moveDown
    case moveLeftAndModifySelection, moveRightAndModifySelection
    case moveUpAndModifySelection, moveDownAndModifySelection
    case moveWordLeft, moveWordRight
    case moveWordLeftAndModifySelection, moveWordRightAndModifySelection
    case moveToBeginningOfLine, moveToEndOfLine
    case moveToBeginningOfLineAndModifySelection, moveToEndOfLineAndModifySelection
    case moveToBeginningOfDocument, moveToEndOfDocument
    case moveToBeginningOfDocumentAndModifySelection, moveToEndOfDocumentAndModifySelection
    case deleteBackward, deleteForward
    case deleteWordBackward, deleteWordForward
    case deleteToBeginningOfLine, deleteToEndOfLine, deleteToEndOfParagraph
    case yank, transpose
    case selectAll, insertNewline, insertTab
    case pageUp, pageDown
    case undo, redo
}

public struct MarkedClauseSpan: Equatable, Sendable {
    public let relativeUTF16Range: Range<Int>
    public let isActive: Bool

    public init(relativeUTF16Range: Range<Int>, isActive: Bool) {
        self.relativeUTF16Range = relativeUTF16Range
        self.isActive = isActive
    }
}

/// Something in an editor's text that isn't text, like a tag. It takes one place there, `TextAttachment.character`, and as much
/// room as it says. The editor leaves that room empty for whoever put it there to draw in.
public struct TextAttachment: Equatable, Sendable {
    /// Stands for one in the text: U+FFFC, the object replacement character.
    public static let character: Character = "\u{FFFC}"
    static let unit: UInt16 = 0xFFFC
    public var widthPt: Float
    /// What copying it writes.
    public var copiedText: String

    public init(widthPt: Float, copiedText: String) {
        self.widthPt = widthPt
        self.copiedText = copiedText
    }
}

/// The last thing that was asked of an editor's text, for an owner that has its own idea of what it does.
public enum TextEditKind: Equatable, Sendable {
    case insert, paste, delete, undo, redo
}

/// What an owner that keeps an editor's history itself can do with it. `undo` and `redo` then change nothing here.
public struct TextHistory: Equatable, Sendable {
    public var canUndo: Bool
    public var canRedo: Bool
    public init(canUndo: Bool, canRedo: Bool) {
        self.canUndo = canUndo
        self.canRedo = canRedo
    }
}

public struct TextEditorVisualLine: Equatable, Sendable {
    public let text: String
    public let utf16Range: Range<Int>
    public let yPt: Float
    public let heightPt: Float
    /// The widths of the attachments on it, in order.
    public var attachmentWidths: [Float] = []

    /// A stretch of the line: text, or one attachment.
    struct Piece {
        var range: Range<Int>
        var text: String?
        var x: Float
        var width: Float
    }

    /// The line cut at its attachments, which CoreText knows nothing of.
    func pieces(_ atlas: GlyphAtlas, role: FontRole, sizePt: CGFloat) -> [Piece] {
        let ns = text as NSString
        var pieces: [Piece] = [], start = 0, x: Float = 0, widths = attachmentWidths[...]
        func addText(to end: Int) {
            guard end > start else { return }
            let part = ns.substring(with: NSRange(location: start, length: end - start))
            let width = Float(atlas.measureWidth(text: part, role: role, sizePt: sizePt))
            pieces.append(Piece(range: start..<end, text: part, x: x, width: width))
            x += width
        }
        for i in 0..<ns.length where ns.character(at: i) == TextAttachment.unit {
            guard let width = widths.popFirst() else { break }
            addText(to: i)
            pieces.append(Piece(range: i..<(i + 1), text: nil, x: x, width: width))
            x += width
            start = i + 1
        }
        addText(to: ns.length)
        return pieces
    }
}

public struct TextEditorLayout: Equatable, Sendable {
    public let sourceText: String
    public let maxWidthPt: Float
    public let role: FontRole
    public let fontSizePt: CGFloat
    public let lineHeightPt: Float
    public let lines: [TextEditorVisualLine]
    public let totalHeightPt: Float

    public static func compute(
        text: String,
        atlas: GlyphAtlas,
        role: FontRole,
        fontSizePt: CGFloat,
        lineHeightPt: Float,
        maxWidthPt: Float,
        multiline: Bool = true,
        attachments: [TextAttachment] = []
    ) -> TextEditorLayout {
        let safeW = max(24, maxWidthPt)
        let widths = attachments.map(\.widthPt)
        if !multiline {
            let len = (text as NSString).length
            let line = TextEditorVisualLine(text: text, utf16Range: 0..<len, yPt: 0, heightPt: lineHeightPt, attachmentWidths: widths)
            return TextEditorLayout(
                sourceText: text,
                maxWidthPt: safeW,
                role: role,
                fontSizePt: fontSizePt,
                lineHeightPt: lineHeightPt,
                lines: [line],
                totalHeightPt: lineHeightPt
            )
        }

        let ns = text as NSString
        let totalLen = ns.length
        var lines: [TextEditorVisualLine] = []
        var y: Float = 0
        var paraStart = 0
        var used = 0
        /// How many attachments the next stretch of text has, and their widths.
        func take(_ text: String) -> [Float] {
            guard used < widths.count else { return [] }
            let count = min(text.utf16.reduce(0) { $0 + ($1 == TextAttachment.unit ? 1 : 0) }, widths.count - used)
            defer { used += count }
            return Array(widths[used..<(used + count)])
        }

        while paraStart <= totalLen {
            let nlRange = ns.range(of: "\n", options: [], range: NSRange(location: paraStart, length: totalLen - paraStart))
            let paraEnd = (nlRange.location == NSNotFound) ? totalLen : nlRange.location
            let paraText = ns.substring(with: NSRange(location: paraStart, length: paraEnd - paraStart))

            if paraText.isEmpty {
                lines.append(TextEditorVisualLine(text: "", utf16Range: paraStart..<paraStart, yPt: y, heightPt: lineHeightPt))
                y += lineHeightPt
            } else {
                var paragraph = Paragraph(paraText, role: role, sizePt: fontSizePt, wrap: .stable)
                var inParagraph = take(paraText)[...]
                paragraph.attachmentWidths = Array(inParagraph)
                let para = paraText as NSString
                // A return that isn't a "\n" and ends the text doesn't start a line of its own.
                for line in atlas.layout(paragraph, widthPt: CGFloat(safeW)).lines where !line.utf16Range.isEmpty {
                    let range = line.utf16Range
                    let text = para.substring(with: NSRange(location: range.lowerBound, length: range.count))
                    let count = inParagraph.isEmpty ? 0 : text.utf16.reduce(0) { $0 + ($1 == TextAttachment.unit ? 1 : 0) }
                    lines.append(TextEditorVisualLine(
                        text: text, utf16Range: (paraStart + range.lowerBound)..<(paraStart + range.upperBound), yPt: y,
                        heightPt: lineHeightPt, attachmentWidths: Array(inParagraph.prefix(count))
                    ))
                    inParagraph = inParagraph.dropFirst(count)
                    y += lineHeightPt
                }
            }

            if nlRange.location == NSNotFound { break }
            paraStart = nlRange.location + 1
        }

        if lines.isEmpty {
            lines.append(TextEditorVisualLine(text: "", utf16Range: 0..<0, yPt: 0, heightPt: lineHeightPt))
            y = lineHeightPt
        }

        return TextEditorLayout(
            sourceText: text,
            maxWidthPt: safeW,
            role: role,
            fontSizePt: fontSizePt,
            lineHeightPt: lineHeightPt,
            lines: lines,
            totalHeightPt: y
        )
    }

    public func lineIndex(forUTF16 offset: Int) -> Int {
        for (i, line) in lines.enumerated() {
            if offset >= line.utf16Range.lowerBound && offset <= line.utf16Range.upperBound {
                // Prefer next line if this is an exact boundary and next starts here
                if offset == line.utf16Range.upperBound && i + 1 < lines.count && lines[i + 1].utf16Range.lowerBound == offset {
                    return i + 1
                }
                return i
            }
        }
        return max(0, lines.count - 1)
    }

    public func caretPoint(forUTF16 offset: Int, atlas: GlyphAtlas) -> (xPt: Float, yPt: Float, lineIndex: Int) {
        let idx = lineIndex(forUTF16: offset)
        let line = lines[idx]
        let local = max(0, min((line.text as NSString).length, offset - line.utf16Range.lowerBound))
        return (xPt(of: local, in: line, atlas: atlas), line.yPt, idx)
    }

    /// How far along its line a character starts, counted from the line's own start.
    func xPt(of local: Int, in line: TextEditorVisualLine, atlas: GlyphAtlas) -> Float {
        guard !line.attachmentWidths.isEmpty else {
            return Float(atlas.xOffset(in: line.text, utf16Index: local, role: role, sizePt: fontSizePt))
        }
        let pieces = line.pieces(atlas, role: role, sizePt: fontSizePt)
        guard let piece = pieces.first(where: { local < $0.range.upperBound }) else { return pieces.last.map { $0.x + $0.width } ?? 0 }
        guard let text = piece.text else { return piece.x }
        return piece.x + Float(atlas.xOffset(in: text, utf16Index: local - piece.range.lowerBound, role: role, sizePt: fontSizePt))
    }

    /// Which character boundary of a line is nearest to a point along it, counted from the line's own start.
    func index(atXPt x: CGFloat, in line: TextEditorVisualLine, atlas: GlyphAtlas) -> Int {
        guard !line.attachmentWidths.isEmpty else { return atlas.characterIndex(in: line.text, atXPt: x, role: role, sizePt: fontSizePt) }
        let pieces = line.pieces(atlas, role: role, sizePt: fontSizePt)
        guard let piece = pieces.first(where: { Float(x) < $0.x + $0.width }) else { return (line.text as NSString).length }
        guard let text = piece.text else { return Float(x) < piece.x + piece.width / 2 ? piece.range.lowerBound : piece.range.upperBound }
        return piece.range.lowerBound + atlas.characterIndex(in: text, atXPt: x - CGFloat(piece.x), role: role, sizePt: fontSizePt)
    }

    /// Where each attachment is, from the top left of the text, in order.
    public func attachmentFrames(atlas: GlyphAtlas) -> [CGRect] {
        lines.flatMap { line in
            line.attachmentWidths.isEmpty ? [] : line.pieces(atlas, role: role, sizePt: fontSizePt).filter { $0.text == nil }.map {
                CGRect(x: CGFloat($0.x), y: CGFloat(line.yPt), width: CGFloat($0.width), height: CGFloat(line.heightPt))
            }
        }
    }

    public func utf16Offset(atLocalPoint pt: CGPoint, atlas: GlyphAtlas) -> Int {
        guard !lines.isEmpty else { return 0 }
        let idx = max(0, min(lines.count - 1, Int(floorf(Float(pt.y) / max(1, lineHeightPt)))))
        let line = lines[idx]
        let local = index(atXPt: pt.x, in: line, atlas: atlas)
        return line.utf16Range.lowerBound + local
    }
}

/// Pure AppKit-free UTF-16/grapheme-safe text editor engine supporting macOS `NSTextInputClient` IME,
/// multi-clause CJK underlines, dead-key cancel restoration, coalesced undo/redo, Emacs kill-ring (`⌃K`/`⌃Y`),
/// anchor-preserving word/line selection, and scrollable multiline viewports.
public struct TextEditorState: Equatable, Sendable {
    private struct Snapshot: Equatable, Sendable {
        let text: String
        let selectionUTF16: Range<Int>
        let anchorUTF16: Int
    }

    public private(set) var text: String
    public private(set) var selectionUTF16: Range<Int>
    public private(set) var selectionAnchorUTF16: Int
    public private(set) var markedRangeUTF16: Range<Int>?
    public private(set) var markedSelectedRangeUTF16: Range<Int> = 0..<0
    public private(set) var markedClauses: [MarkedClauseSpan] = []
    public var preferredCaretXPt: Float?
    public var scrollX: Float = 0
    public var scrollY: Float = 0
    public var lastEditWallTime: TimeInterval
    /// What each `TextAttachment.character` in the text stands for, in order.
    public var attachments: [TextAttachment] = []
    /// Set by each edit. An owner that wants to know what one was clears it first.
    public var lastEdit: TextEditKind?
    /// Set by an owner that keeps the history itself: undo and redo then only say so in `lastEdit`.
    public var ownedHistory: TextHistory?

    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private var lastCoalescedInsertTime: TimeInterval = 0
    private var preCompositionText: String?
    private var preCompositionSelection: Range<Int>?
    private var killBuffer: String = ""

    public var utf16Length: Int { (text as NSString).length }
    public var caretUTF16: Int {
        selectionAnchorUTF16 == selectionUTF16.lowerBound ? selectionUTF16.upperBound : selectionUTF16.lowerBound
    }
    public var hasMarkedText: Bool { markedRangeUTF16 != nil }
    public var canUndo: Bool { ownedHistory?.canUndo ?? !undoStack.isEmpty }
    public var canRedo: Bool { ownedHistory?.canRedo ?? !redoStack.isEmpty }

    public init(text: String = "", now: TimeInterval = Date().timeIntervalSinceReferenceDate) {
        self.text = text
        let len = (text as NSString).length
        self.selectionUTF16 = len..<len
        self.selectionAnchorUTF16 = len
        self.lastEditWallTime = now
    }

    public mutating func setText(_ newText: String, selectAll: Bool = false, now: TimeInterval = Date().timeIntervalSinceReferenceDate) {
        text = newText
        let len = (newText as NSString).length
        selectionUTF16 = selectAll ? 0..<len : len..<len
        selectionAnchorUTF16 = selectAll ? 0 : len
        markedRangeUTF16 = nil
        markedClauses = []
        preCompositionText = nil
        preCompositionSelection = nil
        undoStack.removeAll()
        redoStack.removeAll()
        lastEditWallTime = now
    }

    public var selectedText: String {
        guard !selectionUTF16.isEmpty else { return "" }
        let ns = text as NSString
        let lo = max(0, min(ns.length, selectionUTF16.lowerBound))
        let hi = max(lo, min(ns.length, selectionUTF16.upperBound))
        return ns.substring(with: NSRange(location: lo, length: hi - lo))
    }

    /// The selection as copying writes it: each attachment as its own text.
    public var copiedText: String {
        let selected = selectedText
        guard !attachments.isEmpty, selected.contains(TextAttachment.character) else { return selected }
        let before = substring(inUTF16Range: 0..<selectionUTF16.lowerBound).reduce(0) { $0 + ($1 == TextAttachment.character ? 1 : 0) }
        var left = attachments.dropFirst(before)
        return selected.reduce(into: "") { $0 += $1 == TextAttachment.character ? left.popFirst()?.copiedText ?? "" : String($1) }
    }

    /// Puts in what an owner made of the last edit, keeping the history that edit left.
    public mutating func revise(text newText: String, selection: Range<Int>, anchor: Int) {
        text = newText
        setSelection(utf16Range: selection, anchor: anchor)
    }

    /// Inserts text from the clipboard.
    public mutating func paste(_ string: String) {
        insertText(string)
        lastEdit = .paste
    }

    public func substring(inUTF16Range range: Range<Int>) -> String {
        let ns = text as NSString
        let lo = max(0, min(ns.length, range.lowerBound))
        let hi = max(lo, min(ns.length, range.upperBound))
        return ns.substring(with: NSRange(location: lo, length: hi - lo))
    }

    // MARK: - Grapheme-Safe Navigation Helpers

    private func clampGrapheme(_ utf16Offset: Int) -> Int {
        let ns = text as NSString
        let clamped = max(0, min(ns.length, utf16Offset))
        if clamped == 0 || clamped == ns.length { return clamped }
        let r = ns.rangeOfComposedCharacterSequence(at: clamped)
        if clamped > r.location && clamped < r.location + r.length {
            return r.location
        }
        return clamped
    }

    private func prevGrapheme(from offset: Int) -> Int {
        guard offset > 0 else { return 0 }
        let ns = text as NSString
        let clamped = min(ns.length, offset)
        let r = ns.rangeOfComposedCharacterSequence(at: clamped - 1)
        return r.location
    }

    private func nextGrapheme(from offset: Int) -> Int {
        let ns = text as NSString
        guard offset < ns.length else { return ns.length }
        let r = ns.rangeOfComposedCharacterSequence(at: max(0, offset))
        return min(ns.length, r.location + max(1, r.length))
    }

    private func containsNonLatinScript(_ str: String) -> Bool {
        for scalar in str.unicodeScalars {
            let v = scalar.value
            // CJK Unified Ideographs, Hiragana, Katakana, Hangul, Thai, Arabic, Hebrew, Devanagari
            if (v >= 0x0590 && v <= 0x0EFF) || (v >= 0x3000 && v <= 0x9FFF) || (v >= 0xAC00 && v <= 0xD7AF) {
                return true
            }
        }
        return false
    }

    private func tokenizerWordRanges() -> [Range<Int>] {
        let cfStr = text as CFString
        let fullRange = CFRange(location: 0, length: CFStringGetLength(cfStr))
        guard fullRange.length > 0,
              let tok = CFStringTokenizerCreate(kCFAllocatorDefault, cfStr, fullRange, kCFStringTokenizerUnitWordBoundary, Locale.current as CFLocale) else {
            return []
        }
        var ranges: [Range<Int>] = []
        var tokenType = CFStringTokenizerAdvanceToNextToken(tok)
        while tokenType != [] {
            let r = CFStringTokenizerGetCurrentTokenRange(tok)
            if r.location != kCFNotFound && r.length > 0 {
                ranges.append(r.location..<(r.location + r.length))
            }
            tokenType = CFStringTokenizerAdvanceToNextToken(tok)
        }
        return ranges
    }

    private func wordStart(before offset: Int) -> Int {
        let ns = text as NSString
        var i = max(0, min(ns.length, offset))
        guard i > 0 else { return 0 }
        if containsNonLatinScript(text) {
            let ws = CharacterSet.whitespacesAndNewlines
            let ranges = tokenizerWordRanges()
            for r in ranges.reversed() where r.lowerBound < i {
                let s = ns.substring(with: NSRange(location: r.lowerBound, length: r.count))
                if s.unicodeScalars.allSatisfy({ ws.contains($0) }) { continue }
                return r.lowerBound
            }
            return 0
        }
        let ws = CharacterSet.whitespacesAndNewlines
        let word = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_"))
        while i > 0 {
            let p = prevGrapheme(from: i)
            let s = ns.substring(with: NSRange(location: p, length: i - p))
            if s.unicodeScalars.allSatisfy({ ws.contains($0) }) { i = p } else { break }
        }
        guard i > 0 else { return 0 }
        // An attachment is a word of its own.
        if ns.character(at: i - 1) == TextAttachment.unit { return i == offset ? i - 1 : i }
        let firstP = prevGrapheme(from: i)
        let firstS = ns.substring(with: NSRange(location: firstP, length: i - firstP))
        let isWord = firstS.unicodeScalars.contains { word.contains($0) }
        while i > 0, ns.character(at: i - 1) != TextAttachment.unit {
            let p = prevGrapheme(from: i)
            let s = ns.substring(with: NSRange(location: p, length: i - p))
            let match = isWord ? s.unicodeScalars.contains { word.contains($0) }
                               : (!s.unicodeScalars.allSatisfy { ws.contains($0) } && !s.unicodeScalars.contains { word.contains($0) })
            if match { i = p } else { break }
        }
        return i
    }

    private func wordEnd(after offset: Int) -> Int {
        let ns = text as NSString
        var i = max(0, min(ns.length, offset))
        guard i < ns.length else { return ns.length }
        if containsNonLatinScript(text) {
            let ws = CharacterSet.whitespacesAndNewlines
            let ranges = tokenizerWordRanges()
            for r in ranges where r.upperBound > i {
                let s = ns.substring(with: NSRange(location: r.lowerBound, length: r.count))
                if s.unicodeScalars.allSatisfy({ ws.contains($0) }) { continue }
                return r.upperBound
            }
            return ns.length
        }
        let ws = CharacterSet.whitespacesAndNewlines
        let word = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_"))
        while i < ns.length {
            let n = nextGrapheme(from: i)
            let s = ns.substring(with: NSRange(location: i, length: n - i))
            if s.unicodeScalars.allSatisfy({ ws.contains($0) }) { i = n } else { break }
        }
        guard i < ns.length else { return ns.length }
        if ns.character(at: i) == TextAttachment.unit { return i == offset ? i + 1 : i }
        let firstN = nextGrapheme(from: i)
        let firstS = ns.substring(with: NSRange(location: i, length: firstN - i))
        let isWord = firstS.unicodeScalars.contains { word.contains($0) }
        while i < ns.length, ns.character(at: i) != TextAttachment.unit {
            let n = nextGrapheme(from: i)
            let s = ns.substring(with: NSRange(location: i, length: n - i))
            let match = isWord ? s.unicodeScalars.contains { word.contains($0) }
                               : (!s.unicodeScalars.allSatisfy { ws.contains($0) } && !s.unicodeScalars.contains { word.contains($0) })
            if match { i = n } else { break }
        }
        return i
    }

    // MARK: - Undo / Redo

    private mutating func pushUndoSnapshot(coalesce: Bool, now: TimeInterval) {
        if coalesce && !undoStack.isEmpty && (now - lastCoalescedInsertTime) < 0.75 {
            lastCoalescedInsertTime = now
            return
        }
        let snap = Snapshot(text: text, selectionUTF16: selectionUTF16, anchorUTF16: selectionAnchorUTF16)
        if undoStack.last != snap {
            undoStack.append(snap)
            if undoStack.count > 128 { undoStack.removeFirst() }
        }
        redoStack.removeAll()
        lastCoalescedInsertTime = coalesce ? now : 0
    }

    public mutating func undo(now: TimeInterval = Date().timeIntervalSinceReferenceDate) -> Bool {
        unmarkText()
        lastEdit = .undo
        guard ownedHistory == nil else { return false }
        guard let prev = undoStack.popLast() else { return false }
        redoStack.append(Snapshot(text: text, selectionUTF16: selectionUTF16, anchorUTF16: selectionAnchorUTF16))
        text = prev.text
        selectionUTF16 = prev.selectionUTF16
        selectionAnchorUTF16 = prev.anchorUTF16
        preferredCaretXPt = nil
        lastEditWallTime = now
        return true
    }

    public mutating func redo(now: TimeInterval = Date().timeIntervalSinceReferenceDate) -> Bool {
        unmarkText()
        lastEdit = .redo
        guard ownedHistory == nil else { return false }
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(Snapshot(text: text, selectionUTF16: selectionUTF16, anchorUTF16: selectionAnchorUTF16))
        text = next.text
        selectionUTF16 = next.selectionUTF16
        selectionAnchorUTF16 = next.anchorUTF16
        preferredCaretXPt = nil
        lastEditWallTime = now
        return true
    }

    // MARK: - IME & Text Mutation (`NSTextInputClient` Semantics)

    public mutating func insertText(
        _ string: String,
        replacementRangeUTF16: Range<Int>? = nil,
        now: TimeInterval = Date().timeIntervalSinceReferenceDate
    ) {
        let targetRange: Range<Int>
        if let rr = replacementRangeUTF16 {
            let len = utf16Length
            let lo = max(0, min(len, rr.lowerBound))
            let hi = max(lo, min(len, rr.upperBound))
            targetRange = lo..<hi
        } else if let mr = markedRangeUTF16 {
            targetRange = mr
        } else {
            targetRange = selectionUTF16
        }

        lastEdit = string.isEmpty ? .delete : .insert
        let coalesce = (markedRangeUTF16 == nil && targetRange.isEmpty && string.count == 1 && string != "\n")
        pushUndoSnapshot(coalesce: coalesce, now: now)

        let ns = text as NSString
        text = ns.replacingCharacters(
            in: NSRange(location: targetRange.lowerBound, length: targetRange.count),
            with: string
        )
        let newPos = targetRange.lowerBound + (string as NSString).length
        selectionUTF16 = newPos..<newPos
        selectionAnchorUTF16 = newPos
        markedRangeUTF16 = nil
        markedSelectedRangeUTF16 = 0..<0
        markedClauses = []
        preCompositionText = nil
        preCompositionSelection = nil
        preferredCaretXPt = nil
        lastEditWallTime = now
    }

    public mutating func setMarkedText(
        _ string: String,
        selectedRangeRelative: Range<Int>,
        replacementRangeUTF16: Range<Int>? = nil,
        clauses: [MarkedClauseSpan] = [],
        now: TimeInterval = Date().timeIntervalSinceReferenceDate
    ) {
        if markedRangeUTF16 == nil {
            preCompositionText = text
            preCompositionSelection = selectionUTF16
            pushUndoSnapshot(coalesce: false, now: now)
        }

        let targetRange: Range<Int>
        if let rr = replacementRangeUTF16 {
            let len = utf16Length
            let lo = max(0, min(len, rr.lowerBound))
            let hi = max(lo, min(len, rr.upperBound))
            targetRange = lo..<hi
        } else if let mr = markedRangeUTF16 {
            targetRange = mr
        } else {
            targetRange = selectionUTF16
        }

        if string.isEmpty {
            // Cancel composition safely: restore pre-composition text without leaving a spurious undo entry
            if let saved = preCompositionText, let savedSel = preCompositionSelection {
                text = saved
                selectionUTF16 = savedSel
                selectionAnchorUTF16 = savedSel.lowerBound
                if let last = undoStack.last, last.text == saved && last.selectionUTF16 == savedSel {
                    undoStack.removeLast()
                }
            } else {
                let ns = text as NSString
                text = ns.replacingCharacters(in: NSRange(location: targetRange.lowerBound, length: targetRange.count), with: "")
                selectionUTF16 = targetRange.lowerBound..<targetRange.lowerBound
                selectionAnchorUTF16 = targetRange.lowerBound
            }
            markedRangeUTF16 = nil
            markedSelectedRangeUTF16 = 0..<0
            markedClauses = []
            preCompositionText = nil
            preCompositionSelection = nil
            lastEditWallTime = now
            return
        }

        let ns = text as NSString
        text = ns.replacingCharacters(in: NSRange(location: targetRange.lowerBound, length: targetRange.count), with: string)
        let strLen = (string as NSString).length
        let mrStart = targetRange.lowerBound
        let mrEnd = mrStart + strLen
        markedRangeUTF16 = mrStart..<mrEnd
        let relLo = max(0, min(strLen, selectedRangeRelative.lowerBound))
        let relHi = max(relLo, min(strLen, selectedRangeRelative.upperBound))
        markedSelectedRangeUTF16 = relLo..<relHi
        markedClauses = clauses
        selectionUTF16 = (mrStart + relLo)..<(mrStart + relHi)
        selectionAnchorUTF16 = mrStart + relLo
        preferredCaretXPt = nil
        lastEditWallTime = now
    }

    public mutating func unmarkText() {
        markedRangeUTF16 = nil
        markedSelectedRangeUTF16 = 0..<0
        markedClauses = []
        preCompositionText = nil
        preCompositionSelection = nil
    }

    public mutating func setSelection(utf16Range: Range<Int>, anchor: Int? = nil, now: TimeInterval = Date().timeIntervalSinceReferenceDate) {
        let lo = clampGrapheme(utf16Range.lowerBound)
        let hi = clampGrapheme(max(lo, utf16Range.upperBound))
        selectionUTF16 = lo..<hi
        selectionAnchorUTF16 = clampGrapheme(anchor ?? lo)
        preferredCaretXPt = nil
        lastEditWallTime = now
    }

    public mutating func selectWord(atUTF16 offset: Int, now: TimeInterval = Date().timeIntervalSinceReferenceDate) {
        let lo = wordStart(before: nextGrapheme(from: offset))
        let hi = wordEnd(after: lo)
        setSelection(utf16Range: lo..<hi, anchor: lo, now: now)
    }

    public mutating func selectLine(atUTF16 offset: Int, layout: TextEditorLayout? = nil, now: TimeInterval = Date().timeIntervalSinceReferenceDate) {
        let lo = lineStartOffset(for: offset, layout: layout)
        let hi = lineEndOffset(for: offset, layout: layout)
        setSelection(utf16Range: lo..<hi, anchor: lo, now: now)
    }

    /// Ensures the active caret remains inside the visible inner viewport by adjusting `scrollX`/`scrollY`.
    public mutating func ensureCaretVisible(
        viewportWidth: Float,
        viewportHeight: Float,
        layout: TextEditorLayout,
        atlas: GlyphAtlas,
        multiline: Bool
    ) {
        let pt = layout.caretPoint(forUTF16: caretUTF16, atlas: atlas)
        if multiline {
            let maxY = max(0, layout.totalHeightPt - viewportHeight)
            scrollY = max(0, min(maxY, scrollY))
            if pt.yPt < scrollY {
                scrollY = max(0, pt.yPt - 4)
            } else if pt.yPt + layout.lineHeightPt > scrollY + viewportHeight {
                scrollY = min(maxY, pt.yPt + layout.lineHeightPt - viewportHeight + 4)
            }
            scrollX = 0
        } else {
            let lineW = layout.lines.first.map { line in
                line.attachmentWidths.isEmpty ? Float(atlas.measureWidth(text: line.text, role: layout.role, sizePt: layout.fontSizePt))
                    : layout.xPt(of: (line.text as NSString).length, in: line, atlas: atlas)
            } ?? 0
            let maxX = max(0, lineW - viewportWidth + 12)
            scrollX = max(0, min(maxX, scrollX))
            if pt.xPt < scrollX + 4 {
                scrollX = max(0, pt.xPt - 12)
            } else if pt.xPt > scrollX + viewportWidth - 8 {
                scrollX = min(maxX, pt.xPt - viewportWidth + 16)
            }
            scrollY = 0
        }
    }

    // MARK: - Command Execution

    public mutating func perform(
        _ command: TextEditorCommand,
        layout: TextEditorLayout? = nil,
        atlas: GlyphAtlas? = nil,
        now: TimeInterval = Date().timeIntervalSinceReferenceDate
    ) {
        let len = utf16Length
        switch command {
        case .undo:
            _ = undo(now: now)
        case .redo:
            _ = redo(now: now)
        case .selectAll:
            unmarkText()
            setSelection(utf16Range: 0..<len, anchor: 0, now: now)
        case .insertNewline:
            insertText("\n", now: now)
        case .insertTab:
            insertText("    ", now: now)
        case .pageUp, .pageDown:
            if let layout, let atlas {
                let jump = (command == .pageUp) ? -8 : 8
                let caret = caretUTF16
                let pt = layout.caretPoint(forUTF16: caret, atlas: atlas)
                let nextLine = max(0, min(layout.lines.count - 1, pt.lineIndex + jump))
                let target = layout.lines[nextLine]
                let local = layout.index(atXPt: CGFloat(pt.xPt), in: target, atlas: atlas)
                let pos = target.utf16Range.lowerBound + local
                setSelection(utf16Range: pos..<pos, anchor: pos, now: now)
            }
        case .moveLeft:
            let pos = selectionUTF16.isEmpty ? prevGrapheme(from: selectionUTF16.lowerBound) : selectionUTF16.lowerBound
            setSelection(utf16Range: pos..<pos, anchor: pos, now: now)
        case .moveRight:
            let pos = selectionUTF16.isEmpty ? nextGrapheme(from: selectionUTF16.upperBound) : selectionUTF16.upperBound
            setSelection(utf16Range: pos..<pos, anchor: pos, now: now)
        case .moveLeftAndModifySelection:
            let newHead = prevGrapheme(from: caretUTF16)
            setSelection(utf16Range: min(selectionAnchorUTF16, newHead)..<max(selectionAnchorUTF16, newHead), anchor: selectionAnchorUTF16, now: now)
        case .moveRightAndModifySelection:
            let newHead = nextGrapheme(from: caretUTF16)
            setSelection(utf16Range: min(selectionAnchorUTF16, newHead)..<max(selectionAnchorUTF16, newHead), anchor: selectionAnchorUTF16, now: now)
        case .moveWordLeft:
            let pos = wordStart(before: selectionUTF16.lowerBound)
            setSelection(utf16Range: pos..<pos, anchor: pos, now: now)
        case .moveWordRight:
            let pos = wordEnd(after: selectionUTF16.upperBound)
            setSelection(utf16Range: pos..<pos, anchor: pos, now: now)
        case .moveWordLeftAndModifySelection:
            let newHead = wordStart(before: caretUTF16)
            setSelection(utf16Range: min(selectionAnchorUTF16, newHead)..<max(selectionAnchorUTF16, newHead), anchor: selectionAnchorUTF16, now: now)
        case .moveWordRightAndModifySelection:
            let newHead = wordEnd(after: caretUTF16)
            setSelection(utf16Range: min(selectionAnchorUTF16, newHead)..<max(selectionAnchorUTF16, newHead), anchor: selectionAnchorUTF16, now: now)
        case .moveToBeginningOfDocument:
            setSelection(utf16Range: 0..<0, anchor: 0, now: now)
        case .moveToEndOfDocument:
            setSelection(utf16Range: len..<len, anchor: len, now: now)
        case .moveToBeginningOfDocumentAndModifySelection:
            setSelection(utf16Range: 0..<selectionAnchorUTF16, anchor: selectionAnchorUTF16, now: now)
        case .moveToEndOfDocumentAndModifySelection:
            setSelection(utf16Range: selectionAnchorUTF16..<len, anchor: selectionAnchorUTF16, now: now)
        case .moveToBeginningOfLine:
            let pos = lineStartOffset(for: caretUTF16, layout: layout)
            setSelection(utf16Range: pos..<pos, anchor: pos, now: now)
        case .moveToEndOfLine:
            let pos = lineEndOffset(for: caretUTF16, layout: layout)
            setSelection(utf16Range: pos..<pos, anchor: pos, now: now)
        case .moveToBeginningOfLineAndModifySelection:
            let newHead = lineStartOffset(for: caretUTF16, layout: layout)
            setSelection(utf16Range: min(selectionAnchorUTF16, newHead)..<max(selectionAnchorUTF16, newHead), anchor: selectionAnchorUTF16, now: now)
        case .moveToEndOfLineAndModifySelection:
            let newHead = lineEndOffset(for: caretUTF16, layout: layout)
            setSelection(utf16Range: min(selectionAnchorUTF16, newHead)..<max(selectionAnchorUTF16, newHead), anchor: selectionAnchorUTF16, now: now)
        case .moveUp, .moveDown, .moveUpAndModifySelection, .moveDownAndModifySelection:
            let delta = (command == .moveUp || command == .moveUpAndModifySelection) ? -1 : 1
            let modify = (command == .moveUpAndModifySelection || command == .moveDownAndModifySelection)
            if let layout, let atlas {
                let caret = caretUTF16
                let pt = layout.caretPoint(forUTF16: caret, atlas: atlas)
                let stickyX = preferredCaretXPt ?? pt.xPt
                let nextLine = pt.lineIndex + delta
                let newHead: Int
                if nextLine < 0 {
                    newHead = 0
                } else if nextLine >= layout.lines.count {
                    newHead = len
                } else {
                    let target = layout.lines[nextLine]
                    let local = layout.index(atXPt: CGFloat(stickyX), in: target, atlas: atlas)
                    newHead = target.utf16Range.lowerBound + local
                }
                if modify {
                    setSelection(utf16Range: min(selectionAnchorUTF16, newHead)..<max(selectionAnchorUTF16, newHead), anchor: selectionAnchorUTF16, now: now)
                } else {
                    setSelection(utf16Range: newHead..<newHead, anchor: newHead, now: now)
                }
                preferredCaretXPt = stickyX
            }
        case .deleteBackward:
            if !selectionUTF16.isEmpty {
                insertText("", replacementRangeUTF16: selectionUTF16, now: now)
            } else if selectionUTF16.lowerBound > 0 {
                let p = prevGrapheme(from: selectionUTF16.lowerBound)
                insertText("", replacementRangeUTF16: p..<selectionUTF16.lowerBound, now: now)
            }
        case .deleteForward:
            if !selectionUTF16.isEmpty {
                insertText("", replacementRangeUTF16: selectionUTF16, now: now)
            } else if selectionUTF16.upperBound < len {
                let n = nextGrapheme(from: selectionUTF16.upperBound)
                insertText("", replacementRangeUTF16: selectionUTF16.upperBound..<n, now: now)
            }
        case .deleteWordBackward:
            if !selectionUTF16.isEmpty {
                insertText("", replacementRangeUTF16: selectionUTF16, now: now)
            } else {
                let p = wordStart(before: selectionUTF16.lowerBound)
                insertText("", replacementRangeUTF16: p..<selectionUTF16.lowerBound, now: now)
            }
        case .deleteWordForward:
            if !selectionUTF16.isEmpty {
                insertText("", replacementRangeUTF16: selectionUTF16, now: now)
            } else {
                let n = wordEnd(after: selectionUTF16.upperBound)
                insertText("", replacementRangeUTF16: selectionUTF16.upperBound..<n, now: now)
            }
        case .deleteToBeginningOfLine:
            let s = lineStartOffset(for: selectionUTF16.lowerBound, layout: layout)
            insertText("", replacementRangeUTF16: s..<selectionUTF16.upperBound, now: now)
        case .deleteToEndOfLine, .deleteToEndOfParagraph:
            let e = lineEndOffset(for: selectionUTF16.upperBound, layout: layout)
            let range = selectionUTF16.lowerBound..<max(selectionUTF16.upperBound, e)
            if !range.isEmpty {
                killBuffer = substring(inUTF16Range: range)
                insertText("", replacementRangeUTF16: range, now: now)
            }
        case .yank:
            if !killBuffer.isEmpty {
                insertText(killBuffer, now: now)
            }
        case .transpose:
            guard selectionUTF16.isEmpty else { return }
            let pos = selectionUTF16.lowerBound
            guard pos > 0 && pos < len else { return }
            let left = prevGrapheme(from: pos)
            let right = nextGrapheme(from: pos)
            let a = substring(inUTF16Range: left..<pos)
            let b = substring(inUTF16Range: pos..<right)
            insertText(b + a, replacementRangeUTF16: left..<right, now: now)
        }
    }

    private func lineStartOffset(for offset: Int, layout: TextEditorLayout?) -> Int {
        if let layout {
            return layout.lines[layout.lineIndex(forUTF16: offset)].utf16Range.lowerBound
        }
        let ns = text as NSString
        let search = NSRange(location: 0, length: max(0, min(ns.length, offset)))
        let nl = ns.range(of: "\n", options: .backwards, range: search)
        return nl.location == NSNotFound ? 0 : nl.location + 1
    }

    private func lineEndOffset(for offset: Int, layout: TextEditorLayout?) -> Int {
        if let layout {
            return layout.lines[layout.lineIndex(forUTF16: offset)].utf16Range.upperBound
        }
        let ns = text as NSString
        let clamped = max(0, min(ns.length, offset))
        let nl = ns.range(of: "\n", options: [], range: NSRange(location: clamped, length: ns.length - clamped))
        return nl.location == NSNotFound ? ns.length : nl.location
    }
}
