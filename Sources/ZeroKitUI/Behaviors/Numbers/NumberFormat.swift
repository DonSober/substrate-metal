// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/number/{format,parse}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, over NumberFormatter in place of Intl. Units are a prefix or suffix.

import Foundation

/// How a number reads in someone's language, and back. Percents are fractions: 0.5 is "50%".
public struct NumberFormat: Hashable, Sendable {
  public enum Style: Hashable, Sendable {
    case decimal, percent
    /// An ISO code, like "USD".
    case currency(String)
    /// Like `currency`, with negatives in parentheses where that's the custom.
    case accounting(String)
  }
  public var style: Style
  public var minimumFractionDigits: Int?
  /// The style's own when nil: three for decimals, none for percents, cents for dollars.
  public var maximumFractionDigits: Int?
  public var usesGrouping: Bool
  /// Text around the number, like " km". Reading a number back ignores it.
  public var prefix: String
  public var suffix: String
  public var locale: Locale

  public init(_ style: Style = .decimal, minimumFractionDigits: Int? = nil, maximumFractionDigits: Int? = nil,
              usesGrouping: Bool = true, prefix: String = "", suffix: String = "", locale: Locale = .current) {
    self.style = style
    self.minimumFractionDigits = minimumFractionDigits
    self.maximumFractionDigits = maximumFractionDigits
    self.usesGrouping = usesGrouping
    self.prefix = prefix
    self.suffix = suffix
    self.locale = locale
  }

  /// The value as people read it. Empty for nil and values that aren't finite.
  public func string(_ value: Double?) -> String {
    guard let value, value.isFinite, let text = formatter.string(from: NSNumber(value: value)) else { return "" }
    return prefix + text + suffix
  }

  /// This format showing at least the decimals of `step`, so 0.0001 never reads as 0. One with its
  /// own maximum is left alone.
  public func showing(step: Double) -> NumberFormat {
    guard maximumFractionDigits == nil else { return self }
    var format = self
    let decimals = NumberMath.decimals(of: step) - (style == .percent ? 2 : 0)
    format.maximumFractionDigits = max(minimumFractionDigits ?? 0, decimals, formatter.maximumFractionDigits)
    return format
  }

  /// Reads a number typed in this format: the locale's digits, separators and signs, with or
  /// without the currency, percent sign, prefix and suffix. Nil for text that isn't a number.
  public func number(_ text: String) -> Double? {
    let plain = normalized(text)
    guard plain.wholeMatch(of: /-?([0-9]+\.?[0-9]*|\.[0-9]+)/) != nil, let number = Double(plain) else { return nil }
    let value = number / (style == .percent ? 100 : 1)
    return value.isFinite ? NumberMath.rounded(value, to: NumberMath.decimals(of: number) + 2) : nil
  }

  /// Whether text could still become a number as someone types it, like "-", "1." or "$1,2".
  public func isPartial(_ text: String, allowsNegative: Bool = true) -> Bool {
    let plain = normalized(text)
    return plain.wholeMatch(of: /-?[0-9]*\.?[0-9]*/) != nil && (allowsNegative || !plain.hasPrefix("-"))
  }

  /// Text reduced to ASCII digits, one "-", and "." as the decimal separator. "?" when it can't be.
  private func normalized(_ text: String) -> String {
    let symbols = NumberFormatters.symbols(of: self)
    var result = String(String.UnicodeScalarView(text.unicodeScalars.compactMap(Self.simplified)))
    // Accounting formats wrap negatives in parentheses.
    let trimmed = result.trimmingCharacters(in: .whitespaces)
    let isNegative = trimmed.hasPrefix("(") && trimmed.hasSuffix(")")
    for symbol in symbols.strip { result = result.replacingOccurrences(of: symbol, with: "") }
    let groupIsSpace = symbols.group.allSatisfy(\.isWhitespace)
    if !groupIsSpace, let decimal = result.range(of: symbols.decimal),
       result.range(of: symbols.group, range: decimal.upperBound..<result.endIndex) != nil { return "?" }
    if !groupIsSpace { result = result.replacingOccurrences(of: symbols.group, with: "") }
    result.removeAll(where: \.isWhitespace)
    // "." is a decimal point too, unless the locale groups with it.
    if symbols.decimal != "." { result = result.replacingOccurrences(of: symbols.decimal, with: ".") }
    // Some locales put the sign last.
    if result.first?.isNumber == true, result.hasSuffix("-") { result = "-" + result.dropLast() }
    if result.hasPrefix("+") { result.removeFirst() }
    if isNegative { return "-" + result.filter { $0 != "(" && $0 != ")" } }
    return result
  }

