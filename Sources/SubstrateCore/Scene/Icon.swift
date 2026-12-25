import CoreGraphics
import ZeroKitCore

/// The web app's icons (`src/icons.tsx`, exported to `Resources/Icons` by `tools/export-icons.mjs`).
/// They are drawn through ZeroKit's symbol path under a `substrate.icon.` name, which the host's
/// rasterizer turns into the SVG; the renderer tints them like any symbol.
public enum Icon: Sendable {
  case list, grid, timeline, filter, search, chevronDown, chevronLeft, chevronRight, newInvoice
  case nav(NavItem)
  /// The table's status icons, by tone.
  case status(Doc.Tone)
  case more, check, chevronDownSmall, sortArrow, sortClear
  /// The selection bar's agent and clear buttons.
  case agent, closeSmall
  /// The toolbar's filter chips: remove one, clear them all, add another.
  case closeTiny, clearFilters, plus

  /// Prefix of the symbol names the host's icon rasterizer answers.
  public static let symbolPrefix = "substrate.icon."
  /// Suffix asking for the icon turned half a turn (the web rotates the left chevron for "next").
  public static let turnedSuffix = ".turned"

  /// The SVG's file name in `Resources/Icons`.
  public var fileName: String {
    switch self {
    case .list: "List"
    case .grid: "Grid"
    case .timeline: "Timeline"
    case .filter: "Filter"
    case .search: "Search"
    case .chevronDown: "ChevronDown"
    case .chevronLeft, .chevronRight: "ChevronLeft"
    case .newInvoice: "NewInvoice"
    case .nav(.designSystem): "DesignSystem"
    case .nav(let item): item.label
    case .status(let tone):
      switch tone {
      case .due: "Overdue"
      case .sent: "Sent"
      case .partial: "Partial"
      case .paid: "Paid"
      case .draft: "Draft"
      case .void: "Voided"
      }
    case .more: "More"
    case .check: "Check"
    case .chevronDownSmall: "ChevronDownSmall"
    case .sortArrow: "SortArrow"
    case .sortClear: "SortClear"
    case .agent: "Agent"
    case .closeSmall: "CloseSmall"
    case .closeTiny: "CloseTiny"
    case .clearFilters: "ClearFilters"
    case .plus: "Plus"
    }
  }

  /// The longest side in points, as the web's CSS draws it (or the SVG's own size).
  public var size: CGFloat {
    switch self {
    case .list, .grid, .timeline: 16 // `.view-toggle svg`
    case .filter: 18 // `.filter-button-face svg`
    case .search, .newInvoice: 14
    case .chevronDown: 9 // 8 × 9
    case .chevronLeft, .chevronRight: 16
    // The rail icons' own view boxes (longest side).
    case .nav(let item):
      switch item {
      case .home, .products: 16.8333
      case .payments: 17.1152
      case .inbox, .clients, .bills: 17.6667
      case .invoices: 17.6671
      case .designSystem: 17
      }
    case .status: 16
    case .more, .sortClear: 15
    case .check: 9 // `.card-check svg`: 9 × 7
    case .chevronDownSmall: 14
    case .sortArrow: 15
    case .agent, .closeSmall: 16
    case .closeTiny, .clearFilters: 14
    case .plus: 12
    }
  }

  public var symbolName: String {
    if case .chevronRight = self { return Self.symbolPrefix + fileName + Self.turnedSuffix }
    return Self.symbolPrefix + fileName
  }

  var symbol: Symbol { Symbol(symbolName, size: size) }
}

extension RenderContext {
  /// Draws `icon` centred on `center`.
  func draw(_ icon: Icon, center: CGPoint, color: SIMD4<Float>, opacity: Float = 1, clip: CGRect? = nil,
            layer: RenderLayer = .baseChrome) {
    draw(icon.symbol, center: center, color: color, opacity: opacity, clip: clip, layer: layer)
  }
}
