// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/combobox/combobox.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. The value is a list of keys. Creating an option is an option of its own here, not a part.

import Foundation

/// What a combobox highlights without being asked, so that Enter chooses it.
public enum ComboboxAutoHighlight: Sendable, Hashable {
  case never
  /// The first match, once something is typed.
  case typing
  /// That, and the chosen or first option as it opens.
  case always
  /// That, and the chosen option as it opens, if there is one.
  case selected
}

public struct ComboboxOptions: PopupOptionsProviding, FieldControlOptions {
  /// Keep the array rather than building it on each render, since it's compared to know what changed.
  public var items: [ListEntry]
  /// Shown instead while the field is empty, like recent choices.
  public var emptyItems: [ListEntry]?
  /// The chosen keys. At most one without `isMultiple`.
  public var value: Control<[String]>
  /// The text of the field. Starts as the value's label.
  public var query = Control(initial: "")
  public var popup = PopupOptions()
  /// Several can be chosen, shown as chips. The field then only searches.
  public var isMultiple = false
  /// How many can be chosen with `isMultiple`. The others are disabled once it's reached.
  public var maxSelected: Int?
  /// Adds an option that chooses everything that matches, with `isMultiple`.
  public var selectAllLabel: String?
  /// Use `.none` for results that were filtered elsewhere.
  public var filter = ListFilter.contains
  public var autoHighlight = ComboboxAutoHighlight.never
  /// Keeps the text after a choice, and as the list closes, with `isMultiple`.
  public var keepsQuery = false
  /// Whether text that's no option can be the value. It's its own key.
  public var allowsCustomValue = false
  /// Offers an option that makes one from the text. While it runs the option is pending. Add the new
  /// option to the items, and choose it.
  public var onCreate: (@MainActor (String) async throws -> Void)?
  public var createLabel: @MainActor (String) -> String = { "Create “\($0)”" }
  /// How much text it takes before that option shows.
  public var createLength = 1
  /// What VoiceOver says once creating has run for a second. Empty says nothing.
  public var pendingAnnouncement = "Loading"
  public var placeholder: String?
  public var label: String?
  /// Whether arrows go around the ends.
  public var loops = true
  public var status = PickerStatus.idle
  public var isDisabled = false
  public var isReadOnly = false
  public var isRequired = false
  public var field: FieldModel?
  /// Runs when the highlight moves, so a virtualized list can scroll to it.
  public var onHighlight: (@MainActor (String?, Listbox.HighlightDetails) -> Void)?
  public var onLoadMore: (@MainActor () -> Void)?
  /// Words what VoiceOver hears, or keeps quiet with nil.
  public var announcement: (@MainActor (PickerAnnouncement) -> String?)?

  @MainActor public init(_ items: [ListEntry], value: Control<[String]> = Control(initial: []),
                         _ configure: (inout ComboboxOptions) -> Void = { _ in }) {
    self.items = items
    self.value = value
    configure(&self)
  }
}

public struct ComboboxState: PopupStateProviding {
  public var popup: PopupState
  public var value: [String]
  /// The field's text.
  public var query: String
  /// The text was typed since the last choice, so it filters.
  public internal(set) var isDirty = false
  public internal(set) var highlighted: String?
  public internal(set) var isMultiple = false
  public internal(set) var isDisabled = false
  public internal(set) var isReadOnly = false
  public internal(set) var isRequired = false
  /// `onCreate` is running.
  public internal(set) var isCreating = false
  /// Why `onCreate` failed, until its next try.
  public internal(set) var createFailure: PopupActionFailure?
  public var isEditable: Bool { !isDisabled && !isReadOnly }
}

@MainActor public struct ComboboxSlots {
  typealias Parts = PickerParts<ComboboxState, ComboboxApi>
  public typealias Part = Slot<ComboboxState, ComboboxApi, Void>

  /// Around the field and what belongs to it. A press in it never closes the list.
  public let root = Part("root")
  /// Names the field. A press on it focuses that.
  public let label = Parts.label()

  /// The text field, where focus stays. The adapter's editor shows `api.text` and sends edits to
  /// `api.setText`. It's a text field that has a popup, since the adapter gives those an editor.
  public let input = Part(
    "input", role: { _ in .textField }, focus: { $0.state.isDisabled ? .none : .tabStop },
    semantics: { part in Semantics { part.api.describe(&$0) } },
    onKey: { $0.api.key($1) },
    // The press goes on to the editor, for the caret.
    onPointer: { part, input in
      if input.phase == .down, input.button == 0 { part.api.show(.pointer(input), reason: .triggerPress) }
      return false
    },
    onFocus: { $0.api.focusChanged($1) },
    onAction: { part, action in
      switch action {
      case .setValue(let text): return part.api.setText(text, event: .accessibility(action))
      case .showMenu:
        part.api.toggle(.accessibility(action))
        return true
      default: return false
      }
    },
    bind: { part in { [weak api = part.api] in api?.fieldLeft() } })

