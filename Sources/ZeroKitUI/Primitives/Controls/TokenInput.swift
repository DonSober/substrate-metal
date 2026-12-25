// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/token-input.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. The canvas's editor does the typing. Its parts for a trigger menu, which isn't ported, and
// for the browser's forms and drag and drop are left out. `makeToken`, which makes a tag input of it, is new.

/// How Backspace and Delete treat a token next to the caret.
public enum TokenDeletion: Sendable {
  /// One press removes it.
  case whole
  /// The first selects it and the second removes it.
  case select
  /// It turns back into its label, to edit.
  case revert
}

public struct TokenInputOptions: FieldControlOptions {
  public var value: Control<TokenText>
  /// Runs on Return, or Command-Return with `submitsOnCommandReturn`. Without it the form the input is in is submitted, and
  /// without one of those Return starts a new line.
  public var onSubmit: (@MainActor (TokenText) -> Void)?
  public var submitsOnCommandReturn = false
  public var deletion = TokenDeletion.whole
  /// Makes a token of what was typed, given what comes before it: on Return, at a separator, and when focus leaves. Return nil
  /// to leave it as text. With this it's a tag input.
  public var makeToken: (@MainActor (_ text: String, _ before: TokenText) -> InputToken?)?
  public var separators: Set<Character> = [",", "\n"]
  /// How tokens become text and back, for the clipboard and the form. Nil: `standard`, or `commas` for a tag input.
  public var codec: TokenCodec?
  /// What a token says to a screen reader besides its label.
  public var tokenDescription: @MainActor (InputToken) -> String = {
    $0.type + ($0.status == .pending ? ", loading" : $0.status == .unresolved ? ", unresolved" : "")
  }
  public var removeLabel: @MainActor (InputToken) -> String = { "Remove \($0.label)" }
  public var label: String?
  public var placeholder: String?
  public var isDisabled = false
  public var isReadOnly = false
  public var isRequired = false
  public var field: FieldModel?
  public init(_ value: Control<TokenText> = Control(initial: TokenText()), _ configure: (inout TokenInputOptions) -> Void = { _ in }) {
    self.value = value
    configure(&self)
  }
}

public struct TokenInputState: Equatable {
  public var value: TokenText
  /// In UTF-16 code units of `value.text`.
  public fileprivate(set) var selection: Range<Int>
  fileprivate var caret: Int
  public fileprivate(set) var isFocused = false
  public fileprivate(set) var isDisabled = false
  public fileprivate(set) var isReadOnly = false
  public fileprivate(set) var isRequired = false
  public var isLocked: Bool { isDisabled || isReadOnly }
  /// Whether a token is in the selection.
  public func isSelected(_ id: InputToken.ID) -> Bool { isFocused && value.offset(of: id).map(selection.contains) == true }
}

@MainActor public final class TokenInputApi: TextEditing {
  private struct Step { var value: TokenText; var selection: Range<Int> }
  private let context: PrimitiveContext<TokenInputOptions, TokenInputState>
  private var steps: UndoStack<Step>
  /// What this last asked for, which tells its own changes from those that come from outside.
  private var committed: TokenText
  private var isAfterSpace = false
  /// Counts the tokens made here. Their names are never used again, so undoing can't mistake one for another.
  private var made = 0

  init(_ context: PrimitiveContext<TokenInputOptions, TokenInputState>) {
    self.context = context
    committed = context.state.value
    steps = UndoStack(Step(value: context.state.value, selection: context.state.selection))
    context.joinField("control", value: { [weak context] state in
      context.map { .text(Self.codec($0.options).write(state.value)) } ?? .empty
    }, disabled: \.isDisabled) { [weak self] in self?.reset() }
    context.onDestroy(context.store.subscribe { [weak self] old, new in
      guard let self, old.value != new.value, new.value != committed else { return }
      committed = new.value
      steps.record(Step(value: new.value, selection: new.selection), at: self.context.host.now)
    })
  }

