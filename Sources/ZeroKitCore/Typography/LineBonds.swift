import Foundation

/// What ending a line somewhere would split. The word lists and rules are Good Rag's (github.com/jeanxcrj/good-rag),
/// MIT, Copyright (c) 2026 Jean Chen; see docs/zerokit/LICENSE-GOOD-RAG.
enum LineBonds {
    enum Join: UInt8 {
        case none, medium, name, preposition, strong
        /// After the hyphen in "one-click", and where that leaves a stub of a letter or two, as in "e-mail".
        case compound, stub

        func cost(_ settings: RagSettings) -> Double {
            switch self {
            case .none: 0
            case .medium: settings.medium
            case .name: settings.name
            case .preposition: settings.preposition
            case .strong: settings.article
            case .compound: settings.compound
            case .stub: settings.compound * 2
            }
        }
    }

    private enum Small { case title, strong, preposition, medium }
    /// The small words by their letters, packed: none is longer than eight.
    private static let small: [UInt64: Small] = {
        var small: [UInt64: Small] = [:]
        func add(_ kind: Small, _ words: String) {
            for word in words.split(separator: " ") { small[packed(Array(word.utf16)[...])] = kind }
        }
        add(.title, "mr. mrs. ms. dr. st. mt. no. p. pp. fig.")
        add(.strong, "a an the this these those every each no mr mrs ms dr st mt vs p pp fig")
        add(.preposition, "of to in on at by for with from into onto upon about over under than via per like my your his her its our their")
        add(.medium, "and or but nor as if so i we you he she it they is am are was were be been not very more most such")
        return small
    }()
    /// A word of up to eight ASCII characters in lower case as one number, 0 for any other.
    private static func packed(_ word: ArraySlice<UInt16>) -> UInt64 {
        guard word.count <= 8 else { return 0 }
        var key: UInt64 = 0
        for unit in word {
            guard unit < 0x80 else { return 0 }
            key = key << 8 | UInt64(unit >= 0x41 && unit <= 0x5A ? unit | 0x20 : unit)
        }
        return key
    }

    /// What ending a line after word `i` would split. The lists of small words are English only.
    static func after(_ words: [String], _ i: Int) -> Join {
        guard i + 1 < words.count else { return .none }
        let units = words.map { Array($0.utf16)[...] }
        return after(units[i], before: i > 0 ? units[i - 1] : nil, next: units[i + 1], isEnglish: true)
    }

    private static func after(_ word: ArraySlice<UInt16>, before: ArraySlice<UInt16>?, next: ArraySlice<UInt16>, isEnglish: Bool) -> Join {
        if let first = next.first, first == 0x2013 || first == 0x2014 || first == 0x2D { return .strong }
        var clean = word
        while let first = clean.first, first == 0x5B || opens(first) { clean.removeFirst() }
        while let last = clean.last, last == 0x5D || closes(last) { clean.removeLast() }
        let isOpen = !(clean.last.map { isStop($0) || isPause($0) } ?? false)
        let small = isEnglish ? small[packed(clean)] : nil
        if small == .title || isOpen && small == .strong { return .strong }
        if isOpen, isNumber(word) { return .strong }
        if word.count == 1, let c = word.first, c == 0x26 || isASCIILetter(c) { return .strong }
        if isOpen, small == .preposition { return .preposition }
        if isOpen, small == .medium { return .medium }
        if let last = lastMark(word), isStop(last) || isPause(last) { return .none }
        if let before, isCapital(word), isCapital(next), !(lastMark(before).map(isStop) ?? false) { return .name }
        return .none
    }

    /// ( " ' and curly opening quotes, and their closing ones.
    private static func opens(_ unit: UInt16) -> Bool { unit == 0x28 || unit == 0x22 || unit == 0x27 || unit == 0x2018 || unit == 0x201C }
    private static func closes(_ unit: UInt16) -> Bool { unit == 0x29 || unit == 0x22 || unit == 0x27 || unit == 0x2019 || unit == 0x201D }
    /// . ! ? and , ; :
    private static func isStop(_ unit: UInt16) -> Bool { unit == 0x2E || unit == 0x21 || unit == 0x3F }
    private static func isPause(_ unit: UInt16) -> Bool { unit == 0x2C || unit == 0x3B || unit == 0x3A }
    private static func isDigit(_ unit: UInt16) -> Bool { unit >= 0x30 && unit <= 0x39 }
    private static func isASCIILetter(_ unit: UInt16) -> Bool { unit | 0x20 >= 0x61 && unit | 0x20 <= 0x7A }

    private static func isNumber(_ word: ArraySlice<UInt16>) -> Bool {
        var rest = word
        // ( $ £ €
        if let first = rest.first, first == 0x28 || first == 0x24 || first == 0xA3 || first == 0x20AC { rest.removeFirst() }
        guard let first = rest.first, isDigit(first) else { return false }
        // . , : / %
        return rest.allSatisfy { isDigit($0) || $0 == 0x2E || $0 == 0x2C || $0 == 0x3A || $0 == 0x2F || $0 == 0x25 }
    }
    private static func isCapital(_ word: ArraySlice<UInt16>) -> Bool {
        var rest = word
        if let first = rest.first, opens(first) { rest.removeFirst() }
        return rest.first.map { $0 >= 0x41 && $0 <= 0x5A } ?? false
    }
    /// What it ends in, before a closing quote or bracket.
    private static func lastMark(_ word: ArraySlice<UInt16>) -> UInt16? {
        guard let last = word.last, closes(last) else { return word.last }
        return word.dropLast().last
    }

