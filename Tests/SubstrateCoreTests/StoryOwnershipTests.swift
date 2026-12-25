import XCTest
import ZeroKitMotion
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
    return Array(ComponentBrowser(env, history: TuningHistory()).stories.values)
  }

  func testEverySizeIsTunedInOneStory() {
    let listed = Dictionary(grouping: stories.flatMap { s in s.tokens.map { (token: $0.name, story: s.info.id) } },
                            by: \.token)
    for token in AppTokens.sizes {
      XCTAssertEqual(listed[token.name]?.map(\.story).count ?? 0, 1,
                     "\(token.name) should be in one story's tokens, and is in \(listed[token.name]?.map(\.story) ?? [])")
    }
  }

  /// The plan's "Every component's panel" table: the values each panel edits. What components share and the page's
  /// two gaps, between tables and under the selection bar, are Shape and space's. Icons' inks, and the amounts
  /// things move by, which the plan makes tunable later (phase 6), are each counted with their component.
  func testEveryComponentPanelEditsOnlyItsOwn() {
    let expected = [
      "icons": 0, "statusIcon": 4, "paidRing": 1, "clientAvatar": 1, "checkbox": 2, "docRow": 14, "selectionBar": 11,
      "searchField": 2, "tray": 12, "periodSelect": 7, "periodBar": 1, "layoutToggle": 0, "sectionHeader": 6, "tableHeader": 8,
      "timelineScrubber": 9, "filterMenu": 14, "filterChip": 7, "rowMenu": 1, "commands": 5, "heatmap": 11,
      "docTable": 15, "morphingTable": 0, "scrollTable": 0, "rail": 2,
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

  /// A style no story lists has no State picker, and one two stories list would be two sets of sliders for
  /// the same values. Without a source, picking a state would hold nothing.
  func testEveryStateIsTunedInOneStory() {
    let stories = stories
    for style in AppTokens.States.all {
      XCTAssertEqual(stories.filter { $0.states.contains { $0 === style } }.count, 1, "\(style.id) should be in one story's states")
    }
    for story in stories where !story.states.isEmpty {
      XCTAssertFalse(story.stateSources.isEmpty, "\(story.info.id) has no controls to hold in a state")
    }
  }

  /// Motion plays a transition by putting its component through a run; one without would sit still.
  func testEveryTransitionHasAComponentThatPlaysIt() {
    let all = Dictionary(uniqueKeysWithValues: stories.map { ($0.info.id, $0) })
    for preset in AppMotion.transitions {
      let players = ComponentBrowser.playerOrder.filter { all[$0]?.motions.contains(preset) == true }
      XCTAssertFalse(players.isEmpty, "Nothing plays \(preset.name)")
      for id in players {
        XCTAssertFalse(all[id]?.demo(preset.name).isEmpty ?? true, "\(id) has no run for \(preset.name)")
      }
      XCTAssertNotNil(MotionToken.followed(by: preset), "\(preset.name) follows no token")
    }
  }

  /// A colour or strength no story lists is never outlined, and no panel links to it.
  func testEveryColorAndStrengthIsPainted() {
    let stories = stories
    let pieces = stories.compactMap { $0 as? ColorView }.first?.pieces.map(\.story) ?? []
    let painted = Set((stories + pieces).flatMap { $0.paints.map(\.name) })
    for name in AppTokens.namedColors.map(\.name) + AppTokens.strengths.map(\.name) {
      XCTAssertTrue(painted.contains(name), "Nothing lists \(name) in its paints")
    }
  }

  /// Shape and space sorts sizes by name, so a radius named otherwise would drop out of its Radii.
  func testShapeAndSpaceListsEveryRadius() {
    let shape = stories.compactMap { $0 as? ShapeView }.first
    XCTAssertEqual(shape?.listed.filter { ShapeKind($0) == .radius }.count, 18)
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
    for use in AppTokens.Inks.all {
      XCTAssertTrue(found.contains(FoundValue.name(of: use)), "The finder can't find \(use.name)")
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