  private static func codec(_ options: TokenInputOptions) -> TokenCodec { options.codec ?? (options.makeToken == nil ? .standard : .commas) }
  public var field: FieldModel? { context.options.field }
  public var value: TokenText { context.state.value }
  private var latest: TokenText { context.latest(\.value) }
  /// The value as the codec writes it, to save or send.
  public var encoded: String { Self.codec(context.options).write(latest) }
  public func describe(_ token: InputToken) -> String { context.options.tokenDescription(token) }

  private func name() -> String {
    made += 1
    return "+\(made)"
  }
  /// `makeToken`, with a name for what it makes.
  private var make: ((String, TokenText) -> InputToken?)? {
    guard let make = context.options.makeToken else { return nil }
    return { [self] text, before in
      var token = make(text, before)
      if token?.id.isEmpty == true { token?.id = name() }
      return token
    }
  }

  // MARK: From code

  /// Replaces the value as one step to undo. Returns false when that was canceled or changed nothing.
  @discardableResult public func setValue(_ value: TokenText, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    commit(value, caret: value.length, reason, event)
  }
  @discardableResult public func clear() -> Bool { setValue(TokenText()) }

  /// Puts text or tokens at the caret, or at a range. A token by itself gets a space after it, unless one follows or it's a tag input.
  @discardableResult public func insert(_ content: TokenText, at range: Range<Int>? = nil, reason: ChangeReason = .imperative,
                                        event: InputEvent? = nil) -> Bool {
    let value = latest, range = range ?? context.state.selection
    var content = content.named(name)
    if content.length == 1, content.tokens.count == 1, context.options.makeToken == nil,
       String(decoding: value.text.utf16.dropFirst(range.upperBound), as: UTF16.self).first?.isWhitespace != true {
      content = content.replacing(1..<1, with: TokenText(" "))
    }
    guard commit(value.replacing(range, with: content), caret: range.lowerBound + content.length, reason, event) else { return false }
    for token in content.tokens { context.host.announce("Inserted \(token.label)") }
    return true
  }

  /// Changes a token's status, label or value, here and in every step there is to undo. It isn't a step itself.
  @discardableResult public func updateToken(_ id: InputToken.ID, _ change: (inout InputToken) -> Void) -> Bool {
    steps.rewrite { Step(value: $0.value.updating(id, change), selection: $0.selection) }
    let before = latest
    guard let old = before.tokens.first(where: { $0.id == id }) else { return false }
    let next = before.updating(id, change)
    guard commit(next, caret: nil, .imperative, nil, records: false) else { return false }
    if old.status == .pending, let new = next.tokens.first(where: { $0.id == id }), new.status == .ready { context.host.announce("\(new.label) ready") }
    return true
  }

  @discardableResult public func removeToken(_ id: InputToken.ID, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    let value = latest, caret = context.state.caret
    guard !context.state.isLocked || reason == .imperative, let offset = value.offset(of: id) else { return false }
    return commit(value.removing(id), caret: caret > offset ? caret - 1 : caret, reason, event)
  }

  public var canUndo: Bool { steps.canUndo }
  public var canRedo: Bool { steps.canRedo }
  @discardableResult public func undo() -> Bool { restore(steps.undo(), "undo") }
  @discardableResult public func redo() -> Bool { restore(steps.redo(), "redo") }
  @discardableResult public func focus() -> Bool { context.host.focus(context.ref("control")) }
  /// A controlled one keeps its value.
  public func reset() {
    guard !context.options.value.isControlled else { return }
    setValue(context.options.value.initial, reason: .reset)
  }

  private func restore(_ step: Step?, _ reason: ChangeReason) -> Bool {
    guard let step, commit(step.value, caret: nil, reason, nil, records: false) else { return false }
    select(step.selection, caret: step.selection.upperBound)
    return true
  }

  /// Every change to the value. `group` joins edits that follow each other into one step, like a run of typing.
  @discardableResult private func commit(_ value: TokenText, caret: Int?, _ reason: ChangeReason, _ event: InputEvent?, group: String? = nil,
                                         records: Bool = true) -> Bool {
    let before = latest, asked = committed
    // Before the change, as an owner that answers at once does it inside.
    committed = value
    guard context.change(\.value, \.value, to: value, reason: reason, event: event) else {
      committed = asked
      return false
    }
    if let caret { select(caret..<caret, caret: caret) }
    if records { steps.record(Step(value: value, selection: context.state.selection), group: group, at: context.host.now) }
    let kept = Set(value.tokens.map(\.id))
    for token in before.tokens where !kept.contains(token.id) { context.host.announce("Removed \(token.label)") }
    return true
  }

