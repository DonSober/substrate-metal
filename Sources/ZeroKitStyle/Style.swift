import CoreGraphics
import ZeroKitCore
import ZeroKitUIAdapter

/// What an element looks like, how it's laid out, and what each state changes. Name it once and use it anywhere:
///
///     extension Style {
///       static let chip = Style("chip") {
///         $0.padding(x: 10, y: 6)
///         $0.fill = .surface
///         $0.border = .border
///         $0.radius = .round
///         $0.hover { $0.fill = .subtle }
///         $0.on { $0.fill = .accent; $0.ink = .white }
///         $0.pressed { $0.scale = 0.96 }
///       }
///       static let bigChip = chip.with("bigChip") { $0.padding(x: 16, y: 10) }
///     }
///
/// A state sets only what it changes, and eases in and out by how far the state has come. It's data, made once: at rest
/// a style costs what its shapes do. Nothing looks a style up or passes it down, except that text takes the `ink` and
/// `text` of what it's in.
///
/// `StyleLibrary` can change one that has a name while the app runs. See there.
public struct Style: Sendable {
  /// What can be drawn differently in each state. Nil: as it was.
  public struct Look: Sendable {
    public var fill: Paint?
    public var border: Paint?
    public var borderWidth: Float?
    public var radius: Size?
    /// Of the text and icons in it.
    public var ink: Paint?
    public var opacity: Float?
    /// The size it and all in it is drawn, about its middle. Its place in the layout stays.
    public var scale: Float?

    public init() {}
  }

