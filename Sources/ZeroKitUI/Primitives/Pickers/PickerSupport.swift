// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/foundation/lists/{listbox-parts,listbox-search,listbox-select-all,listbox-value}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit. macOS has no live regions, so result counts are always announced, whatever parts are on screen.

import CoreGraphics
import Foundation

/// Where the options of a picker come from now.
public enum PickerStatus: Sendable, Hashable {
  case idle, loading
  /// The last load failed, so reaching the end asks for it again.
  case failed
}

/// What a picker says to VoiceOver when nothing on screen has focus to say it.
public enum PickerAnnouncement: Sendable, Hashable {
  /// Typing paused, or what was loading arrived.
  case results(count: Int, query: String, isLoading: Bool)
  /// A chosen value was removed, like a chip.
  case removed(label: String)

  /// The English wording, used unless `announcement` gives another.
  public var message: String {
    switch self {
    case .removed(let label): "\(label) removed"
    case .results(_, _, true): "Loading"
    case .results(0, _, _): "No results"
    case .results(1, _, _): "1 result"
    case .results(let count, _, _): "\(count) results"
    }
  }
}

/// The keys of the options a picker adds around the data. Render them with the `item` slot.
public enum PickerKey {
  /// Selects everything that matches, or nothing once it all is.
  public static let selectAll = "\u{0}select-all"
  /// Makes an option from the text of a combobox.
  public static let create = "\u{0}create"
  static func isAdded(_ key: String) -> Bool { key.hasPrefix("\u{0}") }
}

extension ListFilter {
  /// Options that have the query's letters in order, the best match first.
  @MainActor public static let fuzzy = ListFilter(id: "fuzzy") { (item: ListItem, query: String) -> Double in
    fuzzyScore(label: item.label, keywords: item.keywords, query)
  }
  /// How it marks matches. Nil for one that can't say, like an app's own.
  var matchMode: MatchMode? {
    switch id {
    case "contains": .contains
    case "startsWith": .startsWith
    case "fuzzy": .fuzzy
    default: nil
    }
  }
}

/// What select, combobox and command have in common: options to render, and the highlight in them.
@MainActor public protocol PickerApi: AnyObject {
  /// The options to render, the highlight, and what matches.
  var listbox: Listbox { get }
  /// What the options are filtered by now.
  var filterQuery: String { get }
  var filter: ListFilter { get }
  var status: PickerStatus { get }
  /// Whether the options are on screen and take input.
  var isListOpen: Bool { get }
  var allowsMultiple: Bool { get }
  func isSelected(_ key: String) -> Bool
  /// What a press on an option does.
  func choose(_ key: String, event: InputEvent?)
  /// The highlight goes where the pointer moves. Touch never highlights, since a finger scrolling
  /// past isn't choosing.
  func hover(_ key: String, _ input: PointerInput)
  /// The end of the list came into view, so more can load. The highlight reaching it does the same.
  func reachedEnd()
}

extension PickerApi {
  /// The options to render: headings, separators and options that match.
  public var entries: [ListEntry] { listbox.entries }
  public func isHighlighted(_ key: String) -> Bool { listbox.highlighted == key }
  /// Nothing matches, and nothing is on its way.
  public var isEmpty: Bool { listbox.count == 0 && status != .loading }
  /// An option's label in pieces, each marked when typing matched it.
  public func segments(for key: String) -> [MatchSegment] {
    let label = listbox.item(key)?.label ?? key
    let query = PickerKey.isAdded(key) ? "" : filterQuery
    guard !query.isEmpty, let mode = filter.matchMode else { return [MatchSegment(label, isMatch: false)] }
    return matchSegments(label, matchRanges(label, query, mode))
  }
  /// "3 results", for a status line.
  public var statusText: String {
    PickerAnnouncement.results(count: listbox.count, query: filterQuery, isLoading: status == .loading).message
  }
}

