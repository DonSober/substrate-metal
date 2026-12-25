// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/otp-input.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. The canvas's editor stands in for the browser's hidden input, and what only a browser
// has is left out: the input's attributes, autofill and password managers' badges.

import Foundation

/// Which characters a code takes. Each has to be one UTF-16 code unit, so no emoji.
public enum OTPPattern {
  case digits, letters, alphanumeric
  case matching(@MainActor (Character) -> Bool)

  @MainActor public func fits(_ text: String) -> Bool {
    text.allSatisfy { character in
      guard character.utf16.count == 1 else { return false }
      return switch self {
      case .digits: character.isASCII && character.isNumber
      case .letters: character.isASCII && character.isLetter
      case .alphanumeric: character.isASCII && (character.isLetter || character.isNumber)
      case .matching(let matches): matches(character)
      }
    }
  }

  /// What pasted text becomes. Full-width characters and other scripts' digits become plain ones, and spaces and dashes go,
  /// as in "123 456". Nil when anything else doesn't fit, so "Your code is 123456" is ignored and not half pasted.
  @MainActor func code(from text: String) -> String? {
    let plain = text.precomposedStringWithCompatibilityMapping.filter { character in
      !character.isWhitespace && !character.unicodeScalars.allSatisfy { $0.properties.generalCategory == .dashPunctuation }
    }
    guard !plain.isEmpty else { return nil }
    if fits(plain) { return plain }
    let digits = String(plain.map { character in
      character.unicodeScalars.first?.properties.generalCategory == .decimalNumber
        ? character.wholeNumberValue.map { Character("\($0)") } ?? character : character
    })
    return fits(digits) ? digits : nil
  }
}

public struct OTPInputOptions: FieldControlOptions {
  /// `onCommit` runs when a change fills every slot, like to verify the code.
  public var value: Control<String>
  /// How many characters the code has, one slot each.
  public var length = 6
  public var pattern = OTPPattern.digits
  public var label: String?
  public var isDisabled = false
  public var isReadOnly = false
  public var isRequired = false
  public var field: FieldModel?
  public init(_ value: Control<String> = Control(initial: ""), _ configure: (inout OTPInputOptions) -> Void = { _ in }) {
    self.value = value
    configure(&self)
  }
}

public struct OTPInputState: Equatable {
  public var value: String
  public fileprivate(set) var length = 6
  /// The slot typing goes to, or several, or where the next character goes.
  public fileprivate(set) var selection = 0..<0
  public fileprivate(set) var isFocused = false
  public fileprivate(set) var isDisabled = false
  public fileprivate(set) var isReadOnly = false
  public fileprivate(set) var isRequired = false
  public var isComplete: Bool { value.count == length }
  public var isLocked: Bool { isDisabled || isReadOnly }

  /// One character's box.
  public struct Slot: Equatable, Sendable {
    public var character: Character?
    /// Typing goes here.
    public var isActive: Bool
    /// It's active with nothing in it, so draw a caret.
    public var showsCaret: Bool { isActive && character == nil }
  }
  public var slots: [Slot] {
    let characters = Array(value)
    return (0..<length).map { index in
      Slot(character: index < characters.count ? characters[index] : nil,
           isActive: isFocused && (selection.isEmpty ? index == selection.lowerBound : selection.contains(index)))
    }
  }

  /// The empty slot after the code, or its last character once it's full.
  fileprivate var end: Range<Int> { value.count >= length ? max(0, length - 1)..<length : value.count..<value.count }
}

@MainActor public final class OTPInputApi: TextEditing {
  private let context: PrimitiveContext<OTPInputOptions, OTPInputState>

  init(_ context: PrimitiveContext<OTPInputOptions, OTPInputState>) {
    self.context = context
    context.joinField("control", value: { .text($0.value) }, disabled: \.isDisabled) { [weak self] in self?.reset() }
  }

