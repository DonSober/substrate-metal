import ZeroKitCore

/// One thing a `Style` sets, so that a panel or a file can go through them all.
public enum StyleProperty: String, CaseIterable, Sendable {
  case fill, border, borderWidth, radius, ink, opacity, scale
  case gap, align, leading, trailing, top, bottom, width, height, minWidth, maxWidth, minHeight, maxHeight, fills
  case text, shadows, clips, hasRing, ringIsInside, isHouse

  /// Whether each state can have its own. The rest are the same in all of them.
  public var isLook: Bool {
    switch self {
    case .fill, .border, .borderWidth, .radius, .ink, .opacity, .scale: true
    default: false
    }
  }

  /// Whether it can be left out: a width that's as wide as what's in it.
  public var isOptional: Bool {
    switch slot {
    case .paint, .look, .lookSize, .maybeSize, .maybeFlag, .text: true
    case .size, .flag, .align, .shadows: false
    }
  }

  enum Slot {
    case paint(WritableKeyPath<Style.Look, Paint?>), look(WritableKeyPath<Style.Look, Float?>), lookSize(WritableKeyPath<Style.Look, Size?>)
    case size(WritableKeyPath<Style.Draft, Size>), maybeSize(WritableKeyPath<Style.Draft, Size?>)
    case flag(WritableKeyPath<Style.Draft, Bool>), maybeFlag(WritableKeyPath<Style.Draft, Bool?>)
    case align, text, shadows
  }

  var slot: Slot {
    switch self {
    case .fill: .paint(\.fill)
    case .border: .paint(\.border)
    case .ink: .paint(\.ink)
    case .borderWidth: .look(\.borderWidth)
    case .opacity: .look(\.opacity)
    case .scale: .look(\.scale)
    case .radius: .lookSize(\.radius)
    case .gap: .size(\.gap)
    case .leading: .size(\.leading)
    case .trailing: .size(\.trailing)
    case .top: .size(\.top)
    case .bottom: .size(\.bottom)
    case .width: .maybeSize(\.width)
    case .height: .maybeSize(\.height)
    case .minWidth: .maybeSize(\.minWidth)
    case .maxWidth: .maybeSize(\.maxWidth)
    case .minHeight: .maybeSize(\.minHeight)
    case .maxHeight: .maybeSize(\.maxHeight)
    case .fills: .flag(\.fills)
    case .clips: .flag(\.clips)
    case .ringIsInside: .flag(\.ringIsInside)
    case .isHouse: .flag(\.isHouse)
    case .hasRing: .maybeFlag(\.hasRing)
    case .align: .align
    case .text: .text
    case .shadows: .shadows
    }
  }
}

/// What a property is set to. A `Size`, `Paint` or `Lettering` says by its `source` or `token` whether it's a token or a value of its own.
public enum StyleValue: Sendable {
  case size(Size), paint(Paint), number(Float), flag(Bool), align(Style.Alignment), text(Lettering), shadows([Surface.Shadow])
  /// Left out, where the style as written sets it.
  case unset
}

extension Style.States: Hashable {
  /// Each state and its name, in the order they're laid over each other.
  public static let named: [(name: String, state: Style.States)] = [
    ("on", .on), ("hover", .hover), ("pressed", .pressed), ("focused", .focused), ("invalid", .invalid), ("disabled", .disabled), ("away", .away),
  ]

  /// "hover", or "on+hover" for both at once. Empty at rest.
  public var name: String { Self.named.filter { contains($0.state) }.map(\.name).joined(separator: "+") }

  public init?(name: String) {
    var states: Style.States = []
    for part in name.split(separator: "+") {
      guard let found = Self.named.first(where: { $0.name == part }) else { return nil }
      states.insert(found.state)
    }
    self = states
  }
}

extension Style {
  /// The states it looks different in, in the order they're laid over each other.
  @MainActor public var states: [States] { draft.rules.map(\.states) }
  /// The states it takes from a `StateStyle`, whose values are tokens of their own.
  @MainActor public var tunedStates: StateStyle? { draft.tuned }

  /// What it sets a property to, at rest or in a state. Nil: nothing.
  @MainActor public func value(_ property: StyleProperty, in states: States = []) -> StyleValue? { draft.value(property, in: states) }
}

extension Style.Draft {
  func value(_ property: StyleProperty, in states: Style.States = []) -> StyleValue? {
    guard states.isEmpty || property.isLook else { return nil }
    guard let look = states.isEmpty ? look : rules.first(where: { $0.states == states })?.look else { return nil }
    switch property.slot {
    case .paint(let path): return look[keyPath: path].map { .paint($0) }
    case .look(let path): return look[keyPath: path].map { .number($0) }
    case .lookSize(let path): return look[keyPath: path].map { .size($0) }
    case .size(let path): return .size(self[keyPath: path])
    case .maybeSize(let path): return self[keyPath: path].map { .size($0) }
    case .flag(let path): return .flag(self[keyPath: path])
    case .maybeFlag(let path): return self[keyPath: path].map { .flag($0) }
    case .align: return .align(align)
    case .text: return text.map { .text($0) }
    case .shadows: return .shadows(shadows)
    }
  }

  /// False, with nothing changed, if the property doesn't take a value like that.
  @discardableResult mutating func set(_ property: StyleProperty, to value: StyleValue, in states: Style.States = []) -> Bool {
    guard states.isEmpty || property.isLook else { return false }
    func look(_ change: (inout Style.Look) -> Void, _ draft: inout Style.Draft) {
      if states.isEmpty { change(&draft.look) } else { draft.when(states, change) }
    }
    switch (property.slot, value) {
    case (.paint(let path), .paint(let paint)): look({ $0[keyPath: path] = paint }, &self)
    case (.paint(let path), .unset): look({ $0[keyPath: path] = nil }, &self)
    case (.look(let path), .number(let number)): look({ $0[keyPath: path] = number }, &self)
    case (.look(let path), .unset): look({ $0[keyPath: path] = nil }, &self)
    case (.lookSize(let path), .size(let size)): look({ $0[keyPath: path] = size }, &self)
    case (.lookSize(let path), .unset): look({ $0[keyPath: path] = nil }, &self)
    case (.size(let path), .size(let size)): self[keyPath: path] = size
    case (.maybeSize(let path), .size(let size)): self[keyPath: path] = size
    case (.maybeSize(let path), .unset): self[keyPath: path] = nil
    case (.flag(let path), .flag(let flag)): self[keyPath: path] = flag
    case (.maybeFlag(let path), .flag(let flag)): self[keyPath: path] = flag
    case (.maybeFlag(let path), .unset): self[keyPath: path] = nil
    case (.align, .align(let to)): align = to
    case (.text, .text(let to)): text = to
    case (.text, .unset): text = nil
    case (.shadows, .shadows(let to)): shadows = to
    default: return false
    }
    return true
  }
}
