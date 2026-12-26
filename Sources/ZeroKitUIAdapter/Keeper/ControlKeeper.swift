import CoreGraphics
import ZeroKitCore
import ZeroKitUI

/// Keeps controls by id, so a page can ask for one each time it draws and hand over how it is now.
///
/// It's behaviour alone: press, drag, keys, focus and VoiceOver. It gives back the primitive, whose parts the
/// caller renders and draws in its own looks. Everything above is built on it: a tray's buttons (`ElementButtons`), the
/// ready-made `Kit`, and an app with a design of its own.
///
/// - A control is made the first time its id is asked for.
/// - Its value and its closures are always the newest given, whichever form of `Control` they came in.
/// - `sweep` lets go of those that weren't asked for. A page that never calls it, and sets no `room`, keeps them all.
@MainActor public final class ControlKeeper {
  public let ui: ZeroKitRenderer
  private var kept: [String: AnyKept] = [:]
  /// Goes up with each sweep: what was asked for since the last one has this number.
  private var round = 0

  /// How many controls it keeps before it makes room for a new one, by letting go of those that weren't asked for
  /// in the last frame. Set it where ids keep coming, like the rows of a list that scrolls: a page that draws only
  /// some of its controls each frame can't call `sweep()`. Nil, as it starts, keeps them all.
  ///
  /// A control let go of is made again when it's next asked for, without what it kept itself, like where it was
  /// scrolled to. Give one that has to keep that `staysKept`.
  public var room: Int? { didSet { roomLeft = room } }
  /// `room`, or twice what the last time left when that's more: a page that uses most of them isn't swept each frame.
  private var roomLeft: Int?

  public init(_ ui: ZeroKitRenderer) { self.ui = ui }

  /// The primitive kept under `id`, brought up to date. The typed methods below call this; call it yourself for
  /// a primitive that has none.
  ///
  /// - Parameters:
  ///   - shape: What `options` is made from, besides `input`. They're made again when it changes.
  ///   - input: Values and closures that change without a new shape. Reach them through the `Latest` that
  ///     `options` is given, never directly, or the control goes on using the first ones.
  ///   - staysKept: It survives a `sweep` that finds it unused, so it keeps its own state while off screen.
  public func keep<Options, State, Api, Slots, Shape: Equatable, Input>(
    _ id: String, _ primitive: @autoclosure () -> Primitive<Options, State, Api, Slots>, shape: Shape, input: Input,
    staysKept: Bool = false, options: (Latest<Input>) -> Options
  ) -> PrimitiveInstance<Options, State, Api, Slots> {
    typealias Entry = Kept<Options, State, Api, Slots, Shape, Input>
    if let found = kept[id] {
      if let entry = found as? Entry {
        entry.round = round
        entry.frame = ui.frame
        entry.staysKept = staysKept
        entry.latest.input = input
        if entry.shape != shape {
          entry.shape = shape
          entry.instance.setOptions(options(entry.latest))
        }
        return entry.instance
      }
      // The id now names another kind of control.
      found.destroy()
    }
    if let room, let roomLeft, kept.count >= roomLeft {
      sweep(unusedFor: 1)
      self.roomLeft = max(room, kept.count * 2)
    }
    let latest = Latest(input)
    let entry = Entry(primitive().make(id: id, host: ui.runtime, options: options(latest)), shape: shape, latest: latest)
    entry.round = round
    entry.frame = ui.frame
    entry.staysKept = staysKept
    kept[id] = entry
    return entry.instance
  }

  /// Lets go of every control that wasn't asked for since the last sweep. Call it once a frame, after drawing.
  public func sweep() {
    for (id, entry) in kept where entry.round != round && !entry.staysKept {
      entry.destroy()
      kept[id] = nil
    }
    round += 1
  }

  /// Lets go of every control that hasn't been asked for in this many frames. For a page that draws only some of them each
  /// frame, or for a list that scrolls and keeps bringing new ids: call it now and then.
  public func sweep(unusedFor frames: Int) {
    for (id, entry) in kept where entry.frame < ui.frame - frames && !entry.staysKept {
      entry.destroy()
      kept[id] = nil
    }
  }

  /// The control kept under `id`, if there is one of that kind. It doesn't count as asking for it.
  public func kept<Instance: AnyObject>(_ id: String, as kind: Instance.Type = Instance.self) -> Instance? { kept[id]?.made as? Instance }

  /// Lets go of one control.
  public func remove(_ id: String) {
    kept.removeValue(forKey: id)?.destroy()
  }

