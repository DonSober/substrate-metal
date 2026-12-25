// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/token-input/token-input-model.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. A value is its text, with U+FFFC for each token, and the tokens in order.

/// Something that sits among text as one piece: a person, a file, a tag.
public struct InputToken: Hashable, Sendable, Identifiable {
  public enum Status: Sendable { case ready, pending, unresolved }
  /// Tells it from others in the same text. Left empty, the text gives it one.
  public var id: String
  /// What kind of thing it is, like "file".
  public var type: String
  /// What it stands for, for the app.
  public var value: String
  /// What people read.
  public var label: String
  public var status: Status

  public init(_ label: String, value: String? = nil, type: String = "tag", status: Status = .ready, id: String = "") {
    self.id = id
    self.type = type
    self.value = value ?? label
    self.label = label
    self.status = status
  }
}

/// Text with tokens in it: a token input's value. Offsets are in UTF-16 code units, and a token is one of them.
///
///     let draft: TokenText = ["Explain ", .token(.init("routes.ts", type: "file"))]
///     let tags = TokenText(tags: ["design", "metal"])
public struct TokenText: Equatable, Sendable, ExpressibleByArrayLiteral {
  public enum Segment: Equatable, Sendable, ExpressibleByStringLiteral {
    case text(String), token(InputToken)
    public init(stringLiteral value: String) { self = .text(value) }
  }

  /// The text with U+FFFC in place of each token.
  public private(set) var text = ""
  public private(set) var tokens: [InputToken] = []

  public init(_ segments: [Segment] = []) {
    for segment in segments {
      switch segment {
      case .text(let words): text += Self.plain(words)
      case .token(let token):
        text.append(Self.mark)
        tokens.append(token)
      }
    }
    nameTokens()
  }
  public init(arrayLiteral elements: Segment...) { self.init(elements) }
  public init(_ text: String) { self.init([.text(text)]) }
  public init(tags: [String]) { self.init(tags.map { .token(InputToken($0)) }) }

  private init(text: String, tokens: [InputToken]) {
    self.text = text
    self.tokens = tokens
    nameTokens()
  }

  static let mark: Character = "\u{FFFC}"
  private static let unit: UInt16 = 0xFFFC
  /// A mark that's there without a token would put every one after it out of place.
  static func plain(_ text: String) -> String { text.contains(mark) ? text.filter { $0 != mark } : text }

  /// Gives a name to each token without one, and a new one to any that repeats another's.
  private mutating func nameTokens() {
    var used: Set<String> = [], next = 0
    guard tokens.contains(where: { $0.id.isEmpty || !used.insert($0.id).inserted }) else { return }
    let given = Set(tokens.map(\.id))
    used = []
    for i in tokens.indices where tokens[i].id.isEmpty || !used.insert(tokens[i].id).inserted {
      repeat { next += 1 } while given.contains("#\(next)") || used.contains("#\(next)")
      tokens[i].id = "#\(next)"
      used.insert(tokens[i].id)
    }
  }

  /// The same tokens, with a new name for each that was only given one here.
  func named(_ name: () -> String) -> TokenText {
    var next = self
    for i in next.tokens.indices where next.tokens[i].id.hasPrefix("#") { next.tokens[i].id = name() }
    return next
  }

  public var segments: [Segment] {
    var segments: [Segment] = [], words = "", left = tokens[...]
    for character in text {
      guard character == Self.mark, let token = left.popFirst() else { words.append(character); continue }
      if !words.isEmpty { segments.append(.text(words)) }
      words = ""
      segments.append(.token(token))
    }
    if !words.isEmpty { segments.append(.text(words)) }
    return segments
  }

  public var isEmpty: Bool { text.isEmpty }
  public var length: Int { text.utf16.count }
  /// The labels of its tokens, like a list of tags.
  public var labels: [String] { tokens.map(\.label) }
  /// As people read it: each token as its label.
  public var readable: String { reading { $0.label } }
  /// The text that's in no token.
  public var looseText: String { Self.plain(text) }

