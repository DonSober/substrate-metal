import XCTest
import ZeroKitCore
import ZeroKitUIAdapter
@testable import SubstrateCore

/// Guards the playground against what would go wrong without a sound: a size no panel can tune, or
/// one that two of them do, a value the finder misses, a "Made of" link that goes nowhere, and a piece of glass no view can show.
@MainActor
final class StoryOwnershipTests: XCTestCase {
  private final class Measurer: TextMeasuring {
    func width(of text: String, role: FontRole, sizePt: CGFloat, features: TextFeatures) -> CGFloat { 0 }
  }

  private var stories: [any ComponentStory] {
    let env = StoryEnvironment(
      docs: [], days: Days(now: Date(timeIntervalSince1970: 0)), avatars: Avatars(), measurer: Measurer(),
      appearance: Appearance(), reduceMotion: { false }, scale: { 2 }, drawRows: { _, _, _, _ in [] },
      ui: ZeroKitRenderer())
    return Array(ComponentBrowser(env).stories.values)
  }

  func testEverySizeIsTunedInOneStory() {
    let listed = Dictionary(grouping: stories.flatMap { s in s.tokens.map { (token: $0.name, story: s.info.id) } },
                            by: \.token)
    for token in AppTokens.sizes {
      XCTAssertEqual(listed[token.name]?.map(\.story).count ?? 0, 1,
                     "\(token.name) should be in one story's tokens, and is in \(listed[token.name]?.map(\.story) ?? [])")
    }
  }

  /// The plan's "Every component's panel" table: the values each panel edits. SelectionBar's bottom
  /// inset and DocTable's gap below stay until Shape and space takes them.
  func testEveryComponentPanelEditsOnlyItsOwn() {
    let expected = [
      "icons": 0, "statusIcon": 3, "paidRing": 1, "clientAvatar": 1, "checkbox": 2, "docRow": 10, "selectionBar": 13,
      "searchField": 4, "periodSelect": 8, "periodBar": 13, "layoutToggle": 5, "sectionHeader": 6, "tableHeader": 7,
      "timelineScrubber": 9, "filterMenu": 14, "filterChip": 10, "rowMenu": 2, "commands": 5, "heatmap": 11,
      "docTable": 13, "morphingTable": 0, "scrollTable": 0,
    ]
    let all = Dictionary(uniqueKeysWithValues: stories.map { ($0.info.id, $0) })
    for (id, count) in expected {
      guard let story = all[id] else {
        XCTFail("No story \(id)")
        continue
      }
      XCTAssertEqual(story.tokens.count + story.ownGlass { all[$0] }.count + story.swaps.inks.count, count, id)
    }
  }

  /// Motion plays a transition by putting its component through a run; one without would sit still.
  func testEveryTransitionHasAComponentThatPlaysIt() {
    let all = Dictionary(uniqueKeysWithValues: stories.map { ($0.info.id, $0) })
    for preset in AppMotion.all {
      let players = ComponentBrowser.playerOrder.filter { all[$0]?.motions.contains(preset) == true }
      XCTAssertFalse(players.isEmpty, "Nothing plays \(preset.name)")
      for id in players {
        XCTAssertFalse(all[id]?.demo(preset.name).isEmpty ?? true, "\(id) has no run for \(preset.name)")
      }
      XCTAssertNotNil(AppMotion.job(of: preset.name), "\(preset.name) has no job")
    }
  }

  /// The finder's index comes from the stories, so a value none of them lists can't be searched for.
  func testEveryValueCanBeFound() {
    let found = Set(stories.flatMap { $0.values.map(\.name) })
    for token in AppTokens.all {
      // A colour's or a text style's parts are found by its own name.
      let whole = token.name.split(separator: ".").dropLast().joined(separator: ".")
      XCTAssertTrue(found.contains(token.name) || found.contains(whole), "The finder can't find \(token.name)")
    }
    for preset in AppMotion.all {
      XCTAssertTrue(found.contains(preset.name), "The finder can't find \(preset.name)")
    }
  }

  func testEveryPartIsAStory() {
    let stories = stories
    let ids = Set(stories.map(\.info.id))
    for story in stories {
      for part in story.parts {
        XCTAssertTrue(ids.contains(part), "\(story.info.id) is made of \(part), which isn't a story")
      }
    }
  }

  func testEveryViewKeepsItsLimits() {
    for case let view as any SystemView in stories {
      XCTAssertLessThanOrEqual(view.toggles.count, 6, "\(view.info.id) has too many toggles")
      XCTAssertLessThanOrEqual(view.pieces.count, 8, "\(view.info.id) has too many pieces")
    }
  }

  func testEveryPieceOfGlassCanBeBroughtOntoMaterial() {
    let material = stories.compactMap { $0 as? MaterialView }.first
    let shown = Set(material?.pieces.flatMap(\.surfaces) ?? [])
    for surface in GlassSurface.allCases {
      XCTAssertTrue(shown.contains(surface), "No piece on Material's canvas draws \(surface.rawValue)")
    }
  }
}
