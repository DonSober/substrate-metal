import CoreGraphics
import ZeroKitUI

// The smallest primitives that exercise the adapter: presses, focus moved while binding, a modal
// layer, a drag, timers, and lists whose current item isn't the focused part.

// MARK: Disclosure: a button that shows a panel, optionally as a modal dialog

struct DisclosureOptions {
  var open = Control(initial: false)
  var isModal = false
}
struct DisclosureState: Equatable { var open: Bool }

@MainActor final class DisclosureApi {
  private let context: PrimitiveContext<DisclosureOptions, DisclosureState>
  init(_ context: PrimitiveContext<DisclosureOptions, DisclosureState>) { self.context = context }
  var isModal: Bool { context.options.isModal }
  func setOpen(_ open: Bool, reason: ChangeReason, event: InputEvent? = nil) {
    context.change(\.open, \.open, to: open, reason: reason, event: event)
  }
}

@MainActor struct DisclosureSlots {
  typealias Of<Props> = Slot<DisclosureState, DisclosureApi, Props>
  let trigger = Of<Void>(
    "trigger", role: { _ in .button }, focus: { _ in .tabStop },
    semantics: { part in
      Semantics {
        $0.isExpanded = part.state.open
        $0.controls = part.ref("panel")
        if part.api.isModal { $0.hasPopup = .dialog }
      }
    },
    press: { part, event in part.api.setOpen(!part.state.open, reason: .triggerPress, event: event) })
  let panel = Of<Void>(
    "panel", role: { $0.api.isModal ? .dialog : .region }, present: { $0.state.open },
    focus: { $0.api.isModal ? .programmatic : .none },
    semantics: { part in
      Semantics { $0.labelledBy = part.ref(part.api.isModal ? "title" : "trigger"); $0.isModal = part.api.isModal }
    },
    bind: { part in
      guard part.api.isModal else { return nil }
      let returnTo = part.host.focused
      let pop = part.host.layers.push(.init(content: part.ref, isModal: true, onEscape: { event in
        part.api.setOpen(false, reason: .escapeKey, event: event)
        return true
      }))
      part.host.focus(part.ref)
      return { pop(); part.host.focus(returnTo) }
    })
  let title = Of<String>("title", role: { _ in .heading }, semantics: { part in
    Semantics { $0.label = part.props; $0.level = 2 }
  })
  let close = Of<Void>(
    "close", role: { _ in .button }, focus: { _ in .tabStop }, semantics: { _ in Semantics { $0.label = "Done" } },
    press: { part, event in part.api.setOpen(false, reason: .closePress, event: event) })
}

@MainActor let disclosure = definePrimitive(
  name: "disclosure", state: { DisclosureState(open: $0.open.start) }, sync: { $0.open.sync(&$1.open) },
  api: DisclosureApi.init, slots: DisclosureSlots())

// MARK: Switch: on or off, noting each change for two seconds

struct SwitchOptions { var isOn = Control(initial: false); var isDisabled = false }
struct SwitchState: Equatable { var isOn: Bool; var isNoted = false; var isDisabled = false }

@MainActor final class SwitchApi {
  private let context: PrimitiveContext<SwitchOptions, SwitchState>
  private var timer: Cleanup?
  init(_ context: PrimitiveContext<SwitchOptions, SwitchState>) { self.context = context }
  func toggle(_ event: InputEvent?) {
    guard context.change(\.isOn, \.isOn, to: !context.state.isOn, reason: .press, event: event) else { return }
    context.store.update { $0.isNoted = true }
    context.host.announce("Saved")
    timer?()
    timer = context.host.after(2) { [context] in context.store.update { $0.isNoted = false } }
  }
}

@MainActor struct SwitchSlots {
  typealias Of = Slot<SwitchState, SwitchApi, Void>
  let root = Slot<SwitchState, SwitchApi, String>(
    "root", role: { _ in .switch }, focus: { $0.state.isDisabled ? .none : .tabStop },
    semantics: { part in
      Semantics { $0.label = part.props; $0.checked = part.state.isOn ? .on : .off; $0.isDisabled = part.state.isDisabled }
    },
    press: { part, event in part.api.toggle(event) })
  let thumb = Of("thumb", semantics: { _ in Semantics { $0.isHidden = true } })
  let note = Of("note", role: { _ in .status }, present: { $0.state.isNoted }, semantics: { _ in Semantics { $0.label = "Saved" } })
}

@MainActor let toggleSwitch = definePrimitive(
  name: "switch", state: { SwitchState(isOn: $0.isOn.start) },
  sync: { $0.isOn.sync(&$1.isOn); $1.isDisabled = $0.isDisabled }, api: SwitchApi.init, slots: SwitchSlots())

// MARK: Slider: a value from 0 to 100, by drag, arrows, wheel or VoiceOver

struct SliderOptions { var value = Control(initial: 40.0) }
struct SliderState: Equatable { var value: Double; var isDragging = false }