  public var field: FieldModel? { context.options.field }
  public var value: String { context.state.value }
  private var latest: String { context.latest(\.value) }

  /// Sets the code. Characters that don't fit the pattern are dropped. Returns false when that was canceled or changed nothing.
  @discardableResult public func setValue(_ value: String, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    guard write(Self.clean(value, context.options), reason, event) else { return false }
    context.store.update { $0.selection = $0.end }
    return true
  }
  @discardableResult public func clear() -> Bool { setValue("") }
  @discardableResult public func focus() -> Bool { context.host.focus(context.ref("control")) }
  /// A controlled one keeps its value.
  public func reset() {
    guard !context.options.value.isControlled else { return }
    setValue(context.options.value.initial, reason: .reset)
  }

  fileprivate static func clean(_ value: String, _ options: OTPInputOptions) -> String {
    String(value.filter { options.pattern.fits(String($0)) }.prefix(max(1, options.length)))
  }

  /// A reset puts a code back; nobody just entered it.
  private func write(_ code: String, _ reason: ChangeReason, _ event: InputEvent?) -> Bool {
    guard context.change(\.value, \.value, to: code, reason: reason, event: event) else { return false }
    if code.count == context.state.length, reason != .reset { context.commit(\.value, code, reason: reason, event: event) }
    return true
  }

  // MARK: Editing

  public var content: TextContent { TextContent(latest, selection: context.state.selection) }
  /// A press picks the slot under it instead.
  public var selectsWithPointer: Bool { false }

  public func edit(to next: TextContent, by action: TextEditAction) {
    let before = content, length = context.state.length, pattern = context.options.pattern
    guard !context.state.isDisabled else { return }
    if action == .select { return select(slotted(next.selection, from: before.selection, count: before.text.count)) }
    guard !context.state.isReadOnly else { return }
    switch action {
    case .select: break
    // The caret stays where the character was, so typing puts one back there and those after it keep their slots.
    case .delete:
      if write(next.text, .inputChange, nil) { select(next.selection) }
    case .undo, .redo:
      guard next.text.count <= length, pattern.fits(next.text) else { return }
      if write(next.text, ChangeReason(rawValue: action == .undo ? "undo" : "redo"), nil) {
        select(slotted(next.selection, from: before.selection, count: next.text.count))
      }
    case .insert, .paste:
      let change = TextChange(from: before.text, to: TextContent(next.text, selection: next.selection))
      guard let code = pattern.fits(change.inserted) ? change.inserted : pattern.code(from: change.inserted), !code.isEmpty else { return }
      var caret = before.selection.lowerBound + code.count
      var whole = String(before.text.prefix(before.selection.lowerBound) + code + before.text.dropFirst(before.selection.upperBound))
      // A whole code replaces everything, wherever the caret was.
      if code.count >= length { whole = code }
      whole = String(whole.prefix(length))
      caret = min(caret, whole.count)
      // Typing the same digit again still moves on.
      if whole != before.text, !write(whole, action == .paste ? "paste" : .inputChange, nil) { return }
      select(slotted(caret..<caret, from: before.selection, count: whole.count))
    }
  }

  /// Where the selection goes after the caret moves, so the character under it is selected and typing replaces it. A caret after
  /// the last one, in a code that isn't full, stays: the next goes there.
  private func slotted(_ selection: Range<Int>, from previous: Range<Int>, count: Int) -> Range<Int> {
    let caret = selection.lowerBound, length = context.state.length
    guard selection.isEmpty, count > 0, caret < count || count >= length else { return selection }
    if caret >= length { return (length - 1)..<length }
    if caret == 0 { return 0..<1 }
    // From a selected slot, Left collapses to where that slot starts, which is one slot back.
    let isBack = caret < previous.upperBound && !previous.isEmpty
    let index = isBack ? caret - 1 : caret
    return index..<(index + 1)
  }

  private func select(_ selection: Range<Int>) {
    context.store.update { state in
      let count = state.value.count
      state.selection = min(selection.lowerBound, count)..<min(selection.upperBound, count)
    }
  }

