import ZeroKitUI

/// The looks a part can have, in the order they apply. `PartState.value` layers them.
public enum PartPhase: String, CaseIterable, Hashable, Sendable {
  case rest
  /// Chosen, or open: the current section, a ticked box, a button whose menu is open.
  case on
  case hover, pressed, focused, disabled
}

/// What a part is doing, to draw it by: facts, never a look.
///
/// `hover`, `press` and `focus` are 0 to 1, eased. `value(rest:_:)` turns them into any number a drawing
/// needs, by one set of rules, so no control works out its own.
public struct PartState: Equatable, Sendable {
  public var hover: Float
  public var press: Float
  /// Focused by something other than the pointer.
  public var focus: Float
  public var isOn: Bool
  public var isDisabled: Bool
  public var isBusy: Bool
  public var isInvalid: Bool

  public init(hover: Float = 0, press: Float = 0, focus: Float = 0, isOn: Bool = false, isDisabled: Bool = false,
              isBusy: Bool = false, isInvalid: Bool = false) {
    self.hover = hover
    self.press = press
    self.focus = focus
    self.isOn = isOn
    self.isDisabled = isDisabled
    self.isBusy = isBusy
    self.isInvalid = isInvalid
  }

  public static let rest = PartState()

  /// A number that depends on the state. `phase` gives what a phase changes it to, or nil for a phase
  /// that leaves it alone.
  ///
  /// Being on changes where it starts. Hover, then press, then focus move it from there by how far each
  /// has come. Disabled wins over all three: a control that takes no input doesn't answer to it.
  public func value(rest: Float, _ phase: (PartPhase) -> Float?) -> Float {
    var value = isOn ? phase(.on) ?? rest : rest
    if isDisabled { return phase(.disabled) ?? value }
    if hover > 0, let to = phase(.hover) { value += (to - value) * hover }
    if press > 0, let to = phase(.pressed) { value += (to - value) * press }
    if focus > 0, let to = phase(.focused) { value += (to - value) * focus }
    return value
  }
}

/// One of a part's eased values on its way, for a page that brings its own motion.
public protocol PartAnimation {
  var value: Double { get }
  /// Sets off for `target` from wherever it is.
  mutating func animate(to target: Double)
  mutating func snap(to target: Double)
  /// Returns whether it still moves. The first call after `animate` is the frame it sets off on, and
  /// should leave it where it was.
  mutating func advance(by seconds: Double) -> Bool
}

/// The default: fast at first, then settling, over a set time.
struct Glide: PartAnimation {
  private(set) var value: Double
  let duration: Double
  private var from: Double
  private var to: Double
  /// Nil at rest; negative until the frame it sets off on.
  private var elapsed: Double?

  init(_ value: Double, duration: Double) {
    self.value = value
    self.duration = duration
    from = value
    to = value
  }

  mutating func animate(to target: Double) {
    guard duration > 0 else { return snap(to: target) }
    from = value
    to = target
    elapsed = -1
  }

  mutating func snap(to target: Double) {
    value = target
    to = target
    elapsed = nil
  }

  mutating func advance(by seconds: Double) -> Bool {
    guard let elapsed else { return false }
    let now = elapsed < 0 ? 0 : elapsed + seconds
    guard now < duration else {
      snap(to: to)
      return false
    }
    self.elapsed = now
    let left = 1 - now / duration
    value = to - (to - from) * left * left * left
    return true
  }
}

extension PartVisuals {
  /// `isHovered`, `isPressed` and `showsFocus` eased, with what the part's semantics say of it.
  public var state: PartState { renderer.state(of: ref, semantics) }
}

extension ZeroKitRenderer {
  /// The part's eased values, those of them that anything reads.
  struct Amounts {
    struct Value {
      var target: Double
      var animation: any PartAnimation
    }
    var values: [PartAmount: Value] = [:]
    var lastRead = 0
  }

  // MARK: Reading

  /// A part's state before it is rendered, for a drawing that needs it early, like glass that several
  /// buttons share. It's the last frame's part it speaks for; one that has yet to render is at rest.
  ///
  /// `isOn` and `isDisabled` are the page's to say when it knows them. Left out, they come from the
  /// part's semantics.
  public func state(of ref: PartRef, isOn: Bool? = nil, isDisabled: Bool? = nil) -> PartState {
    if let isOn, let isDisabled { return state(of: ref, isOn: isOn, isDisabled: isDisabled, Semantics()) }
    let semantics = runtime.part(ref)?.semantics ?? Semantics()
    return state(of: ref, isOn: isOn ?? semantics.isOn, isDisabled: isDisabled ?? semantics.isDisabled, semantics)
  }

  func state(of ref: PartRef, _ semantics: Semantics) -> PartState {
    state(of: ref, isOn: semantics.isOn, isDisabled: semantics.isDisabled, semantics)
  }

