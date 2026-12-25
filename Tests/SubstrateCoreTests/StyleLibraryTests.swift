import XCTest
import ZeroKitComponents
import ZeroKitCore
@testable import SubstrateCore
@testable import ZeroKitStyle

extension Style {
  fileprivate static let card = Style("card") { $0.radius = 12; $0.gap = 4; $0.width = 100; $0.hover { $0.fill = .subtle } }
  fileprivate static let tight = card.with("tight") { $0.gap = 1 }
}

/// Guards what a style panel would get wrong without a sound: a change that misses what's made from the style, that undo
/// or the file loses, or that lands on another style.
@MainActor
final class StyleLibraryTests: XCTestCase {
  private let library = StyleLibrary.shared

  override func setUp() async throws { library.restore([:]) }
  override func tearDown() async throws { library.restore([:]) }

  func testAChangeReachesWhatIsMadeFromItAndGoesBack() {
    XCTAssertEqual(Style.card.name, "StyleLibraryTests.card")
    XCTAssertEqual(Style.tight.base?.name, "StyleLibraryTests.card")
    let before = library.changes
    XCTAssertTrue(library.set(.size(20), .radius, of: .card))
    XCTAssertTrue(library.set(.size(9), .gap, of: .card))
    XCTAssertTrue(library.set(.unset, .width, of: .card))
    XCTAssertEqual(Style.tight.draft.radius?.cg, 20)
    XCTAssertEqual(Style.tight.layout.gap, 1, "what it sets itself stays")
    XCTAssertNil(Style.tight.layout.width)
    library.restore(before)
    XCTAssertEqual(Style.tight.draft.radius?.cg, 12)
    XCTAssertEqual(Style.card.layout.width, 100)
  }

  func testTheFileBringsEveryKindOfValueBack() throws {
    let height = AppTokens.all[0], text = KitTokens.text
    let color = ColorToken("test.color", "Color", 0.5, 0.1, 200, help: "")
    let shadow = Surface.Shadow(SIMD4(0, 0, 0, 0.25), y: 2, sigma: 3)
    let values: [(StyleValue, StyleProperty, Style.States)] = [
      (.size(Size(height)), .height, []), (.size(.round), .radius, .hover), (.size(7.5), .gap, []), (.unset, .width, []),
      (.paint(Paint(color).opacity(0.5)), .fill, []), (.paint(.subtle), .border, [.on, .hover]), (.paint(Paint(0xff0000)), .ink, []),
      (.number(0.5), .opacity, .disabled), (.flag(true), .fills, []), (.align(.end), .align, []),
      (.text(Lettering(text)), .text, []), (.shadows([shadow]), .shadows, []),
    ]
    for (value, property, states) in values { XCTAssertTrue(library.set(value, property, in: states, of: .card), "\(property)") }
    let changes = library.changes, file = try library.encoded()
    library.restore([:])
    XCTAssertEqual(try library.load(file, tokens: .init(sizes: [height], colors: [color], texts: [text])), [])
    XCTAssertEqual(library.changes["StyleLibraryTests.card"]?.keys, changes["StyleLibraryTests.card"]?.keys)
    XCTAssertEqual(try library.encoded(), file)
    XCTAssertEqual(Style.card.states, [.hover, .disabled, [.on, .hover]])

    XCTAssertEqual(try library.load(file, tokens: .init(sizes: [height], texts: [text])), ["StyleLibraryTests.card fill"], "says which token is gone")
  }

  func testOnlyWhatFitsAndCanBeToldApartIsChanged() {
    XCTAssertFalse(library.set(.flag(true), .gap, of: .card))
    XCTAssertFalse(library.set(.size(4), .gap, in: .hover, of: .card), "a state changes looks, not layout")
    XCTAssertFalse(library.set(.size(4), .gap, of: Style { $0.gap = 1 }), "one made in a function")
    XCTAssertTrue(library.changes.isEmpty)
    library.set(.paint(Paint { _ in .zero }), .fill, of: .card)
    XCTAssertThrowsError(try library.encoded(), "worked out in code")
  }
}