    /// What each end in `ends` would split, in a text of UTF-16 code units.
    static func all(units: [UInt16], ends: [Int], isEnglish: Bool, isSpace: (UInt16) -> Bool) -> [Join] {
        var joins: [Join] = [], words: [ArraySlice<UInt16>] = [], wordOf: [Int] = [], start = 0
        for (i, end) in ends.enumerated() {
            let isWordEnd = end == units.count || isSpace(units[end - 1])
            wordOf.append(isWordEnd ? words.count : -1)
            guard isWordEnd else { continue }
            var visible = end
            while visible > start, isSpace(units[visible - 1]) { visible -= 1 }
            words.append(units[start..<visible])
            start = i + 1 < ends.count ? end : start
        }
        for (i, end) in ends.enumerated() {
            if end == units.count {
                joins.append(.none)
            } else if wordOf[i] >= 0 {
                let word = wordOf[i]
                joins.append(word + 1 < words.count ? after(words[word], before: word > 0 ? words[word - 1] : nil, next: words[word + 1], isEnglish: isEnglish) : .none)
            } else {
                joins.append(inside(units, from: i == 0 ? 0 : ends[i - 1], end))
            }
        }
        return joins
    }

    /// Breaking where there's no space: after a hyphen or a slash, or between Chinese, Japanese or Thai words.
    private static func inside(_ units: [UInt16], from: Int, _ end: Int) -> Join {
        let before = units[end - 1], next = units[end]
        if next == 0x2013 || next == 0x2014 { return .strong }
        if before == 0x2014 { return .none }
        let isLatin = { (unit: UInt16) in unit < 0x0E00 || (unit >= 0x2000 && unit < 0x2E80) }
        guard isLatin(before), isLatin(next) else { return before >= 0x30 && before <= 0x39 ? .strong : .none }
        guard before == 0x2D || before == 0x2010 else { return .compound }
        let letters = { (unit: UInt16) in Unicode.Scalar(unit)?.properties.isAlphabetic ?? false }
        return min(units[from..<end].filter(letters).count, units[end...].prefix(3).prefix(while: letters).count) < 3 ? .stub : .compound
    }

    static func isHangul(_ unit: UInt16) -> Bool { unit >= 0xAC00 && unit <= 0xD7AF || unit >= 0x1100 && unit <= 0x11FF || unit >= 0x3130 && unit <= 0x318F }

    private static func isSquare(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x2E80...0x2FDF, 0x3000...0x312F, 0x31A0...0x9FFF, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFFEF, 0xD840...0xD88F: true
        default: false
        }
    }
    /// Chinese, Japanese, and scripts whose letters join: Arabic, Syriac, N'Ko, Mongolian, Adlam and those of
    /// northern India.
    static func keepsItsSpacing(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x0600...0x07FF, 0x08A0...0x0A7F, 0x1800...0x18AF, 0xFB50...0xFDFF, 0xFE70...0xFEFC, 0xD83A: true
        default: isSquare(unit)
        }
    }
    /// Whether most of the text is Chinese or Japanese, a character being about as wide as two letters.
    static func isMostlySquare(_ units: [UInt16]) -> Bool {
        var square = 0, other = 0
        for unit in units {
            if unit < 0x80 { other += isASCIILetter(unit) ? 1 : 0 } else if isSquare(unit) { square += 1 } else if Unicode.Scalar(unit)?.properties.isAlphabetic ?? false { other += 1 }
        }
        return square * 2 > other
    }
}

/// A text cut everywhere a line may end, measured. Totals up to each piece, so any line costs two subtractions.
struct LinePieces {
    private(set) var count = 0
    /// Where each starts, in UTF-16 code units.
    private(set) var start: [Int32] = []
    private(set) var joins: [LineBonds.Join] = []
    private(set) var widest = 0.0
    private(set) var width = [0.0]
    private(set) var space = [0.0]
    private(set) var letters: [Int32] = [0]
    private(set) var spaces: [Int32] = [0]
    /// How many end after a hyphen, so a line of nothing but "one-" and "click" counts as one word.
    private(set) var hyphens: [Int32] = [0]
    var isSquare = false
    var canTrack = true
    var canSpace = true

    mutating func append(start: Int, width: Double, space: Double, letters: Int, spaces: Int, join: LineBonds.Join) {
        self.start.append(Int32(start))
        joins.append(join)
        widest = max(widest, width)
        self.width.append(self.width[count] + width)
        self.space.append(self.space[count] + space)
        self.letters.append(self.letters[count] + Int32(letters))
        self.spaces.append(self.spaces[count] + Int32(spaces))
        hyphens.append(hyphens[count] + (join == .compound || join == .stub ? 1 : 0))
        count += 1
    }

    /// The width of a line of pieces `from..<to`, as the font sets it.
    @inline(__always) func natural(_ from: Int, _ to: Int) -> Double { width[to] - width[from] + space[to - 1] - space[from] }
}
