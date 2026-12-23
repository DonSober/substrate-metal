// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/command/command-api.ts and foundation/lists/autocomplete-core.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. A page changes together with its text, so the highlight moves once.

import CoreGraphics
import Foundation

@MainActor public final class CommandApi: PickerApi {
  private typealias Context = PrimitiveContext<CommandOptions, CommandState>
  private typealias Cause = (reason: ChangeReason, event: InputEvent?)

  private let context: Context
  private let loading = PickerPages()
  /// The commands of the current page. Built again when the options or the page change, since
  /// commands hold functions and can't be compared.
  private var level: [CommandEntry] = []
  private var listed: [ListEntry] = []
  private var emptyListed: [ListEntry]?
  /// Why the highlight moves next. The list itself only drops one whose command left.
  private var cause: Cause?
  /// Why the text or the page changes, for the highlight that follows.
  private var asking: Cause?
  /// The page and the text change together, and the highlight after both.
  private var isTurningPage = false
  /// The text or page changed since the options last did, so new options start at the best match too.
  private var isFresh = false
  private var isDestroyed = false

  public private(set) lazy var listbox = Listbox(host: context.host, .init(
    items: { [unowned self] in
      state.pages.isEmpty && state.query.trimmingCharacters(in: .whitespaces).isEmpty ? emptyListed ?? listed : listed
    },
    query: { [unowned self] in state.query }, filter: { [unowned self] in filter },
    highlight: StateLink(get: { [unowned self] in state.highlighted }, set: { [unowned self] in moved(to: $0) }),
    focus: { .virtual }, loops: { [unowned self] in options.loops },
    part: { [unowned self] in context.ref("item", $0) },
    onHighlight: { [unowned self] in options.onHighlight?($0, $1) }, onEnd: { [unowned self] in reachedEnd() }))
  private lazy var announcer = PickerAnnouncer(self, host: context.host) { [unowned self] in options.announcement }
  private lazy var pending = PopupPendingAnnouncer(host: context.host) { [unowned self] in options.pendingAnnouncement }

  init(_ context: PrimitiveContext<CommandOptions, CommandState>) {
    self.context = context
    build()
    _ = announcer
    // What it starts with is a default, not a change.
    if context.state.highlighted == nil, options.autoHighlights, !options.highlight.isControlled {
      context.store.update { $0.highlighted = listbox.firstMatch }
    }
    context.onDestroy(context.store.subscribe { [weak self] in self?.changed($0, $1) })
    context.onOptions { [weak self] _ in self?.optionsChanged() }
    context.onDestroy { [weak self] in
      self?.isDestroyed = true
      self?.announcer.stop()
      self?.pending.set(false)
    }
    if let registry = options.shortcuts {
      context.onDestroy(registry.register({ [weak self] in self?.shortcuts.map(\.shortcut) ?? [] },
                                          options: .init(layer: context.ref("root"))) { [weak self] input in
        guard let found = self?.shortcuts.first(where: { $0.shortcut.matches(input) }) else { return }
        self?.run(found.key, reason: .shortcut, event: .key(input))
      })
    }
  }

  private var state: CommandState { context.state }
  private var options: CommandOptions { context.options }

  // MARK: For callers

  /// What the field shows.
  public var text: String { state.query }
  public var label: String? { options.label }
  public var placeholder: String? { options.placeholder }
  /// The command whose page shows, for a title or a way back. Nil on the first page.
  public var page: CommandItem? { state.page.flatMap(command) }
  /// A command by key, on any page.
  public func command(_ key: String) -> CommandItem? {
    Self.find(key, in: options.commands) ?? options.emptyCommands.flatMap { Self.find(key, in: $0) }
  }
  /// A command's keys as they're shown, like "⇧⌘P".
  public func shortcut(of key: String) -> String? { command(key)?.shortcut.map(formatShortcut) }
  @discardableResult public func focus() -> Bool { context.host.focus(context.ref("input")) }

  @discardableResult public func setQuery(_ query: String, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    asked(reason, event) { context.change(\.query, \.query, to: query, reason: reason, event: event) }
  }
  /// The editor's text changed. Returns false when that was refused; the editor then goes back to `text`.
  @discardableResult public func setText(_ text: String, event: InputEvent? = nil) -> Bool {
    text == state.query || setQuery(text, reason: .inputChange, event: event)
  }
  @discardableResult public func setHighlight(_ key: String?, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    move(to: key, reason, event)
    return state.highlighted == key
  }
  /// Opens the page of a command, with an empty field.
  @discardableResult public func push(_ page: String, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    turn(to: context.latest(\.pages) + [page], queries: state.queries + [state.query], query: "", reason, event)
  }
  /// Goes back a page, to the text that was there.
  @discardableResult public func pop(reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    guard !state.pages.isEmpty else { return false }
    return turn(to: state.pages.dropLast(), queries: state.queries.dropLast(), query: state.queries.last ?? "", reason, event)
  }

  /// Runs a command as Enter or a press does, the highlighted one when nil: its `onSelect`, then its
  /// page or `onAction`.
  public func run(_ key: String? = nil, reason: ChangeReason = .itemPress, event: InputEvent? = nil) {
    guard let key = key ?? listbox.highlighted, let command = command(key), !command.isDisabled,
          !state.pending.contains(key) else { return }
    context.store.update { $0.failures[key] = nil }
    let selection = MenuSelection(event: event)
    command.onSelect?(selection)
    if !selection.isCanceled {
      if command.page != nil { push(key, reason: reason, event: event) } else { options.onAction?(key, selection) }
    }
    guard !selection.actions.isEmpty else { return }
    context.store.update { $0.pending.insert(key) }
    pending.set(true)
    var left = selection.actions.count
    var failure: PopupActionFailure?
    for action in selection.actions {
      runPopupAction(action) { [weak self] failed in
        left -= 1
        failure = failure ?? failed
        guard left == 0, let self, !isDestroyed else { return }
        context.store.update {
          $0.pending.remove(key)
          $0.failures[key] = failure
        }
        pending.set(!state.pending.isEmpty)
      }
    }
  }

