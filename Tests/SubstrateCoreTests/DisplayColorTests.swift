import XCTest
@testable import SubstrateCore

/// OKLCH and sRGB colours as Display P3 values, against CSS Color 4's reference conversions.
final class DisplayColorTests: XCTestCase {
  private func assertClose(_ c: SIMD4<Float>, _ r: Float, _ g: Float, _ b: Float, accuracy: Float = 0.001,
                           file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(c.x, r, accuracy: accuracy, file: file, line: line)
    XCTAssertEqual(c.y, g, accuracy: accuracy, file: file, line: line)
    XCTAssertEqual(c.z, b, accuracy: accuracy, file: file, line: line)
  }

  func testSrgbPrimariesInP3() {
    // `color(srgb 1 0 0)` is `color(display-p3 0.9175 0.2003 0.1386)`.
    assertClose(DisplayColor.srgb(1, 0, 0), 0.9175, 0.2003, 0.1386)
    assertClose(DisplayColor.srgb(0, 1, 0), 0.4584, 0.9853, 0.2983)
    assertClose(DisplayColor.srgb(0, 0, 1), 0, 0, 0.9596, accuracy: 0.002)
  }

  func testGreysAreUnchanged() {
    for v in [0.0, 0.188, 0.5, 0.949, 1] {
      assertClose(DisplayColor.srgb(v, v, v), Float(v), Float(v), Float(v), accuracy: 0.0005)
    }
    // `oklch(64% 0 0)`: the checkbox border.
    assertClose(DisplayColor.oklch(0.64, 0, 0), 0.5489, 0.5489, 0.5489)
  }

  func testOklchInsideSrgbMatchesItsSrgbValue() {
    // `oklch(62.796% 0.25768 29.234)` is sRGB red.
    assertClose(DisplayColor.oklch(0.62796, 0.25768, 29.234), 0.9175, 0.2003, 0.1386, accuracy: 0.002)
  }

  func testWideColoursKeepTheirChroma() {
    // `oklch(66.67% 0.2243 36.78)`, overdue: out of sRGB, inside P3. Converting back finds the same
    // colour: no chroma was given up.
    let c = DisplayColor.oklch(0.6667, 0.2243, 36.78)
    let lab = DisplayColor.oklab(SIMD3(DisplayColor.decode(Double(c.x)), DisplayColor.decode(Double(c.y)),
                                       DisplayColor.decode(Double(c.z))))
    XCTAssertEqual(lab.x, 0.6667, accuracy: 0.001)
    XCTAssertEqual((lab.y * lab.y + lab.z * lab.z).squareRoot(), 0.2243, accuracy: 0.001)
  }

  func testColoursOutsideP3AreMappedIn() {
    // A green past P3's edge: brought in at its lightness, with less chroma.
    let c = DisplayColor.oklch(0.8, 0.4, 145)
    for v in [c.x, c.y, c.z] { XCTAssertTrue((0...1).contains(v)) }
    let lab = DisplayColor.oklab(SIMD3(DisplayColor.decode(Double(c.x)), DisplayColor.decode(Double(c.y)),
                                       DisplayColor.decode(Double(c.z))))
    XCTAssertEqual(lab.x, 0.8, accuracy: 0.02)
    XCTAssertLessThan((lab.y * lab.y + lab.z * lab.z).squareRoot(), 0.4)
    var hue = atan2(lab.z, lab.y) * 180 / .pi
    if hue < 0 { hue += 360 }
    XCTAssertEqual(hue, 145, accuracy: 3)
  }
}
