// Ported to Swift from UI SDK (https://github.com/vercel-labs/ui at 8485a13), packages/core/src/components/pagination/{pagination,pagination-range}.ts.
// Copyright 2026 Vercel, Inc. Licensed under the Apache License, Version 2.0; see docs/zerokit/LICENSE-UI-SDK.
// Modified: rewritten in Swift for ZeroKit, as buttons: pages have no URLs here.

/// One entry of a pagination: a page, or a gap before or after the current one's neighbours.
public enum PaginationItem: Hashable, Sendable {
  case page(Int)
  case gapStart, gapEnd

  /// The pages to show. The list has one length for every page of a count, so pages never shift
  /// under the pointer, and a gap of one page shows that page.
  public static func range(page: Int, pageCount: Int, siblings: Int = 1, boundaries: Int = 1) -> [PaginationItem] {
    let around = max(0, siblings), ends = max(0, boundaries)
    guard pageCount > 0 else { return [] }
    // Both ends, the current page with its siblings, and two gaps.
    guard pageCount > 2 * ends + 2 * around + 3 else { return (1...pageCount).map(PaginationItem.page) }
    let current = min(max(page, 1), pageCount)
    // The window slides to stay clear of the ends.
    let start = min(max(current - around, ends + 2), pageCount - ends - 1 - 2 * around)
    let end = start + 2 * around
    func pages(_ range: Range<Int>) -> [PaginationItem] { range.map(PaginationItem.page) }
    return pages(1..<ends + 1) + [start > ends + 2 ? .gapStart : .page(ends + 1)] + pages(start..<end + 1)
      + [end < pageCount - ends - 1 ? .gapEnd : .page(pageCount - ends)] + pages(pageCount - ends + 1..<pageCount + 1)
  }

  /// How many pages `total` items fill. Never less than 1.
  public static func pageCount(total: Int, pageSize: Int) -> Int {
    pageSize > 0 ? max(1, (total + pageSize - 1) / pageSize) : 1
  }
}

public struct PaginationOptions {
  /// The current page, from 1.
  public var page: Control<Int>
  public var pageCount: Int
  /// How many pages show on each side of the current one.
  public var siblings = 1
  /// How many always show at each end.
  public var boundaries = 1
  public var label: String? = "Pagination"
  public var pageLabel: @MainActor (Int) -> String = { "Page \($0)" }
  public var stepLabel: @MainActor (PaginationStep) -> String = { step in
    switch step {
    case .first: "First page"
    case .previous: "Previous page"
    case .next: "Next page"
    case .last: "Last page"
    }
  }
  /// Every part does nothing. `api` still pages.
  public var isDisabled = false
  public init(_ page: Control<Int> = Control(initial: 1), pageCount: Int,
              _ configure: (inout PaginationOptions) -> Void = { _ in }) {
    self.page = page
    self.pageCount = pageCount
    configure(&self)
  }
}

public enum PaginationStep: String, CaseIterable, Sendable {
  case first, previous, next, last
  fileprivate var reason: ChangeReason { ChangeReason(rawValue: "\(rawValue)-press") }
}

public struct PaginationState: Equatable {
  /// The page asked for. It's kept past the last page, so it returns when the pages do.
  fileprivate var wanted: Int
  public var page: Int { min(max(wanted, 1), pageCount) }
  public fileprivate(set) var pageCount = 1
  public fileprivate(set) var siblings = 1
  public fileprivate(set) var boundaries = 1
  public fileprivate(set) var isDisabled = false

  /// What to show, in order.
  public var items: [PaginationItem] {
    PaginationItem.range(page: page, pageCount: pageCount, siblings: siblings, boundaries: boundaries)
  }
  /// Where a step goes, or nil at its end.
  public func target(_ step: PaginationStep) -> Int? {
    switch step {
    case .first: page == 1 ? nil : 1
    case .previous: page == 1 ? nil : page - 1
    case .next: page == pageCount ? nil : page + 1
    case .last: page == pageCount ? nil : pageCount
    }
  }
}

@MainActor public final class PaginationApi {
  private let context: PrimitiveContext<PaginationOptions, PaginationState>
  init(_ context: PrimitiveContext<PaginationOptions, PaginationState>) { self.context = context }

  public var page: Int { context.state.page }
  /// Goes to a page, clamped. Returns false when that was canceled or it's there already.
  @discardableResult public func setPage(_ page: Int, reason: ChangeReason = .imperative, event: InputEvent? = nil) -> Bool {
    let target = min(max(page, 1), context.state.pageCount)
    return context.change(\.wanted, \.page, to: target, reason: reason, event: event)
  }
  /// Returns false at the end it goes to.
  @discardableResult public func go(_ step: PaginationStep, reason: ChangeReason = .imperative,
                                    event: InputEvent? = nil) -> Bool {
    latestState.target(step).map { setPage($0, reason: reason, event: event) } ?? false
  }
  private var latestState: PaginationState {
    var state = context.state
    state.wanted = context.latest(\.wanted)
    return state
  }
  fileprivate var options: PaginationOptions { context.options }
}

@MainActor public struct PaginationSlots {
  public typealias Part = Slot<PaginationState, PaginationApi, Void>
  public let root = Part("root", role: { _ in .navigation }, semantics: { part in
    Semantics { $0.label = part.api.options.label }
  })
  public let list = Part("list", role: { _ in .list })
  /// A page button. Its key is the page's number.
  public let page = Part(
    "page", role: { _ in .button }, focus: { _ in .tabStop },
    semantics: { part in
      Semantics {
        $0.label = Int(part.key).map(part.api.options.pageLabel)
        $0.isSelected = Int(part.key) == part.state.page
        $0.isDisabled = part.state.isDisabled
      }
    },
    press: { part, event in
      if let page = Int(part.key) { part.api.setPage(page, reason: .itemPress, event: event) }
    })
  /// A step button. Its key is the step's `rawValue`. It stays focusable at its end.
  public let step = Part(
    "step", role: { _ in .button }, focus: { _ in .tabStop },
    semantics: { part in
      let step = PaginationStep(rawValue: part.key)
      return Semantics {
        $0.label = step.map(part.api.options.stepLabel)
        $0.isDisabled = part.state.isDisabled || step.flatMap(part.state.target) == nil
      }
    },
    press: { part, event in
      if let step = PaginationStep(rawValue: part.key) { part.api.go(step, reason: step.reason, event: event) }
    })
  /// A gap's look. The pages on each side say which there are.
  public let ellipsis = Part("ellipsis", semantics: { _ in Semantics { $0.isHidden = true } })
}

@MainActor public let pagination = definePrimitive(
  name: "pagination",
  state: { PaginationState(wanted: $0.page.start) },
  sync: { (options: PaginationOptions, state: inout PaginationState) in
    options.page.sync(&state.wanted)
    state.pageCount = max(1, options.pageCount)
    state.siblings = options.siblings
    state.boundaries = options.boundaries
    state.isDisabled = options.isDisabled
  },
  api: PaginationApi.init, slots: PaginationSlots())