@MainActor final class SliderApi {
  private let context: PrimitiveContext<SliderOptions, SliderState>
  init(_ context: PrimitiveContext<SliderOptions, SliderState>) { self.context = context }
  @discardableResult func set(_ value: Double, reason: ChangeReason, event: InputEvent? = nil) -> Bool {
    context.change(\.value, \.value, to: min(100, max(0, value.rounded())), reason: reason, event: event)
    return true
  }
  func step(_ by: Double, reason: ChangeReason, event: InputEvent? = nil) -> Bool {
    set(context.state.value + by, reason: reason, event: event)
  }
}

@MainActor struct SliderSlots {
  typealias Of<Props> = Slot<SliderState, SliderApi, Props>
  let root = Of<Void>("root", onScroll: { part, input in
    part.api.step(-Double(input.delta.dy), reason: .scroll, event: .scroll(input))
  })
  let label = Of<String>("label", role: { _ in .text }, semantics: { part in Semantics { $0.label = part.props } })
  let track = Of<Void>(
    "track", role: { _ in .slider }, focus: { _ in .tabStop },
    semantics: { part in
      Semantics {
        $0.labelledBy = part.ref("label")
        $0.describedBy = part.ref("hint")
        $0.numericValue = part.state.value
        $0.range = 0...100
        $0.value = "\(Int(part.state.value)) percent"
        $0.orientation = .horizontal
      }
    },
    onKey: { part, key in
      switch key.key {
      case .left, .down: part.api.step(-1, reason: .listNavigation, event: .key(key))
      case .right, .up: part.api.step(1, reason: .listNavigation, event: .key(key))
      default: false
      }
    },
    onPointer: { part, input in
      switch input.phase {
      case .down where input.button == 0: part.store.update { $0.isDragging = true }
      case .move where part.state.isDragging: break
      case .up, .cancel:
        part.store.update { $0.isDragging = false }
        return true
      default: return false
      }
      guard let frame = part.host.frame(of: part.ref) else { return false }
      return part.api.set((input.location.x - frame.minX) / frame.width * 100, reason: .press, event: .pointer(input))
    },
    onAction: { part, action in
      switch action {
      case .increment: part.api.step(10, reason: .press, event: .accessibility(action))
      case .decrement: part.api.step(-10, reason: .press, event: .accessibility(action))
      case .setValue(let text): Double(text).map { part.api.set($0, reason: .press, event: .accessibility(action)) } ?? false
      default: false
      }
    })
  let hint = Of<String>("hint", role: { _ in .text }, semantics: { part in Semantics { $0.label = part.props } })
}

@MainActor let slider = definePrimitive(
  name: "slider", state: { SliderState(value: $0.value.start) }, sync: { $0.value.sync(&$1.value) },
  api: SliderApi.init, slots: SliderSlots())

// MARK: Picker: a listbox that keeps focus while its current option moves, drawing three of many

struct PickerOptions { var items: [String] = [] }
struct PickerState: Equatable { var current = 0; var chosen = 0; var count: Int }

@MainActor final class PickerApi {
  private let context: PrimitiveContext<PickerOptions, PickerState>
  init(_ context: PrimitiveContext<PickerOptions, PickerState>) { self.context = context }
  var first: Int { max(0, min(context.state.current - 1, context.state.count - 3)) }
  func move(_ by: Int) -> Bool {
    context.store.update { $0.current = min($0.count - 1, max(0, $0.current + by)) }
    return true
  }
  func choose(_ index: Int) { context.store.update { $0.current = index; $0.chosen = index } }
}

@MainActor struct PickerSlots {
  let list = Slot<PickerState, PickerApi, Void>(
    "list", role: { _ in .listbox }, focus: { _ in .tabStop },
    semantics: { part in
      Semantics { $0.label = "Country"; $0.activeDescendant = part.ref("option", "\(part.state.current)"); $0.orientation = .vertical }
    },
    onKey: { part, key in
      switch key.key {
      case .down: return part.api.move(1)
      case .up: return part.api.move(-1)
      case .enter, .space: part.api.choose(part.state.current); return true
      default: return false
      }
    })
  let option = Slot<PickerState, PickerApi, String>(
    "option", role: { _ in .option },
    semantics: { part in
      Semantics {
        $0.label = part.props
        $0.isSelected = part.state.chosen == Int(part.key)
        $0.position = (Int(part.key) ?? 0) + 1
        $0.setSize = part.state.count
      }
    },
    press: { part, _ in part.api.choose(Int(part.key) ?? 0) })
}

@MainActor let picker = definePrimitive(
  name: "picker", state: { PickerState(count: $0.items.count) }, api: PickerApi.init, slots: PickerSlots())

// MARK: Field: a text field, whose editing is the page's

struct FieldState: Equatable {}
@MainActor struct FieldSlots {
  let input = Slot<FieldState, Void, String>(
    "input", role: { _ in .textField }, focus: { _ in .tabStop },
    semantics: { part in Semantics { $0.label = part.props; $0.placeholder = "Type here"; $0.isRequired = true } })
}
@MainActor let field = definePrimitive(
  name: "field", state: { (_: Void) in FieldState() }, api: { _ in () }, slots: FieldSlots())