extension Listbox {
  /// The first option from the data that can be highlighted, past any added around it.
  var firstMatch: String? { matches.first { !$0.isDisabled }?.key }
  var lastMatch: String? { matches.last { !$0.isDisabled }?.key }
}

/// Labels by key, also of options the list doesn't show now.
@MainActor final class PickerLabels {
  private var source: [ListEntry] = []
  private var labels: [String: String] = [:]

  func label(of key: String, in items: [ListEntry], _ listbox: Listbox) -> String {
    if items != source {
      source = items
      labels = Dictionary(items.allItems.map { ($0.key, $0.label) }, uniquingKeysWith: { first, _ in first })
    }
    return labels[key] ?? listbox.item(key)?.label ?? key
  }
  static func label(of key: String, in items: [ListEntry]) -> String { items.allItems.first { $0.key == key }?.label ?? key }
}

/// Asks for more once the end is reached, once for each length and query of the list.
@MainActor final class PickerPages {
  private var asked: (count: Int, query: String)?
  func reached(count: Int, query: String, status: PickerStatus, load: (@MainActor () -> Void)?) {
    guard let load, status != .loading else { return }
    if let asked, asked == (count, query), status != .failed { return }
    asked = (count, query)
    load()
  }
}

/// Says how many options match once typing pauses. Results that were loading are said when they arrive.
@MainActor final class PickerAnnouncer {
  static let delay = 0.5
  private unowned let host: any UIHost
  private unowned let api: any PickerApi
  private let wording: @MainActor () -> (@MainActor (PickerAnnouncement) -> String?)?
  private var timer: Cleanup?
  private var query: String
  private var wasLoading: Bool
  private var isWaiting = false

  init(_ api: any PickerApi, host: any UIHost, wording: @escaping @MainActor () -> (@MainActor (PickerAnnouncement) -> String?)?) {
    self.api = api
    self.host = host
    self.wording = wording
    query = api.filterQuery
    wasLoading = api.status == .loading
  }

  /// Call it after the state or the options changed.
  func update() {
    let isLoading = api.status == .loading
    let hasArrived = wasLoading && !isLoading && isWaiting
    let hasTyped = api.filterQuery != query
    query = api.filterQuery
    wasLoading = isLoading
    guard hasTyped || hasArrived else { return }
    timer?()
    timer = host.after(Self.delay) { [weak self] in self?.sayResults() }
  }
  func stop() {
    timer?()
    timer = nil
  }

  private func sayResults() {
    timer = nil
    // An empty field shows everything, or suggestions, which aren't results to count.
    guard api.isListOpen, !api.filterQuery.trimmingCharacters(in: .whitespaces).isEmpty else { return }
    isWaiting = api.status == .loading
    say(.results(count: api.listbox.count, query: api.filterQuery, isLoading: isWaiting))
  }
  func say(_ change: PickerAnnouncement) {
    let message = wording().map { $0(change) } ?? change.message
    if let message, !message.isEmpty { host.announce(message) }
  }
}

/// "Select all" over what matches: what it shows, and what a press on it leaves selected.
@MainActor enum PickerSelectAll {
  static func state(_ listbox: Listbox, _ selected: [String], limit: Int?) -> (checked: CheckedState, isDisabled: Bool) {
    let keys = listbox.selectableKeys()
    let chosen = Set(selected)
    let count = keys.count { chosen.contains($0) }
    let fits = limit.map { selected.count + keys.count - count <= $0 } ?? true
    let isAll = !keys.isEmpty && count == keys.count
    return (isAll ? .on : count > 0 ? .mixed : .off, keys.isEmpty || !isAll && !fits)
  }
  static func toggled(_ listbox: Listbox, _ selected: [String], limit: Int?) -> [String]? {
    guard !state(listbox, selected, limit: limit).isDisabled else { return nil }
    let keys = listbox.selectableKeys()
    // Their labels outlive the list, for chips and the trigger.
    for key in keys { if let item = listbox.item(key) { listbox.remember(item) } }
    return SelectionMath.togglingAll(keys, in: selected)
  }
}

