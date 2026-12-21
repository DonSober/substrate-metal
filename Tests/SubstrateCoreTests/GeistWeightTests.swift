import CoreText
import XCTest
import ZeroKitCore

/// Geist at 450 comes from the variable face, between the static regular and medium files.
final class GeistWeightTests: XCTestCase {
  private let fonts = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Sources/Substrate/Resources/Fonts")

  private func advanceOfN(_ font: CTFont) -> Double {
    var c: UniChar = 0x6E, g: CGGlyph = 0
    CTFontGetGlyphsForCharacters(font, &c, &g, 1)
    return CTFontGetAdvancesForGlyphs(font, .horizontal, &g, nil, 1)
  }

  private func staticFace(_ name: String) throws -> CTFont {
    let url = fonts.appendingPathComponent("\(name).ttf")
    let d = try XCTUnwrap((CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first)
    return CTFontCreateWithFontDescriptor(d, 12, nil)
  }

  func testBookSitsBetweenRegularAndMedium() throws {
    GeistFonts.loadVariable(url: fonts.appendingPathComponent("Variable/Geist-Variable.ttf"))
    let book = try XCTUnwrap(GeistFonts.font(weight: 450, sizePt: 12))
    let regular = advanceOfN(try staticFace("Geist-Regular"))
    let medium = advanceOfN(try staticFace("Geist-Medium"))
    let mid = advanceOfN(book)
    XCTAssertGreaterThan(mid, regular)
    XCTAssertLessThan(mid, medium)
  }
}
