import XCTest
import ZeroKitCore
import ZeroKitUIAdapter
@testable import SubstrateCore

/// Guards setups against what would go wrong without a sound: a toggle or piece that isn't there,
/// a setup that comes back different from the file, and a file written over because it didn't read.
@MainActor
final class SetupTests: XCTestCase {
  private final class Measurer: TextMeasuring {
    func width(of text: String, role: FontRole, sizePt: CGFloat, features: TextFeatures) -> CGFloat { 0 }
  }

  private let checkedIn = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Sources/SubstrateCore/Resources/playground-setups.json")

  private func temporary() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("setups-\(UUID().uuidString).json")
    addTeardownBlock { try? FileManager.default.removeItem(at: url) }
    return url
  }

  func testEveryShippedSetupNamesThingsItsViewHas() throws {
    let env = StoryEnvironment(
      docs: [], days: Days(now: Date(timeIntervalSince1970: 0)), avatars: Avatars(), measurer: Measurer(),
      appearance: Appearance(), reduceMotion: { false }, scale: { 2 }, drawRows: { _, _, _, _ in [] },
      ui: ZeroKitRenderer())
    let stories = ComponentBrowser(env, history: TuningHistory()).stories
    let library = SetupLibrary(url: checkedIn)
    XCTAssertNil(library.failure)
    for (id, setups) in library.views {
      let view = try XCTUnwrap(stories[id] as? any SystemView, "\(id) isn't a view")
      XCTAssertEqual(Set(setups.map(\.name)).count, setups.count, "\(id) has two setups of one name")
      for setup in setups {
        XCTAssert(Set(setup.toggles).isSubset(of: view.toggles.map(\.id)), "\(id), \(setup.name): unknown toggle")
        XCTAssert(Set((setup.positions ?? [:]).keys).isSubset(of: view.pieces.map(\.id)),
                  "\(id), \(setup.name): unknown piece")
      }
    }
  }

  func testADuplicateComesBackAsItWasMade() {
    let url = temporary()
    var backdrop = CanvasBackdrop()
    backdrop.color.h = 12
    let made = CanvasSetup(name: "", toggles: ["ink"], positions: ["menuPiece": [0.25, 0.5]],
                           backdrop: BackdropLook(backdrop))
    let library = SetupLibrary(url: url, fallback: checkedIn)
    let name = library.duplicate(made, named: "Baselines", in: "type")
    let read = SetupLibrary(url: url).setups(for: "type")
    XCTAssertEqual(read, library.setups(for: "type"))
    XCTAssertEqual(read.last?.name, name)
    XCTAssert(read.last?.matches(made) == true)
    XCTAssertEqual(SetupLibrary(url: url).setups(for: "color"), SetupLibrary(url: checkedIn).setups(for: "color"))
  }

  func testAFileThatDoesNotReadIsLeftAlone() throws {
    let url = temporary()
    try Data("{ half".utf8).write(to: url)
    let library = SetupLibrary(url: url, fallback: checkedIn)
    library.duplicate(CanvasSetup(name: "", toggles: []), named: nil, in: "type")
    XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "{ half")
    XCTAssertNotNil(library.failure)
  }
}