  /// How many it has.
  public var count: Int { kept.count }
}

/// The newest values and closures a control was given. Its primitive reads them through this.
@MainActor public final class Latest<Input> {
  public internal(set) var input: Input
  init(_ input: Input) { self.input = input }

  /// A control that always answers as the newest one in `input` does. `read` finds it there.
  public func control<Value: Equatable>(_ read: @escaping @MainActor (Input) -> Control<Value>) -> Control<Value> {
    let source = read(input)
    let change: @MainActor (Value, ChangeDetails) -> Void = { [self] in read(input).onChange?($0, $1) }
    let commit: @MainActor (Value, ChangeDetails) -> Void = { [self] in read(input).onCommit?($0, $1) }
    guard source.isControlled else { return Control(initial: source.initial, onChange: change, onCommit: commit) }
    return Control(get: { [self] in read(input).start }, set: change, onCommit: commit)
  }
}

@MainActor private class AnyKept {
  var round = 0
  /// The last frame that asked for it.
  var frame = 0
  var staysKept = false
  var made: AnyObject? { nil }
  func destroy() {}
}

@MainActor private final class Kept<Options, State: Equatable, Api, Slots, Shape: Equatable, Input>: AnyKept {
  let instance: PrimitiveInstance<Options, State, Api, Slots>
  var shape: Shape
  let latest: Latest<Input>

  init(_ instance: PrimitiveInstance<Options, State, Api, Slots>, shape: Shape, latest: Latest<Input>) {
    self.instance = instance
    self.shape = shape
    self.latest = latest
  }

  override var made: AnyObject? { instance }
  override func destroy() { instance.destroy() }
}

/// What most controls' options are made from.
private struct Shape: Equatable {
  var label: String?
  var isDisabled = false
  var isControlled = false
  var items: [NavigationItem] = []
  var axis: Axis?
}

// MARK: Controls

extension ControlKeeper {
  public typealias ButtonInstance = PrimitiveInstance<ButtonOptions, ButtonState, ButtonApi, ButtonSlots>
  public typealias CheckboxInstance = PrimitiveInstance<CheckboxOptions, CheckboxState, CheckboxApi, CheckboxSlots>
  public typealias SwitchInstance = PrimitiveInstance<SwitchOptions, SwitchState, SwitchApi, SwitchSlots>
  public typealias ToggleInstance = PrimitiveInstance<ToggleOptions, ToggleState, ToggleApi, ToggleSlots>
  public typealias SliderInstance = PrimitiveInstance<SliderOptions, SliderState, SliderApi, SliderSlots>
  public typealias CollapsibleInstance = PrimitiveInstance<CollapsibleOptions, CollapsibleState, CollapsibleApi, CollapsibleSlots>
  public typealias ScrollAreaInstance = PrimitiveInstance<ScrollAreaOptions, ScrollAreaState, ScrollAreaApi, ScrollAreaSlots>
  public typealias InputInstance = PrimitiveInstance<InputOptions, InputState, InputApi, InputSlots>
  public typealias OTPInputInstance = PrimitiveInstance<OTPInputOptions, OTPInputState, OTPInputApi, OTPInputSlots>
  public typealias TokenInputInstance = PrimitiveInstance<TokenInputOptions, TokenInputState, TokenInputApi, TokenInputSlots>
  public typealias FieldInstance = PrimitiveInstance<FieldOptions, FieldModel.State, FieldApi, FieldSlots>
  public typealias BadgeInstance = PrimitiveInstance<BadgeOptions, BadgeState, Void, BadgeSlots>

  private struct ButtonShape: Equatable {
    var label: String
    var isSelected: Bool?
    var isDisabled: Bool
    var waits: Bool
  }

  /// A button. `isSelected`: for one of a set, like a row of a list, whether it's the chosen one.
  public func button(_ id: String, label: String, isSelected: Bool? = nil, isDisabled: Bool = false, staysKept: Bool = false,
                     action: @escaping @MainActor () throws -> Void) -> ButtonInstance {
    keep(id, ZeroKitUI.button, shape: ButtonShape(label: label, isSelected: isSelected, isDisabled: isDisabled, waits: false),
         input: action, staysKept: staysKept) { latest in
      ButtonOptions(.run { _ in try latest.input() }) {
        $0.label = label
        $0.isSelected = isSelected
        $0.isDisabled = isDisabled
      }
    }
  }