  /// One character as ASCII writes it: any script's digits, minus and plus signs, the full-width
  /// punctuation input methods commit, and no invisible direction marks.
  fileprivate static func simplified(_ scalar: Unicode.Scalar) -> Unicode.Scalar? {
    if scalar.properties.numericType == .decimal, let digit = scalar.properties.numericValue {
      return Unicode.Scalar(UInt8(48 + Int(digit)))
    }
    switch scalar.value {
    case 0x061C, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069: return nil
    case 0x2212, 0x2012, 0x2013, 0xFE63, 0xFF0D: return "-"
    case 0xFE62, 0xFF0B: return "+"
    case 0xFF0C: return ","
    case 0xFF0E: return "."
    case 0xFFE5: return "\u{A5}"
    case 0x2019: return "'"
    default: return scalar
    }
  }

  fileprivate var formatter: NumberFormatter { NumberFormatters.formatter(for: self) }
}

/// Formatters are slow to build, so each is built once. Nothing changes one after that, and an
/// unchanging `NumberFormatter` is safe on any thread.
private enum NumberFormatters {
  struct Symbols {
    var group: String
    var decimal: String
    /// Text around a number that carries no value, longest first so "US$" goes before "$".
    var strip: [String]
  }
  private static let lock = NSLock()
  nonisolated(unsafe) private static var built: [NumberFormat: (NumberFormatter, Symbols)] = [:]

  static func formatter(for format: NumberFormat) -> NumberFormatter { entry(format).0 }
  static func symbols(of format: NumberFormat) -> Symbols { entry(format).1 }

  private static func entry(_ format: NumberFormat) -> (NumberFormatter, Symbols) {
    lock.withLock {
      if let found = built[format] { return found }
      let formatter = make(format)
      let entry = (formatter, symbols(formatter, format))
      built[format] = entry
      return entry
    }
  }

  private static func make(_ format: NumberFormat) -> NumberFormatter {
    let formatter = NumberFormatter()
    formatter.locale = format.locale
    switch format.style {
    case .decimal: formatter.numberStyle = .decimal
    case .percent: formatter.numberStyle = .percent
    case .currency(let code): formatter.numberStyle = .currency; formatter.currencyCode = code
    case .accounting(let code): formatter.numberStyle = .currencyAccounting; formatter.currencyCode = code
    }
    formatter.roundingMode = .halfUp
    formatter.usesGroupingSeparator = format.usesGrouping
    let maximum = format.maximumFractionDigits ?? max(formatter.maximumFractionDigits, format.minimumFractionDigits ?? 0)
    formatter.minimumFractionDigits = min(format.minimumFractionDigits ?? formatter.minimumFractionDigits, maximum)
    formatter.maximumFractionDigits = maximum
    return formatter
  }

  private static func symbols(_ formatter: NumberFormatter, _ format: NumberFormat) -> Symbols {
    func simplified(_ text: String) -> String {
      String(String.UnicodeScalarView(text.unicodeScalars.compactMap(NumberFormat.simplified)))
    }
    var strip = [format.prefix, format.suffix]
    var isCurrency = false
    switch format.style {
    case .decimal: break
    case .percent: strip += [formatter.percentSymbol, "%"]
    case .currency(let code), .accounting(let code):
      isCurrency = true
      strip += [formatter.currencySymbol, code]
      if case .accounting = format.style { strip += ["(", ")"] }
    }
    strip = strip.map { simplified($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    return Symbols(
      group: simplified(isCurrency ? formatter.currencyGroupingSeparator : formatter.groupingSeparator),
      decimal: simplified(isCurrency ? formatter.currencyDecimalSeparator : formatter.decimalSeparator),
      strip: strip.sorted { $0.count > $1.count })
  }
}
