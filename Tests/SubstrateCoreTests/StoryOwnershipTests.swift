import XCTest
import ZeroKitMotion
import ZeroKitComponents
import ZeroKitCore
import ZeroKitUIAdapter
@testable import SubstrateCore

/// Guards the playground against what would go wrong without a sound: a value no page can tune, a state nothing can hold,
/// a transition nothing plays, an icon that isn't listed, and a piece of glass that can't be seen.
@MainActor
final class StoryOwnershipTests: XCTestCase {
  private final class Measurer: TextMeasuring {
    func width(of text: String, role: FontRole, sizePt: CGFloat, features: TextFeatures) -> CGFloat { 0 }
  }

  private let shelf = StoryShelf(StoryEnvironment(
    docs: [], days: Days(now: Date(timeIntervalSince1970: 0)), avatars: Avatars(), measurer: Measurer(),
    appearance: Appearance(), reduceMotion: { false }, scale: { 2 }, drawRows: { _, _, _, _ in [] },
    ui: ZeroKitRenderer()))
  private lazy var catalog = Catalog(shelf)
  private var stories: [any ComponentStory] { shelf.listed }

  /// A value is a page of its own, once, or it belongs to a state, which has a page's States.
  func testEverySavedValueHasAPage() {
    var pages: [String: Int] = [:], states = Set<String>()
    for item in catalog.items {
      switch item.kind {
      case .story(let story): states.formUnion(story.states.flatMap(\.tokens).map { "token.\($0.name)" })
      case .primitive(let primitive): states.formUnion(primitive.states.flatMap(\.tokens).map { "token.\($0.name)" })
      default: for id in item.changes { pages[id, default: 0] += 1 }
      }
    }
    for token in AppTokens.saved {
      let id = "token.\(token.name)"
      XCTAssertEqual(pages[id, default: 0], states.contains(id) ? 0 : 1, "\(token.name) should have one page in the playground")
    }
    for preset in AppMotion.all { XCTAssertEqual(pages["motion.\(preset.name)"], 1, "\(preset.name) should have one page in the playground") }
    XCTAssertEqual(Set(catalog.items.map(\.id)).count, catalog.items.count, "Two things have one id")
  }

  func testEverySizeBelongsToOneComponentAtMost() {
    let listed = Dictionary(grouping: stories.flatMap { s in s.tokens.map { (token: $0.name, story: s.info.id) } }, by: \.token)
    for (token, owners) in listed { XCTAssertEqual(owners.count, 1, "\(token) is in \(owners.map(\.story))") }
  }

  /// What a kit control is made of, but no page of one lists, can't be found from the control.
  func testEveryKitValueIsInAPrimitive() {
    for token in KitTokens.sizes { XCTAssertTrue(Primitive.all.contains { $0.sizes.contains(token) }, "No primitive lists \(token.name)") }
    for style in KitTokens.texts { XCTAssertTrue(Primitive.all.contains { $0.texts.contains { $0.name == style.name } }, "No primitive lists \(style.name)") }
    for style in KitTokens.States.all { XCTAssertTrue(Primitive.all.contains { $0.states.contains { $0 === style } }, "No primitive lists \(style.id)") }
  }

  /// A style no story lists can't be tuned, and one two stories list would be two sets of sliders for
  /// the same values. Without a source, picking a state would hold nothing.
  func testEveryStateIsTunedInOneStory() {
    for style in AppTokens.States.all {
      XCTAssertEqual(stories.filter { $0.states.contains { $0 === style } }.count, 1, "\(style.id) should be in one story's states")
    }
    for story in stories where !story.states.isEmpty {
      XCTAssertFalse(story.stateSources.isEmpty, "\(story.info.id) has no controls to hold in a state")
    }
  }

  /// A transition plays by putting its component through a run; one without would sit still.
  func testEveryTransitionHasAComponentThatPlaysIt() {
    for preset in AppMotion.transitions {
      XCTAssertFalse(shelf.players(of: preset).isEmpty, "Nothing plays \(preset.name)")
      XCTAssertNotNil(MotionToken.followed(by: preset), "\(preset.name) follows no token")
    }
  }

  func testEveryIconIsListed() throws {
    let folder = AppTokens.file.url.deletingLastPathComponent().appendingPathComponent("../../Substrate/Resources/Icons").standardizedFileURL
    let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".svg") }.map { String($0.dropLast(4)) }
    XCTAssertEqual(Set(files), Set(CatalogIcon.all.map(\.file)))
  }

  func testEveryPartIsAStory() {
    for story in stories {
      for part in story.parts { XCTAssertNotNil(shelf[part], "\(story.info.id) is made of \(part), which isn't a story") }
    }
  }

  func testEveryPieceOfGlassCanBeSeen() {
    let shown = Set((stories + shelf.held).flatMap(\.swaps.glass))
    for surface in GlassSurface.allCases { XCTAssertTrue(shown.contains(surface), "No story draws \(surface.rawValue)") }
  }
}
