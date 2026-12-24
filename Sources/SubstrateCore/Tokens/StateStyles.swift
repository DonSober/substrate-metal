import ZeroKitCore
import ZeroKitUIAdapter

/// Something about a control that its state can change.
public enum StateProperty: Int, CaseIterable, Sendable {
  /// White, ink and a hairline laid over it.
  case white, shade, edge
  /// How dark its text or icon is.
  case ink
  /// How far its icon goes toward its named colour.
  case tint
  /// The size of what's on it, about its middle.
  case size
  case opacity

  /// Its name in `component-tokens.json`, and in the panel.
  var key: String { "\(self)" }
  var label: String {
    switch self {
    case .white: "White"
    case .shade: "Shade"
    case .edge: "Edge"
    case .ink: "Ink"
    case .tint: "Color"
    case .size: "Size"
    case .opacity: "Opacity"
    }
  }

  fileprivate var help: String {
    switch self {
    case .white: "How much white is laid over it."
    case .shade: "How much ink is laid over it, to darken it."
    case .edge: "How dark the thin line round it is."
    case .ink: "How dark its text or icon is."
    case .tint: "How far its icon goes from its own ink to its color."
    case .size: "How big what's on it is drawn. The control itself keeps its size."
    case .opacity: "How strongly it shows."
    }
  }

  fileprivate var range: ClosedRange<Double> {
    switch self {
    case .shade: 0...0.5
    case .size: 0.5...1.5
    default: 0...1
    }
  }

  fileprivate var unit: String { self == .size ? "×" : "" }
  /// Its value where nothing sets one.
  var plain: Double { self == .size || self == .opacity || self == .ink ? 1 : 0 }
}

/// A control's look in one moment, every property settled.
public struct StateLook: Equatable, Sendable {
  public var white: Float = 0, shade: Float = 0, edge: Float = 0
  public var ink: Float = 1
  public var tint: Float = 0
  public var size: Float = 1
  public var opacity: Float = 1
}

/// How one kind of control looks in each of its states: what it is at rest, and only what a state
/// changes. A state that sets nothing for a property leaves it as the ones before it had it, so tuning
/// Rest carries through. Which state wins is `PartState.value`'s to say.
public final class StateStyle: Sendable {
  /// Where a control's ink at rest comes from.
  enum RestInk: Sendable {
    /// A strength picked in the component's Ink folder.
    case use(InkUse)
    /// A number of its own.
    case value(Double)
  }

  /// "docRow.menu". Its values are saved as "docRow.menu.hover.ink".
  public let id: String
  /// What the panel calls it.
  public let name: String
  /// The states it has besides Rest, as the panel lists them.
  public let phases: [PartPhase]
  /// What it calls being on: "Open", "Picked".
  let onName: String
  let properties: [StateProperty]
  let restInk: RestInk?
  /// Its values at rest that are tuned here. A picked ink isn't one, and neither is full size.
  private let rests: [StateProperty: Token]
  private let overrides: [PartPhase: [StateProperty: Token]]

  init(_ id: String, _ name: String, ink: RestInk? = nil, _ properties: [StateProperty], on onName: String = "On",
       phases: [PartPhase] = [.hover, .pressed, .focused], tunesRest: Bool = true, _ values: [PartPhase: [StateProperty: Double]]) {
    self.id = id
    self.name = name
    self.phases = phases
    self.onName = onName
    self.properties = properties
    restInk = ink
    var rests: [StateProperty: Token] = [:], overrides: [PartPhase: [StateProperty: Token]] = [:]
    func token(_ property: StateProperty, _ phase: PartPhase, _ fallback: Double, isOverride: Bool) -> Token {
      Token("\(id).\(phase.rawValue).\(property.key)", property.label, fallback, property.range, step: 0.01, unit: property.unit,
            isOverride: isOverride, help: property.help)
    }
    for property in properties {
      switch property {
      case _ where !tunesRest: break
      case .white, .shade, .edge: rests[property] = token(property, .rest, 0, isOverride: false)
      case .ink: if case .value(let value) = ink { rests[property] = token(property, .rest, value, isOverride: false) }
      case .tint, .size, .opacity: break
      }
      for phase in phases {
        overrides[phase, default: [:]][property] = token(property, phase, values[phase]?[property] ?? Token.unset, isOverride: true)
      }
    }
    self.rests = rests
    self.overrides = overrides
  }

