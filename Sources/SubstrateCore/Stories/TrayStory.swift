import CoreGraphics
import SubstrateMotion
import ZeroKitCore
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
  let swaps = Swaps(glass: [.tray, .pill], inks: [AppTokens.Inks.pill, AppTokens.Inks.quiet, AppTokens.Inks.word])

  init(_ env: StoryEnvironment) { self.env = env }

  var controls: [StoryControl] {
    let names: [Tray.Kind: String] = [.standard: "Standard", .floating: "Floating", .dark: "Dark"]
    return [.slider("kind", "Tray", Double(Tray.Kind.allCases.firstIndex(of: kind) ?? 0), 0...Double(Tray.Kind.allCases.count - 1),
                    help: "The kind of tray: the page's, the selection bar's or New invoice's.") { names[Tray.Kind.allCases[Int($0)]] ?? "" }]
      + places.enumerated().map { i, kind in
      .slider("\(i)", "Element \(i + 1)", Double(kind.rawValue), 0...Double(Kind.allCases.count - 1),
              help: "What's here in the tray.") { Kind(rawValue: Int($0))?.name ?? "" }
    }
  }

  /// The three sizes of the page's that only trays and pills have.
  static let shared = [AppTokens.Page.controlHeight, AppTokens.Page.pillHeight, AppTokens.Page.controlRadius]
  var tokens: [Token] { AppTokens.Tray.all + AppTokens.Pill.all + Self.shared }
  let states = [AppTokens.States.pill, AppTokens.States.quiet]
  var stateSources: [ControlStates] { [buttons.states] }
  func prepare(for style: StateStyle) {
    if !places.contains(style === AppTokens.States.pill ? .icon : .quiet) { places = [.text, .word, .icon, .quiet, .caret] }
  }
  var paints: [Paint] {
    typealias P = AppTokens.Palette
    return [.color(P.ink), .strength(P.label), .strength(P.muted), .strength(P.hairline), .strength(P.group)]
  }
  var styles: [TextToken] { [AppTokens.Text.bar] }
  var motions: [MotionPreset] { [AppMotion.hoverFade, AppMotion.pressFade] }
  func demo(_ transition: String) -> [DemoStep] {
    fadeDemo(transition, places.indices.map(Self.id), { [unowned self] in buttons }) ?? []
  }

  func set(_ key: String, to value: Double) {
    if key == "kind" { kind = Tray.Kind.allCases[min(max(0, Int(value)), Tray.Kind.allCases.count - 1)] }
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
    tray.draw(ctx, in: frame(tray.size, in: stage), env.appearance.buttons, controls: buttons)
  }
}
