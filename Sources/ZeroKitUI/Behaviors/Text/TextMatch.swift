// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/text/{match,locale}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. Matches by character and gives string ranges, and keeps a table
// of the letters each language tells apart, taken from the collator upstream asks.

import Foundation

/// Folds text for matching in one language: case and accents that don't count there are gone, so
/// "Łódź" matches "lodz" in English, while Swedish keeps "ä" apart from "a". Each character folds
/// to one character, so a match in the folded text is the same range of the original.
public final class TextFolder: @unchecked Sendable {
  private let locale: Locale
  /// Accented letters that are letters of their own in this language.
  private let distinct: Set<Character>
  private let hasSpecialCase: Bool
  private let lock = NSLock()
  private var characters: [Character: Character] = [:]
  private var texts: [String: [Character]] = [:]

  public init(locale: Locale = .current) {
    self.locale = locale
    let language = locale.language.languageCode?.identifier ?? ""
    distinct = Set("й" + (Self.distinctLetters[language] ?? ""))
    // Languages whose lowercase differs, like Turkish dotless i.
    hasSpecialCase = ["tr", "az", "lt"].contains(language)
  }

  private static let distinctLetters: [String: String] = {
    let nordic = "äåæöøüęőű"
    let turkic = "çöüğş"
    return [
      "sv": "äåæöøüęőű", "da": nordic, "nb": nordic, "nn": nordic, "no": nordic, "fo": nordic, "fi": "äåöøü",
      "de": "äöü", "tr": turkic, "az": turkic, "es": "ñ", "gl": "ñ", "hr": "ćčđšž", "is": "áäåæéíóöøúýð",
      "sk": "áäéíóôúýčďěĺľňŕřšťůžǟ",
    ]
  }()
  /// Letters that don't come apart into a letter and an accent.
  private static let plain: [Character: Character] = ["ø": "o", "ł": "l", "đ": "d", "ħ": "h", "ð": "d"]

  /// The text folded, character for character.
  public func fold(_ text: String) -> [Character] {
    lock.lock()
    defer { lock.unlock() }
    if let folded = texts[text] { return folded }
    let folded = text.map(fold)
    // Bounded, so labels that come and go can't grow it forever.
    if texts.count > 50_000 { texts.removeAll() }
    texts[text] = folded
    return folded
  }

  /// The folded text without the space around it, as labels and queries compare.
  func normalize(_ text: String) -> ArraySlice<Character> {
    let folded = fold(text)
    guard let start = folded.firstIndex(where: { !$0.isWhitespace }),
          let end = folded.lastIndex(where: { !$0.isWhitespace }) else { return [] }
    return folded[start...end]
  }

  private func fold(_ character: Character) -> Character {
    if !hasSpecialCase, let ascii = character.asciiValue {
      return (65...90).contains(ascii) ? Character(UnicodeScalar(ascii + 32)) : character
    }
    if let folded = characters[character] { return folded }
    let lowered = Self.single(String(character).lowercased(with: locale)) ?? character
    let folded = if distinct.contains(lowered) { lowered } else {
      Self.plain[lowered] ?? Self.single(String(lowered).folding(options: .diacriticInsensitive, locale: nil)) ?? lowered
    }
    characters[character] = folded
    return folded
  }
  private static func single(_ text: String) -> Character? { text.count == 1 ? text.first : nil }

  // MARK: The user's language

  /// Folds in the user's language, and follows it when it changes.
  public static var user: TextFolder { UserFolder.shared.folder }

  private final class UserFolder: @unchecked Sendable {
    static let shared = UserFolder()
    private let lock = NSLock()
    private var current: TextFolder?
    private init() {
      NotificationCenter.default.addObserver(forName: NSLocale.currentLocaleDidChangeNotification, object: nil, queue: nil) {
        [weak self] _ in self?.set(nil)
      }
    }
    private func set(_ folder: TextFolder?) { lock.withLock { current = folder } }
    var folder: TextFolder {
      lock.withLock {
        if let current { return current }
        // What the user types in is their language, whatever this app is translated to.
        let folder = TextFolder(locale: Locale.preferredLanguages.first.map(Locale.init(identifier:)) ?? .current)
        current = folder
        return folder
      }
    }
  }
}