  /// A button that's pending until its action returns.
  public func button(_ id: String, label: String, isDisabled: Bool = false, staysKept: Bool = false,
                     wait action: @escaping @MainActor () async throws -> Void) -> ButtonInstance {
    keep(id, ZeroKitUI.button, shape: ButtonShape(label: label, isDisabled: isDisabled, waits: true), input: action,
         staysKept: staysKept) { latest in
      ButtonOptions(.wait { _ in try await latest.input() }) {
        $0.label = label
        $0.isDisabled = isDisabled
      }
    }
  }

  public func checkbox(_ id: String, _ checked: Control<CheckedState>, label: String, isDisabled: Bool = false,
                       staysKept: Bool = false) -> CheckboxInstance {
    keep(id, ZeroKitUI.checkbox, shape: Shape(label: label, isDisabled: isDisabled, isControlled: checked.isControlled),
         input: checked, staysKept: staysKept) { latest in
      CheckboxOptions(latest.control { $0 }) {
        $0.label = label
        $0.isDisabled = isDisabled
      }
    }
  }

  public func switchControl(_ id: String, _ isOn: Control<Bool>, label: String?, isDisabled: Bool = false,
                            staysKept: Bool = false) -> SwitchInstance {
    keep(id, ZeroKitUI.switchControl, shape: Shape(label: label, isDisabled: isDisabled, isControlled: isOn.isControlled),
         input: isOn, staysKept: staysKept) { latest in
      SwitchOptions(latest.control { $0 }) {
        $0.label = label
        $0.isDisabled = isDisabled
      }
    }
  }

  /// A button that stays pressed.
  public func toggle(_ id: String, _ pressed: Control<CheckedState>, label: String, isDisabled: Bool = false,
                     staysKept: Bool = false) -> ToggleInstance {
    keep(id, ZeroKitUI.toggle, shape: Shape(label: label, isDisabled: isDisabled, isControlled: pressed.isControlled),
         input: pressed, staysKept: staysKept) { latest in
      ToggleOptions(latest.control { $0 }) {
        $0.label = label
        $0.isDisabled = isDisabled
      }
    }
  }

  private struct SliderShape: Equatable {
    var base: Shape
    var min: Double, max: Double, step: Double
  }

  /// A slider with one thumb. `step`: nil for one fine enough to feel smooth, a thousandth of the range.
  public func slider(_ id: String, _ value: Control<Double>, in range: ClosedRange<Double>, step: Double? = nil, label: String?,
                     isDisabled: Bool = false, staysKept: Bool = false) -> SliderInstance {
    let step = step.flatMap { $0 > 0 ? $0 : nil } ?? max((range.upperBound - range.lowerBound) / 1000, .leastNormalMagnitude)
    let shape = SliderShape(base: Shape(label: label, isDisabled: isDisabled, isControlled: value.isControlled),
                            min: range.lowerBound, max: range.upperBound, step: step)
    return keep(id, ZeroKitUI.slider, shape: shape, input: value, staysKept: staysKept) { latest in
      SliderOptions(latest.control { $0.list }, in: NumberRange(min: shape.min, max: shape.max, step: step)) {
        $0.label = label
        $0.isDisabled = isDisabled
      }
    }
  }

  /// One section that opens and closes.
  public func collapsible(_ id: String, _ isOpen: Control<Bool>, label: String? = nil, isDisabled: Bool = false,
                          staysKept: Bool = false) -> CollapsibleInstance {
    keep(id, ZeroKitUI.collapsible, shape: Shape(label: label, isDisabled: isDisabled, isControlled: isOpen.isControlled), input: isOpen,
         staysKept: staysKept) { latest in
      CollapsibleOptions(latest.control { $0 }) { $0.isDisabled = isDisabled; $0.label = label }
    }
  }

  public func scrollArea(_ id: String, label: String? = nil, staysKept: Bool = false) -> ScrollAreaInstance {
    keep(id, ZeroKitUI.scrollArea, shape: label, input: (), staysKept: staysKept) { _ in ScrollAreaOptions { $0.label = label } }
  }

  private struct InputShape: Equatable {
    var base: Shape
    var placeholder: String?
    var isSearch: Bool
    var field: ObjectIdentifier?
  }