  /// With a comma between tokens that touch, for reading out.
  var spoken: String {
    var spoken = "", wasToken = false
    for segment in segments {
      switch segment {
      case .text(let words):
        if wasToken, words.first?.isWhitespace == false { spoken += ", " }
        spoken += words
        wasToken = false
      case .token(let token):
        if wasToken { spoken += ", " }
        spoken += token.label
        wasToken = true
      }
    }
    return spoken
  }

  private func reading(_ read: (InputToken) -> String) -> String {
    segments.reduce(into: "") {
      switch $1 {
      case .text(let words): $0 += words
      case .token(let token): $0 += read(token)
      }
    }
  }

  // MARK: Places

  private func marks(before offset: Int) -> Int { text.utf16.prefix(offset).reduce(0) { $0 + ($1 == Self.unit ? 1 : 0) } }

  public func token(at offset: Int) -> InputToken? {
    guard offset >= 0, let unit = text.utf16.dropFirst(offset).first, unit == Self.unit else { return nil }
    let index = marks(before: offset)
    return index < tokens.count ? tokens[index] : nil
  }

  public func offset(of id: InputToken.ID) -> Int? {
    guard let index = tokens.firstIndex(where: { $0.id == id }) else { return nil }
    var seen = -1
    for (offset, unit) in text.utf16.enumerated() where unit == Self.unit {
      seen += 1
      if seen == index { return offset }
    }
    return nil
  }

  public func tokens(in range: Range<Int>) -> [InputToken] {
    Array(tokens[min(marks(before: range.lowerBound), tokens.count)..<min(marks(before: range.upperBound), tokens.count)])
  }

  public subscript(range: Range<Int>) -> TokenText {
    let units = text.utf16.dropFirst(range.lowerBound).prefix(range.count)
    return TokenText(text: String(decoding: units, as: UTF16.self), tokens: tokens(in: range))
  }

  /// A token the range touches goes whole.
  public func replacing(_ range: Range<Int>, with content: TokenText) -> TokenText {
    let before = self[0..<range.lowerBound], after = self[range.upperBound..<max(range.upperBound, length)]
    return TokenText(text: before.text + content.text + after.text, tokens: before.tokens + content.tokens + after.tokens)
  }

  /// Changes a token where it is.
  public func updating(_ id: InputToken.ID, _ change: (inout InputToken) -> Void) -> TokenText {
    var next = self
    for i in next.tokens.indices where next.tokens[i].id == id {
      change(&next.tokens[i])
      next.tokens[i].id = id
    }
    return next
  }

  public func removing(_ id: InputToken.ID) -> TokenText {
    offset(of: id).map { replacing($0..<($0 + 1), with: TokenText()) } ?? self
  }

  /// Makes tokens of the loose text: each stretch that ends at a separator, and with `includesLast` what's after the last one too.
  /// What `make` gives nil for stays text.
  func tokenized(at separators: Set<Character>, includesLast: Bool, _ make: (String, TokenText) -> InputToken?) -> TokenText {
    var made = TokenText()
    func add(_ content: TokenText) { made = made.replacing(made.length..<made.length, with: content) }
    for segment in segments {
      guard case .text(let words) = segment else {
        add(TokenText([segment]))
        continue
      }
      let pieces = words.split(omittingEmptySubsequences: false) { separators.contains($0) }
      for (index, piece) in pieces.enumerated() {
        let isLast = index == pieces.count - 1
        let name = piece.trimmed
        if isLast, !includesLast {
          add(TokenText(pieces.count > 1 ? String(piece.drop(while: \.isWhitespace)) : String(piece)))
        } else if !name.isEmpty {
          add(make(name, made).map { TokenText([.token($0)]) } ?? TokenText(name))
        }
      }
    }
    return made
  }
}

extension Substring {
  fileprivate var trimmed: String {
    var words = drop(while: \.isWhitespace)
    while words.last?.isWhitespace == true { words.removeLast() }
    return String(words)
  }
}

