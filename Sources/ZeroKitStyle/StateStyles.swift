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
  public var key: String { "\(self)" }
  public var label: String {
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
  public var plain: Double { self == .size || self == .opacity || self == .ink ? 1 : 0 }
}

/// A control's look in one moment, every property settled.
public struct StateLook: Equatable, Sendable {
  public var white: Float = 0, shade: Float = 0, edge: Float = 0
  public var ink: Float = 1
  public var tint: Float = 0
  public var size: Float = 1
  public var opacity: Float = 1

  public init(white: Float = 0, shade: Float = 0, edge: Float = 0, ink: Float = 1, tint: Float = 0, size: Float = 1,
              opacity: Float = 1) {
    self.white = white
    self.shade = shade
    self.edge = edge
    self.ink = ink
    self.tint = tint
    self.size = size
    self.opacity = opacity
  }

  /// Puts one back to what changes nothing.
  mutating func reset(_ property: StateProperty) {
    switch property {
    case .white: white = 0
    case .shade: shade = 0
    case .edge: edge = 0
    case .ink: ink = 1
    case .tint: tint = 0
    case .size: size = 1
    case .opacity: opacity = 1
    }
  }
}

/// What a state sets something to: a number of the control's own, or a shared token it then follows until it's given one.
public enum StateValue: ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral, Sendable {
  case number(Double)
  case token(Token)
  /// As solid as the colour is.
  case role(ColorRole)

  public init(floatLiteral value: Double) { self = .number(value) }
  public init(integerLiteral value: Int) { self = .number(Double(value)) }

  var value: Double {
    switch self {
    case .number(let number): number
    case .token(let token): token.value
    case .role(let role): Double(role.alpha)
    }
  }
}

/// How one kind of control looks in each of its states: what it is at rest, and only what a state
/// changes. A state that sets nothing for a property leaves it as the ones before it had it, so tuning
/// Rest carries through. Which state wins is `PartState.value`'s to say.
public final class StateStyle: Sendable {
  /// Where a control's ink at rest comes from.
  public enum RestInk: Sendable {
    /// A named colour's.
    case role(ColorRole)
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
  public let onName: String
  public let properties: [StateProperty]
  public let restInk: RestInk?
  /// Its values at rest that are tuned here. A picked ink isn't one, and neither is full size.
  private let rests: [StateProperty: Token]
  private let overrides: [PartPhase: [StateProperty: Token]]
  /// What a state follows where its own value isn't set.
  private let shared: [PartPhase: [StateProperty: StateValue]]

  /// - Parameters:
  ///   - properties: The ones it can change. Each is a slider in a tuning panel, and a value it saves.
  ///   - tunesRest: False where something else draws it at rest.
  ///   - values: What each state sets. One it leaves out follows Rest.
  public init(_ id: String, _ name: String, ink: RestInk? = nil, _ properties: [StateProperty], on onName: String = "On",
       phases: [PartPhase] = [.hover, .pressed, .focused], tunesRest: Bool = true, _ values: [PartPhase: [StateProperty: StateValue]]) {
    self.id = id
    self.name = name
    self.phases = phases
    self.onName = onName
    self.properties = properties
    restInk = ink
    var rests: [StateProperty: Token] = [:], overrides: [PartPhase: [StateProperty: Token]] = [:]
    var shared: [PartPhase: [StateProperty: StateValue]] = [:]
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
        var own = Token.unset
        switch values[phase]?[property] {
        case .number(let number): own = number
        case let value?: shared[phase, default: [:]][property] = value
        case nil: break
        }
        overrides[phase, default: [:]][property] = token(property, phase, own, isOverride: true)
      }
    }
    self.rests = rests
    self.overrides = overrides
    self.shared = shared
  }

  private init(_ style: StateStyle, ink: RestInk) {
    (id, name, phases, onName, properties, restInk) = (style.id, style.name, style.phases, style.onName, style.properties, ink)
    (rests, overrides, shared) = (style.rests, style.overrides, style.shared)
  }

  /// The same style on something with another ink at rest: an icon where the style is a word's. It has the same values, tuned
  /// and held in one place.
  public func with(ink: RestInk) -> StateStyle { StateStyle(self, ink: ink) }

  /// The token a state's value is tuned with; nil for one that isn't tuned here.
  public func token(_ property: StateProperty, _ phase: PartPhase) -> Token? {
    phase == .rest ? rests[property] : overrides[phase]?[property]
  }

  /// Every value it saves.
  public var tokens: [Token] {
    ([.rest] + phases).flatMap { phase in properties.compactMap { token($0, phase) } }
  }

  /// Which of its states and properties a token is.
  public func place(of name: String) -> (phase: PartPhase, property: StateProperty)? {
    for phase in [.rest] + phases {
      for property in properties where token(property, phase)?.name == name { return (phase, property) }
    }
    return nil
  }

  /// "Buttons · Hover · Shade", in the finder and the list of changes.
  public func title(of token: Token) -> String {
    [name, place(of: token.name).map { label($0.phase) }, token.label].compactMap { $0 }.joined(separator: " · ")
  }

  /// What the panel and the list of changes call a state of it.
  public func label(_ phase: PartPhase) -> String {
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
  public func rest(_ property: StateProperty) -> Double {
    if property == .ink, case .role(let role) = restInk { return Double(role.alpha) }
    return rests[property]?.value ?? property.plain
  }

  /// What a state sets a property to, or nil where it leaves it alone.
  public func override(_ property: StateProperty, _ phase: PartPhase) -> Double? {
    guard let value = overrides[phase]?[property]?.value, value != Token.unset else { return shared[phase]?[property]?.value }
    return value
  }

  /// A property held in one state, and the state that set it: a press comes on top of hovering.
  public func settled(_ property: StateProperty, in phase: PartPhase) -> (value: Double, from: PartPhase) {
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