  /// The token a state's value is tuned with; nil for one that isn't tuned here.
  func token(_ property: StateProperty, _ phase: PartPhase) -> Token? {
    phase == .rest ? rests[property] : overrides[phase]?[property]
  }

  /// Every value it saves.
  public var tokens: [Token] {
    ([.rest] + phases).flatMap { phase in properties.compactMap { token($0, phase) } }
  }

  /// Which of its states and properties a token is.
  func place(of name: String) -> (phase: PartPhase, property: StateProperty)? {
    for phase in [.rest] + phases {
      for property in properties where token(property, phase)?.name == name { return (phase, property) }
    }
    return nil
  }

  /// "Buttons · Hover · Shade", in the finder and the list of changes.
  func title(of token: Token) -> String {
    [name, place(of: token.name).map { label($0.phase) }, token.label].compactMap { $0 }.joined(separator: " · ")
  }

  /// What the panel and the list of changes call a state of it.
  func label(_ phase: PartPhase) -> String {
    switch phase {
    case .rest: "Rest"
    case .on: onName
    case .hover: "Hover"
    case .pressed: "Pressed"
    case .focused: "Focus"
    case .disabled: "Dimmed"
    }
  }

  // MARK: Looks

  /// What Rest has for a property.
  func rest(_ property: StateProperty) -> Double {
    if property == .ink, case .use(let use) = restInk { return Double(use.alpha) }
    return rests[property]?.value ?? property.plain
  }

  /// What a state sets a property to, or nil where it leaves it alone.
  func override(_ property: StateProperty, _ phase: PartPhase) -> Double? {
    guard let value = overrides[phase]?[property]?.value, value != Token.unset else { return nil }
    return value
  }

  /// A property held in one state, and the state that set it: a press comes on top of hovering.
  func settled(_ property: StateProperty, in phase: PartPhase) -> (value: Double, from: PartPhase) {
    if let value = override(property, phase) { return (value, phase) }
    if phase == .pressed, let value = override(property, .hover) { return (value, .hover) }
    return (rest(property), .rest)
  }

  /// Its values as numbers in a row, read many times a frame and rebuilt when one is tuned.
  private struct Table {
    var revision: Int
    var rest: [Float]
    var overrides: [Float?]
    var look: StateLook
  }
  @MainActor private var table: Table?

  @MainActor private func current() -> Table {
    let revision = TokenLibrary.shared.revision
    if let table, table.revision == revision { return table }
    let all = StateProperty.allCases
    var made = Table(revision: revision, rest: all.map { Float(rest($0)) },
                     overrides: PartPhase.allCases.flatMap { phase in all.map { override($0, phase).map(Float.init) } },
                     look: StateLook())
    made.look = look(.rest, made)
    table = made
    return made
  }

  /// How it looks in `state`.
  @MainActor public func look(_ state: PartState) -> StateLook {
    let table = current()
    return state == .rest ? table.look : look(state, table)
  }

  private func look(_ state: PartState, _ table: Table) -> StateLook {
    let count = StateProperty.allCases.count
    func value(_ property: StateProperty) -> Float {
      state.value(rest: table.rest[property.rawValue]) { table.overrides[$0.index * count + property.rawValue] }
    }
    return StateLook(white: value(.white), shade: value(.shade), edge: value(.edge), ink: value(.ink), tint: value(.tint),
                     size: value(.size), opacity: value(.opacity))
  }
}

extension PartPhase {
  /// Its place in `allCases`.
  fileprivate var index: Int {
    switch self {
    case .rest: 0
    case .on: 1
    case .hover: 2
    case .pressed: 3
    case .focused: 4
    case .disabled: 5
    }
  }
}

extension AppTokens {
  /// Every control's look in each of its states. Each style is tuned in the story of the component it's
  /// part of (`ComponentStory.states`).
  public enum States {
    private static let button: [StateProperty] = [.white, .shade, .edge, .ink, .size]

