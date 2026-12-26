import ZeroKitMotion

/// Every story there is, made once. To add one: write it in `Stories/`, and list it here.
@MainActor
final class StoryShelf {
  private static let all: [(StoryEnvironment) -> any ComponentStory] = [
    { _ in StatusIconStory() }, { _ in PaidRingStory() }, { _ in ParagraphStory() },
    { TrayStory($0) }, { ClientAvatarStory($0) }, { CheckboxStory($0) },
    // Several play the same transition: the first here is the one it's seen in.
    { PeriodBarStory($0) }, { LayoutToggleStory($0) }, { PeriodSelectStory($0) }, { FilterChipStory($0) }, { FilterMenuStory($0) },
    { RowMenuStory($0) }, { CommandsStory($0) }, { TableHeaderStory($0) }, { SectionHeaderStory($0) }, { SelectionBarStory($0) },
    { TimelineStory($0) }, { SearchFieldStory($0) }, { DocRowStory($0) }, { RailStory($0) },
    { DocTableStory($0) }, { MorphingTableStory($0) }, { HeatmapStory($0) }, { ScrollTableStory($0) },
  ]

  /// The playground's list of them.
  let listed: [any ComponentStory]
  /// A menu and a tooltip held open, to judge glass by.
  let held: [any ComponentStory]
  private let byID: [String: any ComponentStory]

  init(_ env: StoryEnvironment) {
    listed = Self.all.map { $0(env) }
    held = [MenuPiece(env), TooltipPiece(env)]
    // Of two with one id the first is kept: `StoryOwnershipTests` says which id it is.
    byID = Dictionary(listed.map { ($0.info.id, $0) }, uniquingKeysWith: { first, _ in first })
  }

  subscript(id: String) -> (any ComponentStory)? { byID[id] }

  /// What can play a transition, and which of its own it plays. A token is played by all that follow it.
  func players(of preset: MotionPreset) -> [(story: any ComponentStory, transition: String)] {
    let isToken = MotionToken.all.contains(preset)
    let played = isToken ? AppMotion.transitions.filter { $0.follows == preset.name && !$0.isException } : [preset]
    var players: [(story: any ComponentStory, transition: String)] = []
    for transition in played {
      for story in listed where story.motions.contains(transition) && !players.contains(where: { $0.story === story }) && !story.demo(transition.name).isEmpty {
        players.append((story, transition.name))
      }
    }
    return players
  }

  func tokensChanged() {
    for story in listed + held { story.tokensChanged() }
  }
}