  /// A button that opens and closes the list. Focus goes on to the field, so it's off the Tab path.
  public let trigger = Part(
    "trigger", role: { _ in .button }, focus: { $0.state.isDisabled ? .none : .programmatic },
    semantics: { part in
      Semantics {
        $0.label = "Show options"
        $0.isDisabled = !part.state.isEditable
        $0.hasPopup = .listbox
        $0.isExpanded = part.state.popup.open
      }
    },
    press: { part, event in part.api.toggle(event) },
    onFocus: { part, input in if input.isFocused { part.api.focusField() } })

  /// Empties the value and the text. There while there's something to empty.
  public let clear = Part(
    "clear", role: { _ in .button },
    present: { $0.state.isEditable && (!$0.state.value.isEmpty || !$0.state.query.isEmpty) },
    focus: { _ in .programmatic },
    semantics: { part in Semantics { $0.label = "Clear"; $0.controls = part.ref("input") } },
    press: { part, event in
      part.api.clear(reason: .clearPress, event: event)
      part.api.focusField()
    },
    onFocus: { part, input in if input.isFocused { part.api.focusField() } })

  /// Around the chips and the field, with `isMultiple`. The list then opens under all of it.
  public let chips = Part(
    "chips", role: { _ in .toolbar }, focus: { $0.state.isDisabled ? .none : .programmatic },
    semantics: { part in Semantics { $0.label = part.api.label; $0.orientation = .horizontal } },
    onFocus: { part, input in if input.isFocused { part.api.focusField() } })
  /// A chosen value, by its key. Arrows move between chips, and Delete removes one.
  public let chip = Part(
    "chip", role: { _ in .group }, focus: { $0.state.isDisabled ? .none : .programmatic },
    semantics: { part in
      Semantics { $0.label = part.api.valueLabel(part.key); $0.isDisabled = part.state.isDisabled }
    },
    onKey: { $0.api.chipKey($0.key, $1) },
    onFocus: { $0.api.focusChanged($1) })
  /// Removes the chip with its key.
  public let chipRemove = Part(
    "chipRemove", role: { _ in .button }, focus: { $0.state.isEditable ? .programmatic : .none },
    semantics: { part in
      Semantics { $0.label = "Remove \(part.api.valueLabel(part.key))"; $0.isDisabled = !part.state.isEditable }
    },
    press: { part, event in
      part.api.remove(part.key, event: event)
      part.api.focusField()
    },
    onFocus: { part, input in if input.isFocused { part.api.focusField() } })

  public let content = Parts.content()
  /// The options, when the content holds more than them. Without it, `content` is the list.
  public let list = Parts.list()
  /// Keyed by the option, or by `PickerKey.selectAll` or `PickerKey.create`.
  public let item: Part = {
    var slot = Parts.item()
    let semantics = slot.semantics
    slot.semantics = { part in
      var result = semantics(part)
      if part.key == PickerKey.selectAll {
        let state = part.api.selectAll
        result.checked = state.checked
        result.isDisabled = state.isDisabled
      } else if part.key == PickerKey.create, part.state.isCreating {
        result.isBusy = true
        result.isDisabled = true
      }
      return result
    }
    return slot
  }()
  public let indicator = Parts.indicator()
  public let group = Parts.group()
  public let groupLabel = Parts.groupLabel()
  public let separator = Parts.separator()
  public let empty = Parts.empty()
  public let status = Parts.status()
}

/// A text field with a list of what can be chosen, which typing filters. Focus stays in the field,
/// and arrows move the highlight in the list.
@MainActor public let combobox = definePrimitive(
  name: "combobox",
  state: { (options: ComboboxOptions) in
    let first = options.isMultiple ? nil : options.value.start.first
    let label = first.map { PickerLabels.label(of: $0, in: options.items) } ?? ""
    return ComboboxState(
      popup: PopupState(options.popup, kind: .combobox), value: options.value.start,
      query: options.query.value ?? (options.query.initial.isEmpty ? label : options.query.initial))
  },
  sync: { (options: ComboboxOptions, state: inout ComboboxState) in
    state.popup.sync(options.popup, kind: .combobox)
    options.value.sync(&state.value)
    options.query.sync(&state.query)
    state.isMultiple = options.isMultiple
    state.isDisabled = options.isDisabledNow
    state.isReadOnly = options.isReadOnly
    state.isRequired = options.isRequired
  },
  api: ComboboxApi.init, slots: ComboboxSlots())