    public static let rail = StateStyle(
      "rail.item", "Sections", ink: .use(Inks.railIcon), [.shade, .edge, .ink, .size], on: "Current",
      phases: [.on, .hover, .pressed, .focused],
      [.on: [.shade: 0.04, .ink: 1], .hover: [.shade: 0.04, .ink: 1], .pressed: [.shade: 0.08, .size: 0.94]])

    public static let selectionButton = StateStyle(
      "selectionBar.button", "Buttons", ink: .use(Inks.barButton), button,
      [.hover: [.white: 0.4], .pressed: [.shade: 0.06, .size: 0.97]])

    /// Everything on a pill (`Scene/Tray.swift`): the unit, the arrows, the layout picked, the filter button.
    public static let pill = StateStyle(
      "pill.raised", "Pill", ink: .use(Inks.pill), button, [.hover: [.ink: 1], .pressed: [.shade: 0.06, .size: 0.94]])
    /// An icon in a tray with no pill of its own.
    public static let quiet = StateStyle(
      "pill.quiet", "Quiet", ink: .use(Inks.quiet), [.ink, .size], [.hover: [.ink: 1], .pressed: [.size: 0.94]])

    public static let chipRemove = StateStyle(
      "filterChip.remove", "Remove", ink: .use(Inks.chipRemove), [.ink, .size],
      [.hover: [.ink: 0.8], .pressed: [.ink: 1, .size: 0.9]])
    public static let chipClear = StateStyle(
      "filterChip.clear", "Clear all", ink: .use(Inks.chipClear), [.ink, .tint, .size],
      [.hover: [.tint: 1], .pressed: [.size: 0.9], .focused: [.tint: 1]])

    /// One fill glides from row to row and one lies under each run of selected ones, on motion of their
    /// own (`RowHover`, `SelectionFills`). At rest a row has its stripe.
    public static let row = StateStyle(
      "docRow.row", "Row", [.shade], on: "Selected", phases: [.on, .hover], tunesRest: false, [.hover: [.shade: 0.04]])
    public static let rowMenu = StateStyle(
      "docRow.menu", "Menu button", ink: .use(Inks.rowMore), button, on: "Open", phases: [.on, .hover, .pressed, .focused],
      [.on: [.white: 0.251, .ink: 0.75], .hover: [.white: 0.251, .ink: 0.75], .pressed: [.shade: 0.06, .size: 0.94]])
    public static let more = StateStyle(
      "docTable.more", "Show more", ink: .use(Inks.tableMore), [.white, .shade, .ink],
      [.hover: [.white: 0.2], .pressed: [.shade: 0.04]])
    public static let checkbox = StateStyle(
      "checkbox.box", "Box", [.shade, .size], [.hover: [.shade: 0.06], .pressed: [.shade: 0.12, .size: 0.92]])
    /// Between them the ink moves as `HeaderMotion` has it.
    public static let headerLabel = StateStyle(
      "tableHeader.label", "Names", ink: .value(0.5), [.ink], on: "Sorted", phases: [.on, .hover],
      [.on: [.ink: 0.8], .hover: [.ink: 1]])

    /// Its hover is the highlight, which the arrow keys move too.
    public static let menuRow = StateStyle(
      "menu.row", "Rows", ink: .use(Inks.menuRow), [.shade, .ink, .opacity], phases: [.hover, .pressed, .disabled],
      [.hover: [.ink: 1], .pressed: [.shade: 0.04], .disabled: [.opacity: 0.4]])

    public static let periodRow = StateStyle(
      "periodSelect.row", "Rows", ink: .use(Inks.pill), [.shade, .ink], phases: [.hover, .pressed],
      [.hover: [.ink: 1], .pressed: [.shade: 0.04]])
    public static let newInvoice = StateStyle(
      "periodBar.new", "New invoice", [.white, .shade, .edge, .size],
      [.hover: [.white: 0.1], .pressed: [.white: 0.04, .size: 0.94]])
    /// Typing in it is its focus, however it got there.
    public static let searchField = StateStyle(
      "searchField.field", "Field", [.white, .shade, .edge], phases: [.hover, .focused],
      [.hover: [.edge: 0.1], .focused: [.edge: 0.24]])

    public static let all = [rail, selectionButton, pill, quiet, chipRemove, chipClear, row, rowMenu, more, checkbox,
                             headerLabel, menuRow, periodRow, newInvoice, searchField]
  }
}