/// How tokens become text and back, for the clipboard and saved drafts.
public struct TokenCodec {
  public var write: @MainActor (TokenText) -> String
  public var read: @MainActor (String) -> TokenText
  public init(write: @escaping @MainActor (TokenText) -> String, read: @escaping @MainActor (String) -> TokenText) {
    self.write = write
    self.read = read
  }

  /// `[@label](type:value)`, like a markdown link. A type is letters, digits, `_` and `-`; any other is written, but reads back as
  /// text. Text that looks like a token is escaped, so it stays text.
  @MainActor public static let standard = TokenCodec(write: writeLinks, read: readLinks)
  /// Labels with commas between, for a list of tags.
  @MainActor public static let commas = TokenCodec(write: \.spoken, read: { TokenText($0) })

  @MainActor private static func writeLinks(_ value: TokenText) -> String {
    func escaped(_ text: String, _ special: String) -> String { text.reduce(into: "") { $0 += (special.contains($1) ? "\\" : "") + String($1) } }
    let segments = value.segments
    var written = ""
    for (index, segment) in segments.enumerated() {
      switch segment {
      case .token(let token): written += "[@\(escaped(token.label, "\\[]"))](\(token.type):\(escaped(token.value, "\\()")))"
      case .text(let words):
        // Backslashes before `[@` double, plus one more as the bracket is only a bracket. So do those a token follows.
        var slashes = 0, characters = Array(words)[...]
        while let character = characters.popFirst() {
          if character == "[", characters.first == "@" { written += String(repeating: "\\", count: slashes + 1) }
          slashes = character == "\\" ? slashes + 1 : 0
          written.append(character)
        }
        if index + 1 < segments.count { written += String(repeating: "\\", count: slashes) }
      }
    }
    return written
  }

  @MainActor private static func readLinks(_ text: String) -> TokenText {
    let characters = Array(text)
    var segments: [TokenText.Segment] = [], plain = "", at = 0
    /// Up to an `end` that isn't escaped. Nil if it isn't there, or `stop` comes first.
    func take(from start: Int, to end: Character, stop: Character) -> (text: String, next: Int)? {
      var i = start, found = ""
      while i < characters.count {
        if characters[i] == "\\", i + 1 < characters.count {
          found.append(characters[i + 1])
          i += 2
          continue
        }
        if characters[i] == end { return (found, i + 1) }
        if characters[i] == stop { return nil }
        found.append(characters[i])
        i += 1
      }
      return nil
    }
    func link(at start: Int) -> (token: InputToken, next: Int)? {
      guard let label = take(from: start + 2, to: "]", stop: "]"), label.next < characters.count, characters[label.next] == "(" else { return nil }
      var i = label.next + 1
      while i < characters.count, characters[i].isASCII, characters[i].isLetter || characters[i].isNumber || "_-".contains(characters[i]) { i += 1 }
      guard i > label.next + 1, i < characters.count, characters[i] == ":",
            let value = take(from: i + 1, to: ")", stop: "(") else { return nil }
      return (InputToken(label.text, value: value.text, type: String(characters[(label.next + 1)..<i])), value.next)
    }
    while at < characters.count {
      var slashes = 0
      while at + slashes < characters.count, characters[at + slashes] == "\\" { slashes += 1 }
      let bracket = at + slashes
      guard bracket + 1 < characters.count, characters[bracket] == "[", characters[bracket + 1] == "@" else {
        plain += String(repeating: "\\", count: slashes)
        if bracket < characters.count { plain.append(characters[bracket]) }
        at = bracket + 1
        continue
      }
      plain += String(repeating: "\\", count: slashes / 2)
      if slashes % 2 == 0, let found = link(at: bracket) {
        segments += [.text(plain), .token(found.token)]
        plain = ""
        at = found.next
      } else {
        plain += "[@"
        at = bracket + 2
      }
    }
    return TokenText(segments + [.text(plain)])
  }
}