  private func select(_ range: Range<Int>, caret: Int) {
    let length = latest.length
    context.store.update {
      $0.selection = min(range.lowerBound, length)..<min(range.upperBound, length)
      $0.caret = min(caret, length)
    }
  }

  // MARK: Editing

  public var content: TextContent { TextContent(latest.text, selection: context.state.selection, caret: context.state.caret) }
  public var history: (canUndo: Bool, canRedo: Bool)? { (canUndo && !context.state.isLocked, canRedo && !context.state.isLocked) }
  public var copiedAttachments: [String] {
    // A tag copied with others has a comma after it, so pasting them back makes the same tags.
    guard context.options.codec != nil || context.options.makeToken == nil else { return latest.tokens.map { "\($0.label), " } }
    return latest.tokens.map { Self.codec(context.options).write(TokenText([.token($0)])) }
  }

  public func edit(to next: TextContent, by action: TextEditAction) {
    if action == .select {
      steps.seal()
      return select(next.selection, caret: next.caret)
    }
    guard !context.state.isLocked else { return }
    let value = latest, before = content
    switch action {
    case .select: break
    case .undo: undo()
    case .redo: redo()
    case .delete:
      let range = TextChange(from: before.text, to: next).range
      if before.selection.isEmpty, range.count == 1, let token = value.token(at: range.lowerBound), context.options.deletion != .whole {
        guard context.options.deletion == .revert else {
          select(range, caret: range.upperBound)
          return context.host.announce("\(token.label), \(describe(token)), selected. Press again to remove it")
        }
        let words = TokenText(token.label)
        commit(value.replacing(range, with: words), caret: range.lowerBound + words.length, .inputChange, nil)
        return
      }
      commit(value.replacing(range, with: TokenText()), caret: range.lowerBound, .inputChange, nil,
             group: before.selection.isEmpty ? "delete" : nil)
    case .insert, .paste:
      let change = TextChange(from: before.text, to: next)
      let typed = TokenText.plain(change.inserted)
      let content = action == .paste ? Self.codec(context.options).read(typed).named(name) : TokenText(typed)
      // A new word starts a new step.
      if isAfterSpace, typed.first?.isWhitespace == false { steps.seal() }
      isAfterSpace = typed.last?.isWhitespace == true
      let made = value.replacing(change.range, with: content), after = made.length - change.range.lowerBound - content.length
      let separators = context.options.separators
      if let make, typed.contains(where: separators.contains) {
        // What's pasted is a whole list, so its last one is done too.
        let tokenized = made.tokenized(at: separators, includesLast: action == .paste, make)
        // Nothing but a separator was typed, so there's nothing to change.
        if tokenized == value { return }
        commit(tokenized, caret: max(0, tokenized.length - after), action == .paste ? "paste" : .inputChange, nil)
      } else {
        commit(made, caret: change.range.lowerBound + content.length, action == .paste ? "paste" : .inputChange, nil,
               group: action == .paste ? nil : "insert")
      }
    }
  }

  /// Makes tokens of all the loose text there is. False if there was none.
  private func tokenizeRest(_ reason: ChangeReason, _ event: InputEvent?) -> Bool {
    guard let make, !context.state.isLocked,
          latest.looseText.contains(where: { !$0.isWhitespace }) else { return false }
    let made = latest.tokenized(at: context.options.separators, includesLast: true, make)
    commit(made, caret: made.length, reason, event)
    return true
  }

  fileprivate func key(_ press: KeyPress) -> Bool {
    switch press.key {
    case .enter:
      let isPlain = press.modifiers.isEmpty
      if isPlain, tokenizeRest(.inputChange, .key(press)) { return true }
      let submits = context.options.submitsOnCommandReturn ? press.modifiers == .command : isPlain
      if submits, !press.isRepeat, let submit = context.options.onSubmit {
        submit(latest)
        return true
      }
      if submits, !press.isRepeat, let form = field?.form {
        form.submit()
        return true
      }
      return isPlain && context.options.makeToken != nil
    case .character("z") where press.modifiers == .command:
      if !context.state.isLocked { undo() }
      return true
    case .character("z") where press.modifiers == [.command, .shift]:
      if !context.state.isLocked { redo() }
      return true
    default: return false
    }
  }

