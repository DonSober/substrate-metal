import XCTest
import ZeroKitCore
import ZeroKitUIAdapter
@testable import SubstrateCore

/// Guards the playground's panels against what would go wrong without a sound: a size no panel can
/// tune, or one that two of them do, and a "Made of" link that goes nowhere.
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

  func testEveryPartIsAStory() {
    let stories = stories
    let ids = Set(stories.map(\.info.id))
    for story in stories {
      for part in story.parts {
        XCTAssertTrue(ids.contains(part), "\(story.info.id) is made of \(part), which isn't a story")
      }
    }
  }
}
