import CoreGraphics
import ZeroKitCore

/// The web app's icons (`src/icons.tsx`, exported to `Resources/Icons` by `tools/export-icons.mjs`).
/// They are drawn through ZeroKit's symbol path under a `substrate.icon.` name, which the host's
/// rasterizer turns into the SVG; the renderer tints them like any symbol.
public enum Icon: Sendable {
  case list, grid, timeline, filter, search, chevronDown, chevronLeft, chevronRight, newInvoice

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
    }
  }

  public var symbolName: String {
    Self.symbolPrefix + fileName + (self == .chevronRight ? Self.turnedSuffix : "")
  }
}

extension RenderContext {
  /// Draws `icon` centred on `center`.
  func draw(_ icon: Icon, center: CGPoint, color: SIMD4<Float>, opacity: Float = 1, layer: RenderLayer = .baseChrome) {
    drawSymbol(icon.symbolName, centerXPt: Float(center.x), centerYPt: Float(center.y), pointSize: icon.size,
               color: color, opacity: opacity, layer: layer)
  }
}
