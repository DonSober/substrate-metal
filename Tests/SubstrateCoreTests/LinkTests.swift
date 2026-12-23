import XCTest
import SubstrateMotion
import ZeroKitCore
@testable import SubstrateCore

/// Guards what a link or an ink swap would get wrong without a sound: a tint that stops following
/// its colour, a name that's gone, an old file drawn differently, and undo forgetting them.
@MainActor
final class LinkTests: XCTestCase {
  private var tuning = Tuning.current

  override func setUp() async throws {
    tuning = .current
    Tuning(tokens: [:], motion: [:], glass: .init()).apply()
  }

  override func tearDown() async throws { tuning.apply() }

  private var tint: SIMD4<Float> { GlassSurface.searchField.style.material.tint }

  func testALinkedTintFollowsItsColour() {
    let own = tint
    GlassPresetLibrary.shared.update("house") { $0.tintColor = "color.checked" }
    XCTAssertEqual(tint.x, AppTokens.Palette.checked.value.x)
    XCTAssertEqual(tint.w, own.w, "the strength stays the preset's")
    TokenLibrary.shared.set(10, for: AppTokens.Palette.checked.h)
    XCTAssertEqual(tint.x, AppTokens.Palette.checked.value.x)
  }

  func testAColourThatIsGoneLeavesThePresetsOwn() {
    let own = tint
    GlassPresetLibrary.shared.update("house") { $0.tintColor = "color.gone" }
    XCTAssertEqual(tint, own)
  }

  func testAPresetFileWithNoLinksLoadsAndSavesAsItWas() throws {
    let library = GlassPresetLibrary()
    let before = try library.encoded()
    try library.load(before)
    XCTAssertEqual(try library.encoded(), before)
    XCTAssertFalse(String(decoding: before, as: UTF8.self).contains("tintColor"))
  }

  func testUndoTakesBackASwapAndALink() {
    let history = TuningHistory()
    let use = AppTokens.Inks.headingSubtitle
    history.begin(at: .init(story: "color"))
    TokenLibrary.shared.set(use: use, to: AppTokens.Palette.secondary.name)
    GlassPresetLibrary.shared.update("house") { $0.tintColor = "color.paid" }
    history.end()
    _ = history.undo()
    XCTAssertEqual(use.picked, use.fallback)
    XCTAssertNil(GlassPresetLibrary.shared.preset("house")?.style.tintColor)
  }
}