  /// A text field's behaviour. Draw its `control` part with `ui.textEditor`.
  public func input(_ id: String, _ value: Control<String>, label: String?, placeholder: String? = nil, isSearch: Bool = false,
                    isDisabled: Bool = false, field: FieldModel? = nil, staysKept: Bool = false) -> InputInstance {
    let shape = InputShape(base: Shape(label: label, isDisabled: isDisabled, isControlled: value.isControlled), placeholder: placeholder,
                           isSearch: isSearch, field: field.map(ObjectIdentifier.init))
    return keep(id, ZeroKitUI.input, shape: shape, input: value, staysKept: staysKept) { latest in
      InputOptions(latest.control { $0 }) {
        $0.label = label
        $0.placeholder = placeholder
        $0.isSearch = isSearch
        $0.isDisabled = isDisabled
        $0.field = field
      }
    }
  }

  private struct OTPShape: Equatable {
    var base: Shape
    var length: Int
    var isReadOnly, isRequired: Bool
    var field: ObjectIdentifier?
  }

  /// A one-time code, one box for each character. Draw its `control` part with `ui.textEditor(_:frame:editing:)`.
  public func otpInput(_ id: String, _ options: OTPInputOptions, staysKept: Bool = false) -> OTPInputInstance {
    let shape = OTPShape(base: Shape(label: options.label, isDisabled: options.isDisabled, isControlled: options.value.isControlled),
                         length: options.length, isReadOnly: options.isReadOnly, isRequired: options.isRequired,
                         field: options.field.map(ObjectIdentifier.init))
    return keep(id, ZeroKitUI.otpInput, shape: shape, input: options, staysKept: staysKept) { latest in
      var made = options
      made.value = latest.control { $0.value }
      made.pattern = .matching { latest.input.pattern.fits(String($0)) }
      return made
    }
  }

  private struct TokenShape: Equatable {
    var base: Shape
    var placeholder: String?
    var isReadOnly, isRequired, submits, submitsOnCommandReturn, makesTokens, hasCodec: Bool
    var deletion: TokenDeletion
    var separators: Set<Character>
    var field: ObjectIdentifier?
  }

  /// Text with tokens in it, or a list of tags. Draw its `control` part with `ui.textEditor(_:frame:editing:)`.
  public func tokenInput(_ id: String, _ options: TokenInputOptions, staysKept: Bool = false) -> TokenInputInstance {
    let shape = TokenShape(
      base: Shape(label: options.label, isDisabled: options.isDisabled, isControlled: options.value.isControlled), placeholder: options.placeholder,
      isReadOnly: options.isReadOnly, isRequired: options.isRequired, submits: options.onSubmit != nil,
      submitsOnCommandReturn: options.submitsOnCommandReturn, makesTokens: options.makeToken != nil, hasCodec: options.codec != nil,
      deletion: options.deletion, separators: options.separators, field: options.field.map(ObjectIdentifier.init))
    return keep(id, ZeroKitUI.tokenInput, shape: shape, input: options, staysKept: staysKept) { latest in
      var made = options
      made.value = latest.control { $0.value }
      if options.onSubmit != nil { made.onSubmit = { latest.input.onSubmit?($0) } }
      if options.makeToken != nil { made.makeToken = { latest.input.makeToken?($0, $1) } }
      if options.codec != nil {
        made.codec = TokenCodec(write: { latest.input.codec?.write($0) ?? "" }, read: { latest.input.codec?.read($0) ?? TokenText($0) })
      }
      made.tokenDescription = { latest.input.tokenDescription($0) }
      made.removeLabel = { latest.input.removeLabel($0) }
      return made
    }
  }

  /// A field's name, help and error, round an `input` given its `api.model`.
  public func field(_ id: String, isDisabled: Bool = false, staysKept: Bool = false) -> FieldInstance {
    keep(id, ZeroKitUI.field, shape: isDisabled, input: (), staysKept: staysKept) { _ in
      FieldOptions(kept(id, as: FieldInstance.self)?.api.model ?? FieldModel(id)) { $0.isDisabled = isDisabled }
    }
  }

  public func badge(_ id: String, _ title: String, staysKept: Bool = false) -> BadgeInstance {
    keep(id, ZeroKitUI.badge, shape: title, input: (), staysKept: staysKept) { _ in BadgeOptions(title) }
  }

  // MARK: Groups

  /// One of a few, all visible.
  public func radioGroup(_ id: String, _ items: [NavigationItem], _ value: Control<String?>, label: String?, axis: Axis? = nil,
                         isDisabled: Bool = false, staysKept: Bool = false) -> RadioGroup.Instance {
    radios(id, RadioGroup.primitive, items, value, label: label, axis: axis, isDisabled: isDisabled, staysKept: staysKept)
  }

