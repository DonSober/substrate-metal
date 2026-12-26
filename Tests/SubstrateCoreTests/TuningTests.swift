import Foundation
import ZeroKitMotion
import XCTest
import ZeroKitCore
import ZeroKitStyle
@testable import SubstrateCore

/// Guards what the playground would lose without a sound: a tuned value that undo doesn't put back,
/// that holding S to compare leaves behind, or that doesn't come back from the file it was saved to.
@MainActor
final class TuningTests: XCTestCase {
  private let token = AppTokens.all.first { $0.name == "docRow.height" }!
  private let preset = AppMotion.all[0]
  private let style = DesignLook.navItem
  private var before: (tuning: Tuning, saved: Tuning)!

  override func setUp() async throws {
    before = (.current, .saved)
    // Every test starts from nothing tuned and nothing saved.
    try load(saved: Tuning(tokens: [:], motion: [:], glass: .init()))
  }

  override func tearDown() async throws {
    try load(saved: before.saved)
    before.tuning.apply()
  }

  /// Makes `saved` what each library holds as its file, without touching one.
  private func load(saved: Tuning) throws {
    struct TokensFile: Encodable { let tokens: [String: Double] }
    struct MotionFile: Encodable { let presets: [String: MotionSpec] }
    try TokenLibrary.shared.load(JSONEncoder().encode(TokensFile(tokens: saved.tokens)))
    try MotionLibrary.shared.load(JSONEncoder().encode(MotionFile(presets: saved.motion)))
    try GlassPresetLibrary.shared.load(JSONEncoder().encode(saved.glass))
    StyleLibrary.shared.restore(saved.styles)
    XCTAssertEqual(try StyleFile.load(StyleLibrary.shared.encoded()), [])
  }

  /// One change to a value in each of the four libraries. Returns the new preset's id.
  @discardableResult
  private func tune() throws -> String {
    TokenLibrary.shared.set(token.fallback + 4, for: token)
    MotionLibrary.shared.set(.spring(visualDuration: 0.5, bounce: 0.3), for: preset)
    StyleLibrary.shared.set(.size(31), .radius, in: .hover, of: style)
    let glass = GlassPresetLibrary.shared
    glass.update("house") {
      $0.material.tint.w = 0.7
      $0.shadows = [GlassShadow(y: 2, blur: 6, opacity: 0.1)]
      $0.merge = 9
    }
    let own = try XCTUnwrap(glass.duplicate("house"))
    glass.rename(own, to: "Mine")
    glass.assign(own, to: .menuPanel)
    return own
  }

  private let place = "components/docRow"

  func testUndoAndRedoPutEveryLibraryBack() throws {
    let history = TuningHistory()
    let start = Tuning.current
    history.begin(at: place)
    try tune()
    history.end()
    let tuned = Tuning.current
    XCTAssertNotEqual(tuned, start)

    XCTAssertEqual(history.undo(), place)
    XCTAssertEqual(Tuning.current, start)
    XCTAssertNotNil(history.redo())
    XCTAssertEqual(Tuning.current, tuned)
  }

  func testAChangeOfNothingIsNoStep() {
    let history = TuningHistory()
    history.begin(at: place)
    TokenLibrary.shared.set(token.fallback, for: token)
    history.end()
    XCTAssertFalse(history.canUndo)
  }

  func testComparingWithSavedKeepsWhatWasTuned() throws {
    try tune()
    let tuned = Tuning.current

    // What holding S does, then letting go.
    Tuning.saved.apply()
    XCTAssertEqual(token.value, token.fallback)
    XCTAssertEqual(GlassPresetLibrary.shared.presetID(for: .menuPanel), GlassSurface.menuPanel.defaultPreset)
    XCTAssertNotEqual(style.value(.radius, in: .hover), .size(31))
    tuned.apply()

    XCTAssertEqual(Tuning.current, tuned)
    XCTAssertTrue(TokenLibrary.shared.isUnsaved(token))
    XCTAssertTrue(GlassPresetLibrary.shared.isUnsaved("house"))
  }

