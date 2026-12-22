// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/text/fuzzy.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit.

import Foundation

/// How well a text matches a query, from 0, no match, to 1, the same text, ignoring case and
/// accents. Best to worst: the whole text, a prefix, a word that starts with the query, any
/// substring, then its letters in order with bonuses for word starts and runs, so "gp" finds
/// "Git push". An empty query matches everything.
public func fuzzyScore(_ text: String, _ query: String, folder: TextFolder = .user) -> Double {
  let needle = folder.normalize(query)
  return needle.isEmpty ? 1 : FuzzyMatch.score(folder.normalize(text), needle)
}

/// The best score over a label and its keywords, which count a little less, so a label wins a tie.
public func fuzzyScore(label: String, keywords: [String], _ query: String, folder: TextFolder = .user) -> Double {
  let needle = folder.normalize(query)
  guard !needle.isEmpty else { return 1 }
  return keywords.reduce(FuzzyMatch.score(folder.normalize(label), needle)) {
    max($0, FuzzyMatch.score(folder.normalize($1), needle) * 0.95)
  }
}

private enum FuzzyMatch {
  static func score(_ text: TextMatch.Slice, _ needle: TextMatch.Slice) -> Double {
    if text == needle { return 1 }
    guard let index = TextMatch.find(needle, in: text) else { return letters(text, needle) }
    // How much of the text the query covers ranks "Set" above "Settings" for "set".
    let coverage = 0.09 * Double(needle.count) / Double(text.count)
    if index == text.startIndex { return 0.9 + coverage }
    return (TextMatch.findWordStart(needle, in: text, from: index) != nil ? 0.75 : 0.6) + coverage
  }

  private static func letters(_ text: TextMatch.Slice, _ needle: TextMatch.Slice) -> Double {
    var position = text.startIndex
    var previous: Int?
    var bonus = 0
    var count = 0
    for character in needle where character != " " {
      guard let found = text[position...].firstIndex(of: character) else { return 0 }
      count += 1
      if TextMatch.startsWord(text, found) { bonus += 1 }
      if found - 1 == previous { bonus += 1 }
      previous = found
      position = found + 1
    }
    return count == 0 ? 0 : 0.1 + 0.4 * Double(bonus) / Double(2 * count)
  }
}