  /// The same as a compact row.
  public func segmented(_ id: String, _ items: [NavigationItem], _ value: Control<String?>, label: String?, isDisabled: Bool = false,
                        staysKept: Bool = false) -> RadioGroup.Instance {
    radios(id, SegmentedControl.primitive, items, value, label: label, axis: nil, isDisabled: isDisabled, staysKept: staysKept)
  }

  private func radios(_ id: String, _ primitive: RadioGroup.Instance.Made, _ items: [NavigationItem], _ value: Control<String?>,
                      label: String?, axis: Axis?, isDisabled: Bool, staysKept: Bool) -> RadioGroup.Instance {
    let shape = Shape(label: label, isDisabled: isDisabled, isControlled: value.isControlled, items: items, axis: axis)
    return keep(id, primitive, shape: shape, input: value, staysKept: staysKept) { latest in
      var options = RadioGroup.Options(items: items, value: latest.control { $0 }, isDisabled: isDisabled, axis: axis)
      options.label = label
      return options
    }
  }

  private struct ToggleGroupShape: Equatable {
    var base: Shape
    var allowsMultiple: Bool
  }

  /// Buttons of which some stay pressed.
  public func toggleGroup(_ id: String, _ items: [NavigationItem], _ value: Control<[String]>, label: String? = nil,
                          allowsMultiple: Bool = true, staysKept: Bool = false) -> ToggleGroup.Instance {
    let shape = ToggleGroupShape(base: Shape(label: label, isControlled: value.isControlled, items: items), allowsMultiple: allowsMultiple)
    return keep(id, ToggleGroup.primitive, shape: shape, input: value, staysKept: staysKept) { latest in
      var options = ToggleGroup.Options(items: items, value: latest.control { $0 }, allowsMultiple: allowsMultiple)
      options.label = label
      return options
    }
  }

  public func tabs(_ id: String, _ items: [NavigationItem], _ value: Control<String?>, label: String?, axis: Axis = .horizontal,
                   staysKept: Bool = false) -> Tabs.Instance {
    let shape = Shape(label: label, isControlled: value.isControlled, items: items, axis: axis)
    return keep(id, Tabs.primitive, shape: shape, input: value, staysKept: staysKept) { latest in
      var options = Tabs.Options(items: items, value: latest.control { $0 }, axis: axis)
      options.label = label
      return options
    }
  }

  /// Controls that share one Tab stop. Each item's press comes with its props.
  public func toolbar(_ id: String, axis: Axis = .horizontal, label: String? = nil, staysKept: Bool = false) -> Toolbar.Instance {
    keep(id, Toolbar.primitive, shape: Shape(label: label, axis: axis), input: (), staysKept: staysKept) { _ in
      var options = Toolbar.Options(axis: axis)
      options.label = label
      return options
    }
  }
}

// MARK: Values

extension PrimitiveInstance {
  /// The primitive it's made from.
  typealias Made = Primitive<Options, State, Api, Slots>
}

extension Control {
  /// A control reading and writing a model's property.
  @MainActor public init<Model: AnyObject>(_ model: Model, _ path: ReferenceWritableKeyPath<Model, Value>,
                                           onCommit: (@MainActor (Value, ChangeDetails) -> Void)? = nil) {
    self.init(get: { model[keyPath: path] }, set: { newValue, _ in model[keyPath: path] = newValue }, onCommit: onCommit)
  }

  /// The same control seen as another type.
  @MainActor public func seen<Other: Equatable>(as to: @escaping @MainActor (Value) -> Other,
                                         back: @escaping @MainActor (Other) -> Value) -> Control<Other> {
    let change: @MainActor (Other, ChangeDetails) -> Void = { onChange?(back($0), $1) }
    let commit: @MainActor (Other, ChangeDetails) -> Void = { onCommit?(back($0), $1) }
    guard isControlled else { return Control<Other>(initial: to(initial), onChange: change, onCommit: commit) }
    return Control<Other>(get: { to(start) }, set: change, onCommit: commit)
  }
}

extension Control where Value == Bool {
  /// For a checkbox or a toggle, which can also be mixed.
  @MainActor public var checked: Control<CheckedState> { seen(as: { CheckedState($0) }, back: { $0 == .on }) }
}

extension Control where Value == Double {
  @MainActor public var list: Control<[Double]> { seen(as: { [$0] }, back: { $0.first ?? 0 }) }
}

extension Control where Value == String {
  /// For a list that has several values or none: "" is none.
  @MainActor public var selection: Control<[String]> { seen(as: { $0.isEmpty ? [] : [$0] }, back: { $0.first ?? "" }) }
}