  /// A press on a token takes all of it.
  fileprivate func press(_ id: InputToken.ID) {
    guard !context.state.isDisabled, let offset = latest.offset(of: id) else { return }
    steps.seal()
    select(offset..<(offset + 1), caret: offset + 1)
  }

  fileprivate func focusChanged(_ input: FocusInput) {
    if !input.isFocused {
      steps.seal()
      _ = tokenizeRest(.focusOut, .focus(input))
    }
    context.store.update { $0.isFocused = input.isFocused }
    field?.focusChanged(input)
  }

  fileprivate func adjust(_ action: AccessibilityAction) -> Bool {
    guard case .setValue(let text) = action, !context.state.isLocked else { return false }
    var value = Self.codec(context.options).read(text)
    if let make { value = value.tokenized(at: context.options.separators, includesLast: true, make) }
    return setValue(value, reason: .inputChange, event: .accessibility(action))
  }

  fileprivate func describe(_ semantics: inout Semantics) {
    let state = context.state
    semantics.label = context.options.label
    semantics.placeholder = context.options.placeholder
    semantics.value = state.value.spoken
    semantics.isDisabled = state.isDisabled
    semantics.isReadOnly = state.isReadOnly
    semantics.isRequired = state.isRequired
    field?.describe(&semantics)
  }
  fileprivate func removeLabel(_ token: InputToken) -> String { context.options.removeLabel(token) }
}

@MainActor public struct TokenInputSlots {
  /// The text and the tokens in it. Render it with `ui.textEditor(_:frame:editing:attachmentWidths:)`, and in its `content` a `token`
  /// at each of the places it gives.
  public let control = Slot<TokenInputState, TokenInputApi, Void>(
    "control", role: { _ in .textArea }, focus: { $0.state.isDisabled ? .none : .tabStop },
    semantics: { part in Semantics { part.api.describe(&$0) } },
    onKey: { part, key in part.api.key(key) },
    onFocus: { part, input in part.api.focusChanged(input) },
    onAction: { part, action in part.api.adjust(action) })
  /// One token. Its key is the token's `id`. A press selects it.
  public let token = Slot<TokenInputState, TokenInputApi, Void>(
    "token", role: { _ in .group },
    semantics: { part in
      let token = part.state.value.tokens.first { $0.id == part.key }
      return Semantics {
        $0.label = token?.label
        $0.value = token.map(part.api.describe)
        $0.isBusy = token?.status == .pending
        $0.isDisabled = part.state.isDisabled
        $0.isSelected = part.state.isSelected(part.key)
      }
    },
    onPointer: { part, input in
      guard input.phase == .down, input.button == 0 else { return false }
      part.api.press(part.key)
      return true
    })
  /// The button in a token that takes it out, with the same key. It isn't there while the input is locked.
  public let remove = Slot<TokenInputState, TokenInputApi, Void>(
    "remove", role: { _ in .button }, present: { !$0.state.isLocked },
    semantics: { part in
      Semantics { $0.label = part.state.value.tokens.first { $0.id == part.key }.map(part.api.removeLabel) }
    },
    press: { part, event in part.api.removeToken(part.key, reason: .removePress, event: event) })
}

@MainActor public let tokenInput = definePrimitive(
  name: "token-input",
  state: { (options: TokenInputOptions) in
    let value = options.value.start
    return TokenInputState(value: value, selection: value.length..<value.length, caret: value.length)
  },
  sync: { (options: TokenInputOptions, state: inout TokenInputState) in
    options.value.sync(&state.value)
    let length = state.value.length
    state.selection = min(state.selection.lowerBound, length)..<min(state.selection.upperBound, length)
    state.caret = min(state.caret, length)
    state.isDisabled = options.isDisabledNow
    state.isReadOnly = options.isReadOnly
    state.isRequired = options.isRequired
  },
  api: TokenInputApi.init, slots: TokenInputSlots())
