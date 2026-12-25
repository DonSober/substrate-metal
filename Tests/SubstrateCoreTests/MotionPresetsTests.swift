import Foundation
import ZeroKitMotion
import XCTest
@testable import SubstrateCore

/// Guards the presets file the app loads at launch: a value that doesn't survive the JSON round
/// trip, or a saved key no preset reads, would change the app's motion without a sound.
final class MotionPresetsTests: XCTestCase {
  func testEveryPresetRoundTrips() throws {
    let library = MotionLibrary()
    try library.load(library.encoded(AppMotion.all))
    for preset in AppMotion.all {
      XCTAssertEqual(library.spec(for: preset), preset.fallback, preset.name)
    }
  }

  /// Saving writes no value for one that follows a token. One written there would stop following without a sound.
  func testATransitionFollowsItsTokenThroughASave() throws {
    let library = MotionLibrary(), slow = MotionSpec.spring(visualDuration: 1), own = MotionSpec.tween(70)
    library.set(slow, for: MotionToken.morph)
    library.set(own, for: AppMotion.menuMorph)
    let loaded = MotionLibrary()
    try loaded.load(library.encoded(AppMotion.all))
    XCTAssertEqual(loaded.spec(for: AppMotion.filterReshape), slow)
    XCTAssertEqual(loaded.spec(for: AppMotion.menuMorph), own)
    loaded.reset(AppMotion.menuMorph)
    XCTAssertEqual(loaded.spec(for: AppMotion.menuMorph), slow)
  }

  func testCheckedInFileDecodesAndNamesRealPresets() throws {
    let library = MotionLibrary()
    try library.load(Data(contentsOf: MotionLibrary.sourceURL))
    let names = Set(AppMotion.all.map(\.name))
    let file = try JSONSerialization.jsonObject(with: Data(contentsOf: MotionLibrary.sourceURL)) as? [String: Any]
    for key in (file?["presets"] as? [String: Any] ?? [:]).keys where !key.hasPrefix(MotionView.patternPrefix) {
      XCTAssertTrue(names.contains(key), "\(key) is saved but no preset reads it")
    }
  }
}

/// Guards `component-tokens.json` the same way: every saved value decodes, and names a token.
final class ComponentTokensTests: XCTestCase {
  func testCheckedInFileNamesRealTokens() throws {
    let data = try Data(contentsOf: AppTokens.file.url)
    try TokenLibrary().load(data)
    let names = Set(AppTokens.saved.map(\.name))
    let file = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    for key in (file?["tokens"] as? [String: Any] ?? [:]).keys {
      XCTAssertTrue(names.contains(key), "\(key) is saved but no token reads it")
    }
  }

  func testFallbacksSitInsideTheirRanges() {
    for token in AppTokens.all {
      // A state that leaves a property alone has no value to be in range.
      if token.isOverride, token.fallback == Token.unset { continue }
      XCTAssertTrue(token.range.contains(token.fallback), token.name)
    }
  }
}
