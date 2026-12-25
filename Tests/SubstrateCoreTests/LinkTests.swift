import XCTest
import ZeroKitMotion
import ZeroKitCore
@testable import SubstrateCore

/// Guards what a link or a swapped colour would get wrong without a sound: a tint that stops following
/// its colour, a name that's gone, an old file drawn differently, and undo forgetting them.
@MainActor
final class LinkTests: XCTestCase {
  private var tuning = Tuning.current

  override func setUp() async throws {
    tuning = .current
    Tuning(tokens: [:], motion: [:], glass: .init()).apply()
  }

  override func tearDown() async throws { tuning.apply() }

  private var tint: SIMD4<Float> { GlassSurface.tray.style.material.tint }

  func testALinkedTintFollowsItsColour() {
    let own = tint
    GlassPresetLibrary.shared.update("house") { $0.tintColor = "palette.blue" }
    XCTAssertEqual(tint.x, AppTokens.Palette.blue.value.x)
    XCTAssertEqual(tint.w, own.w, "the strength stays the preset's")
    TokenLibrary.shared.set(10, for: AppTokens.Palette.blue.h)
    XCTAssertEqual(tint.x, AppTokens.Palette.blue.value.x)
  }

  func testAColourThatIsGoneLeavesThePresetsOwn() {
    let own = tint
    GlassPresetLibrary.shared.update("house") { $0.tintColor = "palette.gone" }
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
    let role = ColorRole.heading.text.tertiary
    history.begin(at: "color")
    TokenLibrary.shared.set(role, to: AppTokens.Palette.black(60))
    GlassPresetLibrary.shared.update("house") { $0.tintColor = "palette.green" }
    history.end()
    _ = history.undo()
    XCTAssertEqual(role.swatch, role.fallback)
    XCTAssertNil(GlassPresetLibrary.shared.preset("house")?.style.tintColor)
  }
}
