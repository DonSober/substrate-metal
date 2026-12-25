import CoreGraphics
import ZeroKitMotion
import ZeroKitCore
import ZeroKitStyle
import ZeroKitUIAdapter

/// The tray and what goes in one, where what every such control shares is tuned. Its content is picked
/// element by element, since that's how a control is made of them.
@MainActor
final class TrayStory: ComponentStory {
  /// What a place in the tray can hold.
  private enum Kind: Int, CaseIterable {
    case nothing, text, icon, quiet, word, caret

    var name: String {
      switch self {
      case .nothing: "Nothing"
      case .text: "Text"
      case .icon: "Icon"
      case .quiet: "Quiet icon"
      case .word: "Word"
      case .caret: "Caret"
      }
    }
  }

  let info = StoryInfo(id: "tray", name: "Tray and Pill", tier: .primitive,
                       description: "A row of elements that each bring their own space. Swap one, and the tray fits what's left.")
  private let env: StoryEnvironment
  private var places: [Kind] = [.text, .word, .icon, .quiet, .caret]
  private var kind = Tray.Kind.standard
  private lazy var buttons = env.pageControls(info.id) { _ in }
  let swaps = Swaps(glass: [.tray, .pill])

  init(_ env: StoryEnvironment) { self.env = env }

  var controls: [StoryControl] {
    let kinds = Tray.Kind.all
    return [.slider("kind", "Tray", Double(kinds.firstIndex(of: kind) ?? 0), 0...Double(kinds.count - 1),
                    help: "The kind of tray: the page's, the selection bar's or New invoice's.") { kinds[Int($0)].name.capitalized }]
      + places.enumerated().map { i, kind in
      .slider("\(i)", "Element \(i + 1)", Double(kind.rawValue), 0...Double(Kind.allCases.count - 1),
              help: "What's here in the tray.") { Kind(rawValue: Int($0))?.name ?? "" }
    }
  }

  var tokens: [Token] {
    AppTokens.Tray.all + AppTokens.Pill.all + [AppTokens.Page.controlRadius, AppTokens.Size.lg, AppTokens.Size.sm, AppTokens.Size.hairline, AppTokens.Motion.pressScale]
  }
  let states = [AppTokens.States.pill, AppTokens.States.quiet]
  var stateSources: [ControlStates] { [buttons.states] }
  func prepare(for style: StateStyle) {
    if !places.contains(style === AppTokens.States.pill ? .icon : .quiet) { places = [.text, .word, .icon, .quiet, .caret] }
  }
  var colors: [ColorRole] {
    [.action.text.primary, .action.icon.primary, .action.icon.secondary, .action.icon.tertiary, .action.text.tertiary,
     .container.background.recessed, .container.border.faint, .action.background.raised, .action.shadow.raised]
  }
  var styles: [TextToken] { [AppTokens.Text.body] }
  var motions: [MotionPreset] { [AppMotion.hoverFade, AppMotion.pressFade] }
  func demo(_ transition: String) -> [DemoStep] {
    fadeDemo(transition, places.indices.map(Self.id), { [unowned self] in buttons }) ?? []
  }

  func set(_ key: String, to value: Double) {
    if key == "kind" { kind = Tray.Kind.all[min(max(0, Int(value)), Tray.Kind.all.count - 1)] }
    if let place = Int(key), let kind = Kind(rawValue: Int(value)) { places[place] = kind }
  }

  private static func id(_ place: Int) -> String { "element.\(place)" }

  private var tray: Tray {
    // Pills next to each other are a group, so they keep the pills' gap.
    var items: [Box<Element>] = [], pills: [Box<Element>] = []
    func endGroup() {
      if !pills.isEmpty { items.append(.group(pills, in: kind)) }
      pills = []
    }
    for (i, place) in places.enumerated() {
      let id = Self.id(i), label = "Element \(i + 1)"
      switch place {
      case .nothing: break
      case .text: pills.append(.pill("Week", env.measurer, id: id, label: label, in: kind))
      case .icon: pills.append(.pill(.filter, id: id, label: label, in: kind))
      case .quiet: pills.append(.pill(.grid, id: id, label: label, style: AppTokens.States.quiet, isRaised: false, in: kind))
      case .word:
        endGroup()
        items.append(.word("to", env.measurer, in: kind))
      case .caret:
        endGroup()
        items.append(.slot(style: AppTokens.States.quiet, in: kind) { $0.icon(.chevronDown) })
      }
    }
    endGroup()
    return Tray(items, kind: kind)
  }

  func contentBounds(in stage: CGRect) -> CGRect? { frame(tray.size, in: stage) }

  private func frame(_ size: CGSize, in stage: CGRect) -> CGRect {
    CGRect(x: (stage.midX - size.width / 2).rounded(), y: (stage.midY - size.height / 2).rounded(), width: size.width, height: size.height)
  }

  func draw(in ctx: RenderContext, stage: CGRect, pointer: CGPoint?) {
    let tray = tray
    tray.draw(ctx, in: frame(tray.size, in: stage), env.appearance.buttons.finish, controls: buttons)
  }
}
