// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/checkbox/checkbox-group.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, with the checkboxes as data, so ones that aren't on screen still count.

public struct CheckboxGroupItem: Hashable, Sendable {
  public var value: String
  public var label: String?
  public var isDisabled: Bool
  public init(_ value: String, label: String? = nil, isDisabled: Bool = false) {
    self.value = value
    self.label = label
    self.isDisabled = isDisabled
  }
}

public struct CheckboxGroupOptions: FieldControlOptions {
  /// Every checkbox, in order, on screen or not. The value is kept in this order.
  public var items: [CheckboxGroupItem]
  /// The checked values.
  public var value: Control<[String]>
  /// The values the parent checkbox stands for. All of them when nil.
  public var allValues: [String]?
  public var label: String?
  public var parentLabel: String?
  public var isDisabled = false
  public var isReadOnly = false
  /// At least one enabled checkbox has to be checked.
  public var isRequired = false
  public var field: FieldModel?
  public init(_ items: [CheckboxGroupItem], value: Control<[String]> = Control(initial: []),
              _ configure: (inout CheckboxGroupOptions) -> Void = { _ in }) {
    self.items = items
    self.value = value
    configure(&self)
  }
}

public struct CheckboxGroupState: Equatable {
  public var value: [String]
  public var items: [CheckboxGroupItem] = []
  public var allValues: [String] = []
  public var label: String?
  public var parentLabel: String?
  public var isDisabled = false
  public var isReadOnly = false
  public var isRequired = false

  public func isChecked(_ value: String) -> Bool { self.value.contains(value) }
  /// The group's `isDisabled` or the item's own.
  public func isDisabled(_ value: String) -> Bool { isDisabled || isLocked(value) }
  /// On when every value the parent stands for is checked, mixed when some are.
  public var parentChecked: CheckedState {
    let count = allValues.count { value.contains($0) }
    return count == 0 ? .off : count == allValues.count ? .on : .mixed
  }
  /// The checked values a form gets: ones that are in the group and enabled.
  public var submitted: [String] { items.filter { !$0.isDisabled && value.contains($0.value) }.map(\.value) }

  fileprivate func isLocked(_ value: String) -> Bool { items.first { $0.value == value }?.isDisabled ?? false }
}

@MainActor public final class CheckboxGroupApi {
  private let context: PrimitiveContext<CheckboxGroupOptions, CheckboxGroupState>
  init(_ context: PrimitiveContext<CheckboxGroupOptions, CheckboxGroupState>) {
    self.context = context
    context.joinField("group", value: { .texts($0.submitted) }, disabled: \.isDisabled) { [weak self] in self?.reset() }
  }

  public var field: FieldModel? { context.options.field }
  public var value: [String] { context.state.value }

  /// A disabled or read-only group ignores it.
  @discardableResult public func setValue(_ value: [String], reason: ChangeReason = .imperative,
                                          event: InputEvent? = nil) -> Bool {
    let state = context.state
    guard !state.isDisabled, !state.isReadOnly else { return false }
    return write(value, reason, event)
  }

  @discardableResult public func setChecked(_ item: String, _ isChecked: Bool, reason: ChangeReason = .imperative,
                                            event: InputEvent? = nil) -> Bool {
    guard !context.state.isDisabled(item) else { return false }
    let others = context.latest(\.value).filter { $0 != item }
    return setValue(isChecked ? others + [item] : others, reason: reason, event: event)
  }

  /// Checks or unchecks every value the parent stands for. Disabled checkboxes keep their state.
  @discardableResult public func setAll(_ isChecked: Bool, reason: ChangeReason = .imperative,
                                        event: InputEvent? = nil) -> Bool {
    let state = context.state
    let kept = context.latest(\.value).filter(state.isLocked)
    let rest = isChecked ? state.allValues.filter { !state.isLocked($0) } : []
    return setValue(kept + rest, reason: reason, event: event)
  }

  /// What a press on the parent does. A mixed one checks the rest, or unchecks when only disabled
  /// ones are left to check.
  @discardableResult public func toggleAll(reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    let state = context.state
    let isFull = state.allValues.allSatisfy { state.isLocked($0) || state.isChecked($0) }
    return setAll(state.parentChecked != .on && !isFull, reason: reason, event: event)
  }