/// A picker that opens from a part that keeps focus.
@MainActor protocol PickerPopupApi: PopupApi, PickerApi {
  var label: String? { get }
  /// Focus goes back to where typing goes.
  func focusField()
}

/// The parts of the list, one builder each.
@MainActor enum PickerParts<State: Equatable, Api: PickerApi> {
  typealias Part = Slot<State, Api, Void>

  static func item() -> Part {
    Slot(
      "item", role: { _ in .option },
      semantics: { part in
        var semantics = part.api.listbox.semantics(for: part.key)
        semantics.isSelected = part.api.isSelected(part.key)
        if !part.api.listbox.canChoose(part.key) { semantics.isDisabled = true }
        return semantics
      },
      press: { part, event in part.api.choose(part.key, event: event) },
      onPointer: { part, input in
        if input.phase == .move { part.api.hover(part.key, input) }
        return false
      },
      bind: { $0.api.listbox.bind($0.key) })
  }

  /// The check in an option, by the option's key.
  static func indicator() -> Part {
    Slot("indicator", present: { $0.api.isSelected($0.key) }, semantics: { _ in Semantics { $0.isHidden = true } })
  }

  static func group() -> Part {
    Slot("group", role: { _ in .group }, semantics: { part in Semantics { $0.labelledBy = part.ref("groupLabel", part.key) } })
  }
  static func groupLabel() -> Part {
    Slot("groupLabel", role: { _ in .text }, semantics: { part in
      Semantics {
        for case .group(let group) in part.api.entries where group.key == part.key { $0.label = group.label }
      }
    })
  }
  static func separator() -> Part { Slot("separator", semantics: { _ in Semantics { $0.isHidden = true } }) }

  /// Shown while nothing matches.
  static func empty() -> Part { Slot("empty", role: { _ in .text }, present: { $0.api.isEmpty }) }
  /// Says how many options match.
  static func status() -> Part {
    Slot("status", role: { _ in .status }, semantics: { part in Semantics { $0.label = part.api.statusText } })
  }

  static func describe(_ semantics: inout Semantics, _ api: Api) {
    semantics.isMultiselectable = api.allowsMultiple
    semantics.isBusy = api.status == .loading
  }
}

extension PickerParts where State: PopupStateProviding, Api: PickerPopupApi {
  /// The popup. It's the listbox itself, unless a `list` part inside it is, beside a search field.
  static func content() -> Part {
    var slot = PopupSlots<State, Api>.content()
    let (semantics, bind) = (slot.semantics, slot.bind)
    slot.role = { $0.shown("list") == nil ? .listbox : .group }
    // A press inside it that lands on nothing else would take focus from the field, so it hands it back.
    slot.focus = { _ in .programmatic }
    slot.onFocus = { part, input in if input.isFocused { part.api.focusField() } }
    slot.semantics = { part in
      var result = semantics(part)
      if part.api.popup.options.label == nil, let label = part.api.label {
        result.label = label
        result.labelledBy = nil
      }
      if part.shown("list") == nil { describe(&result, part.api) }
      return result
    }
    slot.bind = { part in
      let (host, api) = (part.host, part.api)
      // Options are in the tree by then. It opens with the highlighted one in view.
      _ = host.after(0) { [weak host, weak api] in
        if let active = api?.listbox.activeDescendant { host?.reveal(active) }
      }
      return bind?(part)
    }
    return slot
  }

  /// The options, when the popup holds more than them.
  static func list() -> Part {
    Slot("list", role: { _ in .listbox }, semantics: { part in
      Semantics {
        $0.label = part.api.label
        if $0.label == nil { $0.labelledBy = part.api.popup.triggerRef }
        describe(&$0, part.api)
      }
    })
  }

  /// Names the field. A press on it focuses that.
  static func label() -> Part {
    Slot("label", role: { _ in .text }, semantics: { part in Semantics { $0.label = part.api.label } },
         press: { part, _ in part.api.focusField() })
  }
}