  func testSavedGlassPresetsLoadAsTheyWere() throws {
    let own = try tune()
    let file = temporaryFile()
    try GlassPresetLibrary.shared.save(to: file)
    XCTAssertFalse(GlassPresetLibrary.shared.hasUnsaved)

    let loaded = GlassPresetLibrary()
    try loaded.load(Data(contentsOf: file))
    XCTAssertEqual(loaded.presets, GlassPresetLibrary.shared.presets)
    XCTAssertEqual(loaded.preset(own)?.name, "Mine")
    XCTAssertEqual(loaded.presetID(for: .menuPanel), own)
  }

  /// A file that couldn't be read leaves the app on built-in values. Saving those would replace what the file holds,
  /// and nothing would say so.
  func testSaveWritesNothingOverAFileItCouldNotRead() throws {
    let name = GlassPresetLibrary.sourceURL.lastPathComponent
    addTeardownBlock { @MainActor in PresetFile.read(name) {} }
    XCTAssertNotNil(PresetFile.read(name) { try GlassPresetLibrary.shared.load(Data("<<<<<<< HEAD".utf8)) })
    XCTAssertEqual(try Tuning.unsavedFiles().map(\.name), [], "nothing is tuned yet, so there's nothing to refuse")

    try tune()
    XCTAssertThrowsError(try Tuning.unsavedFiles()) { error in
      XCTAssertEqual((error as? PresetFile.Unread)?.names, [name])
    }
  }

  /// Revert in the list at Save puts one value back; reverting the wrong one, or more than one,
  /// would lose tuning without a word.
  func testRevertingOneChangeKeepsTheOthers() throws {
    let before = Tuning.current
    let own = try tune()
    let changes = Change.between(before, .current, names: [:])
    let merge = try XCTUnwrap(changes.first { $0.id == "glass.house.merge" })

    merge.restore(from: before)

    let left = Change.between(before, .current, names: [:]).map(\.id)
    XCTAssertEqual(left, changes.map(\.id).filter { $0 != merge.id })
    XCTAssertEqual(GlassPresetLibrary.shared.presetID(for: .menuPanel), own)
  }

  /// A state that sets nothing goes on following Rest once saved. Written out as a number it would stop,
  /// and nobody would see it until they next tuned Rest.
  func testAStateLeftAloneIsNotSaved() throws {
    let style = AppTokens.States.newInvoice
    let left = try XCTUnwrap(style.token(.edge, .hover)), builtIn = try XCTUnwrap(style.token(.white, .hover))
    let rest = try XCTUnwrap(style.token(.edge, .rest))
    TokenLibrary.shared.set(Token.unset, for: builtIn)
    let file = temporaryFile()
    try TokenLibrary.shared.save(AppTokens.all, to: file)
    let text = try String(contentsOf: file, encoding: .utf8)
    XCTAssertFalse(text.contains(left.name))

    // One the app is built with and that was taken away stays away.
    try TokenLibrary.shared.load(Data(contentsOf: file))
    XCTAssertEqual(builtIn.value, Token.unset)

    TokenLibrary.shared.set(0.3, for: rest)
    XCTAssertEqual(style.settled(.edge, in: .hover).value, 0.3)
    XCTAssertEqual(style.settled(.edge, in: .pressed).from, .rest)
  }

  /// What the inspector saves for a style is what the next launch reads.
  func testASavedStyleLoadsAsItWas() throws {
    try tune()
    let file = temporaryFile()
    try StyleLibrary.shared.save(to: file)
    let saved = StyleLibrary.shared.changes
    XCTAssertEqual(StyleLibrary.shared.saved, saved)
    StyleLibrary.shared.restore([:])
    XCTAssertEqual(try StyleFile.load(Data(contentsOf: file)), [])
    XCTAssertEqual(StyleLibrary.shared.changes, saved)
    XCTAssertEqual(style.value(.radius, in: .hover), .size(31))
  }

  private func temporaryFile() -> URL {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("glass-\(UUID().uuidString).json")
    addTeardownBlock { try? FileManager.default.removeItem(at: file) }
    return file
  }
}