  /// The arrows, Home and End move a slot at a time. With Shift they stretch the selection, which is the editor's to do.
  fileprivate func key(_ press: KeyPress) -> Bool {
    guard press.modifiers.isEmpty else { return false }
    let state = context.state, selection = state.selection, count = state.value.count
    let isRightToLeft = context.host.layoutDirection == .rightToLeft
    switch press.key {
    case .enter:
      guard !press.isRepeat, let form = field?.form else { return false }
      form.submit()
    case .home: select(count == 0 ? state.end : 0..<1)
    case .end: select(state.end)
    case isRightToLeft ? .right : .left:
      let index = max(0, selection.lowerBound - (selection.count <= 1 ? 1 : 0))
      select(count == 0 ? state.end : index..<(index + 1))
    case isRightToLeft ? .left : .right:
      let index = selection.isEmpty ? selection.lowerBound : selection.lowerBound + 1
      select(index < count ? index..<(index + 1) : state.end)
    default: return false
    }
    return true
  }

  /// A press picks the character under it, or the empty slot after the code.
  fileprivate func press(at point: CGPoint) {
    guard !context.state.isDisabled, let slot = context.elements("slot").first(where: { $0.frame.contains(point) }),
          let index = Int(slot.ref.key) else { return }
    select(index < context.state.value.count ? index..<(index + 1) : context.state.end)
  }

  fileprivate func focusChanged(_ input: FocusInput) {
    context.store.update {
      $0.isFocused = input.isFocused
      if input.isFocused { $0.selection = $0.end }
    }
    field?.focusChanged(input)
  }

  fileprivate func describe(_ semantics: inout Semantics) {
    let state = context.state
    semantics.label = context.options.label
    semantics.value = state.value
    semantics.isDisabled = state.isDisabled
    semantics.isReadOnly = state.isReadOnly
    semantics.isRequired = state.isRequired
    field?.describe(&semantics)
  }
}

@MainActor public struct OTPInputSlots {
  /// The one field there is, over all the slots. Render it with `ui.textEditor(_:frame:editing:)` and `drawsText` off, and the
  /// slots inside it.
  public let control = Slot<OTPInputState, OTPInputApi, Void>(
    "control", role: { _ in .textField }, focus: { $0.state.isDisabled ? .none : .tabStop },
    semantics: { part in Semantics { part.api.describe(&$0) } },
    onKey: { part, key in part.api.key(key) },
    onPointer: { part, input in
      if input.phase == .down, input.button == 0 { part.api.press(at: input.location) }
      return false
    },
    onFocus: { part, input in part.api.focusChanged(input) },
    onAction: { part, action in
      guard case .setValue(let text) = action, !part.state.isLocked else { return false }
      return part.api.setValue(text, reason: .inputChange, event: .accessibility(action))
    })
  /// One character's box. Its key is its place, from 0, and `state.slots` says what's in it.
  public let slot = Slot<OTPInputState, OTPInputApi, Void>("slot", semantics: { _ in Semantics { $0.isHidden = true } })
}

@MainActor public let otpInput = definePrimitive(
  name: "otp-input",
  state: { (options: OTPInputOptions) in
    let value = OTPInputApi.clean(options.value.start, options)
    return OTPInputState(value: value, selection: value.count..<value.count)
  },
  sync: { (options: OTPInputOptions, state: inout OTPInputState) in
    state.length = max(1, options.length)
    options.value.sync(&state.value)
    state.value = OTPInputApi.clean(state.value, options)
    let count = state.value.count
    state.selection = min(state.selection.lowerBound, count)..<min(state.selection.upperBound, count)
    state.isDisabled = options.isDisabledNow
    state.isReadOnly = options.isReadOnly
    state.isRequired = options.isRequired
  },
  api: OTPInputApi.init, slots: OTPInputSlots())