/// How a query matches a text.
public enum MatchMode: Sendable, Hashable {
  /// The first place it appears.
  case contains
  /// The start of the text.
  case startsWith
  /// A whole match where there is one, else each letter in order.
  case fuzzy
}

/// A piece of a text, and whether it matched what was typed.
public struct MatchSegment: Hashable, Sendable {
  public var text: String
  public var isMatch: Bool
  public init(_ text: String, isMatch: Bool) {
    self.text = text
    self.isMatch = isMatch
  }
}

/// The ranges of `text` that `query` matched. Empty when nothing did.
public func matchRanges(
  _ text: String, _ query: String, _ mode: MatchMode, folder: TextFolder = .user
) -> [Range<String.Index>] {
  let needle = folder.normalize(query)
  guard !needle.isEmpty else { return [] }
  let haystack = folder.fold(text)
  let offsets: [Range<Int>]
  let first = TextMatch.find(needle, in: haystack[...])
  switch mode {
  case .startsWith:
    // Skips the space a label may start with.
    let start = haystack.firstIndex { !$0.isWhitespace } ?? 0
    offsets = haystack[start...].starts(with: needle) ? [start..<start + needle.count] : []
  case .contains:
    offsets = first.map { [$0..<$0 + needle.count] } ?? []
  case .fuzzy:
    if let first {
      // Prefers a word's start, like "push" in "Git push".
      let start = TextMatch.findWordStart(needle, in: haystack[...], from: first) ?? first
      offsets = [start..<start + needle.count]
    } else {
      offsets = TextMatch.letters(needle, in: haystack)
    }
  }
  return offsets.map {
    let start = text.index(text.startIndex, offsetBy: $0.lowerBound)
    return start..<text.index(start, offsetBy: $0.count)
  }
}

/// A text split into the parts a query matched and the parts it didn't, in order.
public func matchSegments(_ text: String, _ ranges: [Range<String.Index>]) -> [MatchSegment] {
  guard !ranges.isEmpty else { return [MatchSegment(text, isMatch: false)] }
  var segments: [MatchSegment] = []
  var position = text.startIndex
  for range in ranges {
    if range.lowerBound > position {
      segments.append(MatchSegment(String(text[position..<range.lowerBound]), isMatch: false))
    }
    segments.append(MatchSegment(String(text[range]), isMatch: true))
    position = range.upperBound
  }
  if position < text.endIndex { segments.append(MatchSegment(String(text[position...]), isMatch: false)) }
  return segments
}

/// Searching folded text.
enum TextMatch {
  typealias Slice = ArraySlice<Character>
  /// Characters that end a word, so the one after them starts the next.
  private static let separators: Set<Character> = Set(" -_/.:,()[]@#")

  static func startsWord(_ text: Slice, _ index: Int) -> Bool {
    index == text.startIndex || separators.contains(text[index - 1])
  }
  static func find(_ needle: Slice, in text: Slice, from start: Int? = nil) -> Int? {
    guard let first = needle.first else { return nil }
    var index = start ?? text.startIndex
    while index + needle.count <= text.endIndex {
      if text[index] == first, text[index...].starts(with: needle) { return index }
      index += 1
    }
    return nil
  }
  /// The first place at or after `from` where it appears at the start of a word.
  static func findWordStart(_ needle: Slice, in text: Slice, from: Int) -> Int? {
    var index: Int? = from
    while let at = index {
      if startsWord(text, at) { return at }
      index = find(needle, in: text, from: at + 1)
    }
    return nil
  }
  /// The needle's letters in order, with neighbors joined. Spaces only separate words.
  static func letters(_ needle: Slice, in text: [Character]) -> [Range<Int>] {
    var ranges: [Range<Int>] = []
    var position = 0
    for character in needle where character != " " {
      guard let found = text[position...].firstIndex(of: character) else { return [] }
      position = found + 1
      if let last = ranges.last, last.upperBound == found {
        ranges[ranges.count - 1] = last.lowerBound..<position
      } else {
        ranges.append(found..<position)
      }
    }
    return ranges
  }
}