  /// Focuses the first enabled checkbox on screen.
  @discardableResult public func focus() -> Bool {
    guard let first = context.elements("item").first(where: { $0.focusPolicy != .none }) else { return false }
    return context.host.focus(first.ref)
  }

  /// A controlled one keeps its value.
  public func reset() {
    guard !context.options.value.isControlled else { return }
    write(context.options.value.initial, .reset, nil)
  }

  @discardableResult private func write(_ value: [String], _ reason: ChangeReason, _ event: InputEvent?) -> Bool {
    context.change(\.value, \.value, to: context.state.ordered(value), reason: reason, event: event)
  }

  fileprivate func control(_ part: SlotContext<CheckboxGroupState, CheckboxGroupApi, Void>) -> ToggleControl {
    let isParent = part.ref.slot == "parent", item = part.key
    return ToggleControl(
      status: { [context] in
        let state = context.state
        return ToggleControl.Status(
          checked: isParent ? state.parentChecked : CheckedState(state.isChecked(item)),
          isDisabled: isParent ? state.isDisabled : state.isDisabled(item), isReadOnly: state.isReadOnly)
      },
      write: { [self] checked, reason, event in
        isParent ? toggleAll(reason: reason, event: event)
          : setChecked(item, checked == .on, reason: reason, event: event)
      },
      submit: { [self] in field?.form?.submit() })
  }
}

extension CheckboxGroupState {
  fileprivate func ordered(_ value: [String]) -> [String] { inOrder(value, items.map(\.value)) }
}

@MainActor public struct CheckboxGroupSlots {
  public typealias Checkbox = Slot<CheckboxGroupState, CheckboxGroupApi, Void>
  public typealias Mark = Slot<CheckboxGroupState, CheckboxGroupApi, CheckboxIndicatorProps>

  public let group = Slot<CheckboxGroupState, CheckboxGroupApi, Void>(
    "group", role: { _ in .group },
    semantics: { part in
      Semantics {
        $0.label = part.state.label
        $0.isDisabled = part.state.isDisabled
        $0.isRequired = part.state.isRequired
        part.api.field?.describe(&$0)
      }
    })
  /// One checkbox. Its key is the item's value.
  public let item = Self.checkbox("item") { part in part.state.items.first { $0.value == part.key }?.label }
  /// The checkbox that stands for all of them.
  public let parent = Self.checkbox("parent", label: { $0.state.parentLabel })
  /// An item's mark, keyed like the item.
  public let indicator = Mark(
    "indicator", present: { $0.props.staysMounted || $0.state.isChecked($0.key) },
    semantics: { _ in Semantics { $0.isHidden = true } })
  public let parentIndicator = Mark(
    "parent-indicator", present: { $0.props.staysMounted || $0.state.parentChecked != .off },
    semantics: { _ in Semantics { $0.isHidden = true } })

  private static func checkbox(_ name: String, label: @escaping @MainActor (Checkbox.Context) -> String?) -> Checkbox {
    Checkbox(
      name, role: { _ in .checkbox },
      focus: { part in
        (name == "parent" ? part.state.isDisabled : part.state.isDisabled(part.key)) ? .none : .tabStop
      },
      semantics: { part in
        Semantics {
          $0.label = label(part)
          part.api.control(part).describe(&$0)
          if name == "parent" { $0.controls = part.ref("group") }
        }
      },
      press: { part, event in part.api.control(part).toggle(reason: .itemPress, event: event) },
      onKey: { part, key in part.api.control(part).key(key) },
      onFocus: { part, input in part.api.field?.focusChanged(input) })
  }
}

@MainActor public let checkboxGroup = definePrimitive(
  name: "checkbox-group",
  state: { CheckboxGroupState(value: $0.value.start) },
  sync: { (options: CheckboxGroupOptions, state: inout CheckboxGroupState) in
    options.value.sync(&state.value)
    state.items = options.items
    state.allValues = options.allValues ?? options.items.map(\.value)
    state.value = state.ordered(state.value)
    state.label = options.label
    state.parentLabel = options.parentLabel
    state.isDisabled = options.isDisabledNow
    state.isReadOnly = options.isReadOnly
    state.isRequired = options.isRequired
  },
  api: CheckboxGroupApi.init, slots: CheckboxGroupSlots())