  /// A state, or several at once.
  public struct States: OptionSet, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let on = States(rawValue: 1), hover = States(rawValue: 2), pressed = States(rawValue: 4)
    public static let focused = States(rawValue: 8), invalid = States(rawValue: 16), disabled = States(rawValue: 32)
    /// Not here yet, or on its way out: how something that opens fades in, and out again.
    public static let away = States(rawValue: 64)
  }

  struct Rule: Sendable {
    var states: States
    var look: Look
  }

  /// A style being made.
  @dynamicMemberLookup public struct Draft: Sendable {
    /// Its look at rest. Its members can be set right on the draft.
    public var look = Look()
    var rules: [Rule] = []

    public var shadows: [Surface.Shadow] = []
    /// Drawn as glass, in place of its fill.
    public var glass: GlassStyle?
    /// Draws what it lies on yourself, given its corners, in place of its fill, border and shadows.
    public var background: (@MainActor @Sendable (RenderContext, CGRect, _ radius: CGFloat) -> Void)?
    /// Drawn on whatever the app draws things that float on. The kit's is `Theme.house`.
    public var isHouse = false
    var tuned: StateStyle?
    var untuned: [StateProperty] = []
    /// What the wash of its tuned states is made of.
    public var wash: @Sendable (RenderContext) -> Surface.WashColors = { Tray.Kind.plain.wash($0) }
    /// Whether it shows the keyboard's focus ring. Nil: if it's a part.
    public var hasRing: Bool?
    /// Draws the ring inside its edge, for rows and segments that touch: the next one would lie over a ring outside.
    public var ringIsInside = false
    /// What's in it stops at its edges.
    public var clips = false
    /// The text in it, unless that says otherwise.
    public var text: Lettering?

    public var gap: Size = 0
    public var align = Alignment.center
    public var leading: Size = 0, trailing: Size = 0, top: Size = 0, bottom: Size = 0
    /// Nil: as big as what's in it.
    public var width: Size?, height: Size?
    public var minWidth: Size?, maxWidth: Size?, minHeight: Size?, maxHeight: Size?
    /// Takes a share of the room its row has left, or all its column's width.
    public var fills = false

    public subscript<Value>(dynamicMember path: WritableKeyPath<Look, Value>) -> Value {
      get { look[keyPath: path] }
      set { look[keyPath: path] = newValue }
    }

    public mutating func padding(_ all: Size) { padding(x: all, y: all) }
    public mutating func padding(x: Size, y: Size) { (leading, trailing, top, bottom) = (x, x, y, y) }

    /// Lays a look for each state over this one that's tuned and saved with an app's tokens: all of it, or some.
    public mutating func tune(_ states: StateStyle, only: Set<StateProperty> = Set(StateProperty.allCases), except: Set<StateProperty> = []) {
      tuned = states
      untuned = StateProperty.allCases.filter { !only.contains($0) || except.contains($0) }
    }

    public mutating func on(_ change: (inout Look) -> Void) { when(.on, change) }
    public mutating func hover(_ change: (inout Look) -> Void) { when(.hover, change) }
    public mutating func pressed(_ change: (inout Look) -> Void) { when(.pressed, change) }
    public mutating func focused(_ change: (inout Look) -> Void) { when(.focused, change) }
    public mutating func invalid(_ change: (inout Look) -> Void) { when(.invalid, change) }
    public mutating func disabled(_ change: (inout Look) -> Void) { when(.disabled, change) }
    public mutating func away(_ change: (inout Look) -> Void) { when(.away, change) }

    /// What a state changes, or several at once: `$0.when([.on, .hover]) { … }`. Those of one state go in the order
    /// on, hover, pressed, focused, invalid, disabled, away, and those of several come after.
    public mutating func when(_ states: States, _ change: (inout Look) -> Void) {
      if let found = rules.firstIndex(where: { $0.states == states }) { return change(&rules[found].look) }
      var rule = Rule(states: states, look: Look())
      change(&rule.look)
      let rank = Self.rank(states)
      rules.insert(rule, at: rules.firstIndex { Self.rank($0.states) > rank } ?? rules.count)
    }

    private static func rank(_ states: States) -> Int { states.rawValue.nonzeroBitCount * 256 + Int(states.rawValue) }
  }

  public enum Alignment: CaseIterable, Sendable { case start, center, end }

  /// Shared, so handing a style about costs nothing.
  private final class Values: Sendable {
    let name: String?, base: Style?
    let make: @Sendable (inout Draft) -> Void
    /// What it came to when the library was last at `revision`.
    @MainActor var draft = Draft()
    @MainActor var revision = -1

    init(_ name: String?, _ base: Style?, _ make: @escaping @Sendable (inout Draft) -> Void) { (self.name, self.base, self.make) = (name, base, make) }

    @MainActor func settle() {
      draft = base?.draft ?? Draft()
      make(&draft)
      if let name { StyleLibrary.shared.apply(name, to: &draft) }
      revision = StyleLibrary.revision
    }
  }
  private let values: Values
  /// Made when it's first read, and again once a style has been changed.
  @MainActor private var now: Values {
    if values.revision != StyleLibrary.revision { values.settle() }
    return values
  }

  /// What it's made of now. Read what you need from it: a whole copy costs more than drawing one.
  @MainActor public var draft: Draft { _read { yield now.draft } }
  /// What its code sets a property to, whatever the library has changed in it. What it's made from counts as it is now.
  @MainActor public func written(_ property: StyleProperty, in states: States = []) -> StyleValue? {
    var draft = values.base?.draft ?? Draft()
    values.make(&draft)
    return draft.value(property, in: states)
  }

  /// Its file and the name it was given: `DesignLook.card`. Nil: it was given none, so nothing can change it by name.
  public var name: String? { values.name }
  /// The style it was made from, `with` a change. It follows that one.
  public var base: Style? { values.base }

  /// Name one after what it's declared as. `file` and `line` are filled in where it's written.
  public init(_ name: String? = nil, file: String = #fileID, line: Int = #line, _ make: @escaping @Sendable (inout Draft) -> Void = { _ in }) {
    self.init(nil, name, file, line, make)
  }

  private init(_ base: Style?, _ name: String?, _ file: String, _ line: Int, _ make: @escaping @Sendable (inout Draft) -> Void) {
    let name = name.flatMap { StyleLibrary.claim($0, file, line) }
    values = Values(name, base, make)
    if let name { StyleLibrary.add(self, name) }
  }

  /// The same, but for what `change` sets.
  public func with(_ name: String? = nil, file: String = #fileID, line: Int = #line, _ change: @escaping @Sendable (inout Draft) -> Void) -> Style {
    Style(self, name, file, line, change)
  }

  /// Nothing to see, and no room of its own.
  public static let none = Style()

  // MARK: Layout

  /// Its layout as it is now, in plain numbers. Reading a `draft` from another module copies all of it, which costs more
  /// than drawing an element, so whoever lays one out asks for this, once.
  public struct Layout: Sendable {
    public let gap: CGFloat, align: Alignment
    public let leading: CGFloat, trailing: CGFloat, top: CGFloat, bottom: CGFloat
    public let width: CGFloat?, height: CGFloat?
    /// Nil: no limit is set.
    public let limits: (minWidth: CGFloat?, maxWidth: CGFloat?, minHeight: CGFloat?, maxHeight: CGFloat?)?
    public let fills: Bool, clips: Bool, isHouse: Bool, hasRing: Bool?, ringIsInside: Bool
    /// What's in it has to be `raised`, to lie over what it's drawn on.
    public let raises: Bool
    public let text: TextStyle?
  }

  @MainActor public var layout: Layout {
    let values = now
    let isLimited = values.draft.minWidth != nil || values.draft.maxWidth != nil || values.draft.minHeight != nil || values.draft.maxHeight != nil
    return Layout(
      gap: values.draft.gap.cg, align: values.draft.align,
      leading: values.draft.leading.cg, trailing: values.draft.trailing.cg, top: values.draft.top.cg, bottom: values.draft.bottom.cg,
      width: values.draft.width?.cg, height: values.draft.height?.cg,
      limits: isLimited ? (values.draft.minWidth?.cg, values.draft.maxWidth?.cg, values.draft.minHeight?.cg, values.draft.maxHeight?.cg) : nil,
      fills: values.draft.fills, clips: values.draft.clips, isHouse: values.draft.isHouse, hasRing: values.draft.hasRing, ringIsInside: values.draft.ringIsInside,
      raises: values.draft.glass != nil || values.draft.background != nil || values.draft.isHouse, text: values.draft.text?.value)
  }

  // MARK: Drawing

  /// A look with everything settled: what to draw this frame.
  public struct Settled: Sendable {
    public var fill = SIMD4<Float>.zero, border = SIMD4<Float>.zero
    public var borderWidth: Float = 1
    public var radius: CGFloat = 0
    /// Nil: that of what it's in.
    public var ink: SIMD4<Float>?
    public var opacity: Float = 1, scale: Float = 1
    /// From its tuned states.
    public var wash: StateLook?
  }

  /// How it looks now. `on`: how far it has come to being on. `presence`: how far it's here. `ink`: that of what it's in.
  @MainActor public func settled(_ ctx: RenderContext, _ state: PartState, on: Float = 0, presence: Float = 1, ink: SIMD4<Float>) -> Settled {
    var now = Settled()
    func move(_ look: Look, _ amount: Float) {
      func toward(_ from: SIMD4<Float>, _ paint: Paint) -> SIMD4<Float> {
        let to = paint.color(ctx)
        if amount >= 1 { return to }
        // From nothing it takes the other's colour, or it would pass through black.
        let start = from.w == 0 ? SIMD4(to.x, to.y, to.z, 0) : from, end = to.w == 0 ? SIMD4(start.x, start.y, start.z, 0) : to
        return start + (end - start) * amount
      }
      if let paint = look.fill { now.fill = toward(now.fill, paint) }
      if let paint = look.border { now.border = toward(now.border, paint) }
      if let paint = look.ink { now.ink = toward(now.ink ?? ink, paint) }
      if let to = look.borderWidth { now.borderWidth += (to - now.borderWidth) * amount }
      if let to = look.radius?.cg { now.radius = amount >= 1 ? to : now.radius + (min(to, 1000) - min(now.radius, 1000)) * CGFloat(amount) }
      if let to = look.opacity { now.opacity += (to - now.opacity) * amount }
      if let to = look.scale { now.scale += (to - now.scale) * amount }
    }
    let values = self.now
    move(values.draft.look, 1)
    for rule in values.draft.rules {
      let amount = Self.amount(rule.states, state, on, presence)
      if amount > 0 { move(rule.look, amount) }
    }
    if let tuned = values.draft.tuned {
      var look = tuned.look(state)
      for property in values.draft.untuned { look.reset(property) }
      now.wash = look
      now.opacity *= look.opacity
    }
    return now
  }

  private static func amount(_ states: States, _ state: PartState, _ on: Float, _ presence: Float) -> Float {
    var amount: Float = 1
    if states.contains(.on) { amount *= on }
    if states.contains(.away) { amount *= 1 - presence }
    if states.contains(.disabled) { amount *= state.isDisabled ? 1 : 0 }
    if states.contains(.invalid) { amount *= state.isInvalid ? 1 : 0 }
    guard !states.isDisjoint(with: [.hover, .pressed, .focused]) else { return amount }
    // What takes no input doesn't answer to it.
    if state.isDisabled { return 0 }
    if states.contains(.hover) { amount *= state.hover }
    if states.contains(.pressed) { amount *= state.press }
    if states.contains(.focused) { amount *= state.focus }
    return amount
  }

  /// Draws what an element lies on: its shadows, fill, border and wash. Its opacity and scale are for whoever draws the
  /// element, since what's in it takes them too.
  @MainActor public func drawSurface(_ ctx: RenderContext, _ frame: CGRect, _ now: Settled) {
    let values = self.now
    let radius = min(now.radius, min(frame.width, frame.height) / 2)
    if let background = values.draft.background {
      background(ctx, frame, radius)
    } else if let glass = values.draft.glass {
      Surface.glass(ctx, frame, radius: radius, style: glass)
    } else {
      for shadow in values.draft.shadows {
        ctx.addSoftShadow(frame, radiusPt: Float(radius), sigmaPt: shadow.sigma, offsetYPt: shadow.y, offsetXPt: shadow.x, color: shadow.color,
                          clipsToShape: true)
      }
      if now.fill.w > 0 || now.border.w > 0 && now.borderWidth > 0 {
        ctx.addRect(frame, radiusPt: Float(radius), fill: now.fill, border: now.border, borderWidthPt: now.border.w > 0 ? now.borderWidth : 0)
      }
    }
    if let wash = now.wash {
      Surface.wash(ctx, frame, radius: radius, wash, values.draft.wash(ctx), layer: values.draft.glass == nil ? .baseChrome : .glassChrome)
    }
  }
}