  private func state(of ref: PartRef, isOn: Bool, isDisabled: Bool, _ semantics: Semantics) -> PartState {
    let phase = held[ref]
    return PartState(
      hover: amount(.hover, of: ref), press: amount(.press, of: ref), focus: amount(.focus, of: ref),
      isOn: phase.map { $0 == .on } ?? isOn, isDisabled: phase.map { $0 == .disabled } ?? isDisabled,
      isBusy: semantics.isBusy, isInvalid: semantics.isInvalid)
  }

  /// One asked for the first time is already where the part's state has it.
  func amount(_ amount: PartAmount, of ref: PartRef) -> Float {
    // Found once: every part drawn asks for all three, every frame.
    if let index = amounts.index(forKey: ref) {
      if amounts.values[index].lastRead != frame {
        amounts.values[index].lastRead = frame
        readCount += 1
      }
      if let value = amounts.values[index].values[amount] { return Float(min(1, max(0, value.animation.value))) }
    } else {
      amounts[ref] = Amounts(lastRead: frame)
      readCount += 1
    }
    let target = target(amount, of: ref)
    amounts[ref]?.values[amount] = Amounts.Value(
      target: target, animation: animation?(amount, target) ?? Glide(target, duration: motion[amount]))
    if target > 0 { restless.insert(ref) }
    return Float(target)
  }

  // MARK: Holding

  /// Keeps a part looking as it does in `phase`, whatever the pointer and keyboard do, or lets go of it
  /// (nil). For showing a state in a playground or a snapshot: the part still takes input.
  public func hold(_ phase: PartPhase?, on ref: PartRef) {
    guard held[ref] != phase else { return }
    held[ref] = phase
    restless.insert(ref)
    runtime.invalidate()
  }

  // MARK: Following the runtime

  struct Facts {
    var isHovered = false, isPressed = false, isFocused = false, showsFocus = false
  }

  func facts(of ref: PartRef) -> Facts {
    if let phase = held[ref] {
      return Facts(isHovered: phase == .hover || phase == .pressed, isPressed: phase == .pressed,
                   isFocused: phase == .focused, showsFocus: phase == .focused)
    }
    let isHovered = runtime.hovered.contains(ref), isFocused = runtime.focused == ref
    return Facts(isHovered: isHovered, isPressed: runtime.captured == ref || (runtime.pressed == ref && isHovered),
                 isFocused: isFocused, showsFocus: isFocused && runtime.showsFocus)
  }

  private func target(_ amount: PartAmount, of ref: PartRef) -> Double {
    let facts = facts(of: ref)
    return switch amount {
    case .hover: facts.isHovered ? 1 : 0
    case .press: facts.isPressed ? 1 : 0
    case .focus: facts.showsFocus ? 1 : 0
    }
  }

  /// The parts whose values may have to move: those that are lit or moving, and those the pointer or
  /// keyboard is on now.
  private var candidates: Set<PartRef> {
    var refs = restless
    refs.formUnion(runtime.hovered)
    for case let ref? in [runtime.pressed, runtime.captured, runtime.focused] { refs.insert(ref) }
    return refs
  }

  /// Sets values off for where the parts' states now have them, and moves them on. It runs with the
  /// clock and not as they're drawn, so a headless driver that steps without drawing gets there too.
  /// Returns whether any still moves.
  func advanceAmounts(by seconds: Double) -> Bool {
    var isMoving = false
    for ref in candidates {
      guard var amounts = amounts[ref] else {
        restless.remove(ref)
        continue
      }
      let seconds = seconds * (pace?(ref) ?? 1)
      var isRestless = false
      for (amount, var value) in amounts.values {
        let target = target(amount, of: ref)
        if target != value.target {
          value.target = target
          if runtime.reducesMotion { value.animation.snap(to: target) } else { value.animation.animate(to: target) }
        }
        let moves = value.animation.advance(by: seconds)
        isMoving = moves || isMoving
        isRestless = isRestless || moves || target > 0
        amounts.values[amount] = value
      }
      self.amounts[ref] = amounts
      if isRestless { restless.insert(ref) } else { restless.remove(ref) }
    }
    return isMoving
  }

  /// Forgets the values the frame didn't read, and asks for another frame if rendering it changed a
  /// state one of the rest follows.
  func settleAmounts() {
    if readCount < amounts.count {
      amounts = amounts.filter { $0.value.lastRead == frame }
    }
    readCount = 0
    frame += 1
    let isStale = candidates.contains { ref in
      amounts[ref]?.values.contains { $0.value.target != target($0.key, of: ref) } ?? false
    }
    if isStale { runtime.invalidate() }
  }
}

extension Semantics {
  /// Chosen, ticked, pressed in or open.
  var isOn: Bool { isSelected == true || isPressed == true || isExpanded == true || checked == .on || checked == .mixed }
}