  // MARK: PickerApi

  public var filterQuery: String { state.query }
  public var filter: ListFilter { options.filter }
  public var status: PickerStatus { options.status }
  public var isListOpen: Bool { true }
  public var allowsMultiple: Bool { false }
  public func isSelected(_ key: String) -> Bool { false }
  public func choose(_ key: String, event: InputEvent? = nil) { run(key, event: event) }
  public func hover(_ key: String, _ input: PointerInput) {
    caused(by: (.itemHover, .pointer(input))) { listbox.hover(key, input) }
  }
  public func reachedEnd() {
    loading.reached(count: listbox.count, query: state.query, status: status, load: options.onLoadMore)
  }

  // MARK: Pages

  private func build() {
    var level: [CommandEntry]? = options.commands
    for page in state.pages { level = level?.flatMap(\.items).first { $0.key == page }?.page }
    self.level = level ?? []
    listed = self.level.map(\.listed)
    emptyListed = options.emptyCommands?.map(\.listed)
  }

  private static func find(_ key: String, in entries: [CommandEntry]) -> CommandItem? {
    for item in entries.flatMap(\.items) {
      if item.key == key { return item }
      if let page = item.page, let found = find(key, in: page) { return found }
    }
    return nil
  }

  private func turn(to pages: [String], queries: [String], query: String, _ reason: ChangeReason, _ event: InputEvent?) -> Bool {
    asked(reason, event) {
      isTurningPage = true
      let isDone = context.change(\.pages, \.pages, to: pages, reason: reason, event: event)
      if isDone {
        context.store.update { $0.queries = queries }
        context.change(\.query, \.query, to: query, reason: reason, event: event)
      }
      isTurningPage = false
      if isDone { settle(isFresh: true, (reason, event)) }
      return isDone
    }
  }

  // MARK: Highlight

  private func asked(_ reason: ChangeReason, _ event: InputEvent?, _ body: () -> Bool) -> Bool {
    let outer = asking
    asking = (reason, event)
    defer {
      asking = outer
      isFresh = false
    }
    return body()
  }
  private func caused(by cause: Cause, _ body: () -> Void) {
    let outer = self.cause
    self.cause = cause
    body()
    self.cause = outer
  }
  private func moved(to key: String?) {
    let (reason, event) = cause ?? (.itemRemoved, nil)
    context.change(\.highlighted, \.highlight, to: key, reason: reason, event: event)
  }
  private func move(to key: String?, _ reason: ChangeReason, _ event: InputEvent?) {
    guard key != state.highlighted else { return }
    caused(by: (reason, event)) { listbox.highlight(key, event: event) }
  }

  /// After what's listed changed. New text highlights its best match; otherwise the same command
  /// stays while it's still there.
  private func settle(isFresh: Bool, _ why: Cause) {
    let best = options.autoHighlights ? listbox.firstMatch : nil
    move(to: isFresh && options.autoHighlights ? best : listbox.highlighted ?? best, why.reason, why.event)
  }

  private func changed(_ old: CommandState, _ new: CommandState) {
    if old.pages != new.pages {
      // The app can set pages itself, and then there's no text to go back to.
      if new.queries.count > new.pages.count { context.store.update { $0.queries = Array($0.queries.prefix($0.pages.count)) } }
      build()
    }
    if old.pages != new.pages || old.query != new.query, !isTurningPage {
      isFresh = true
      settle(isFresh: true, asking ?? (.imperative, nil))
    }
    announcer.update()
  }

  private func optionsChanged() {
    build()
    settle(isFresh: isFresh, asking ?? (isFresh ? .imperative : .itemRemoved, nil))
    isFresh = false
    announcer.update()
  }

  // MARK: Keys

  /// Keys in the field. Returns false for those that edit it.
  func key(_ input: KeyPress) -> Bool {
    let event = InputEvent.key(input)
    if !(input.key == .up && input.modifiers.contains(.option)), let step = Listbox.step(for: input) {
      if let target = listbox.target(of: step) { move(to: target, .listNavigation, event) }
      return true
    }
    switch input.key {
    case .enter:
      // One with modifiers that is a command's shortcut is left to that.
      if !input.modifiers.isEmpty, options.shortcuts != nil, shortcuts.contains(where: { $0.shortcut.matches(input) }) { return false }
      if !input.isRepeat { run(event: event) }
      return true
    case .escape:
      // One thing at a time: the text, then a page. With neither it's left to a dialog around it.
      guard !state.query.isEmpty || !state.pages.isEmpty else { return false }
      if state.query.isEmpty { pop(reason: .escapeKey, event: event) } else { setQuery("", reason: .escapeKey, event: event) }
      return true
    case .backspace:
      guard state.query.isEmpty, !state.pages.isEmpty else { return false }
      pop(reason: Self.back, event: event)
      return true
    default: return false
    }
  }
  /// Backspace in an empty field went back a page.
  public static let back: ChangeReason = "back"

  private var shortcuts: [(key: String, shortcut: Shortcut)] {
    func all(_ entries: [CommandEntry]) -> [CommandItem] { entries.flatMap(\.items).flatMap { [$0] + all($0.page ?? []) } }
    return all(options.commands).filter { !$0.isDisabled }.flatMap { item in
      Shortcut.parse(item.shortcut ?? "").map { (item.key, $0) }
    }
  }
}
