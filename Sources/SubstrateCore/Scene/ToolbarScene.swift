import CoreGraphics
import ZeroKitCore

/// Draws the toolbar under the hero: layout toggle, filter, and the search field. The search field
/// is M1's one glass panel and one real text field.
@MainActor
struct ToolbarScene {
  let layout: PageLayout
  let selectedLayout: LayoutMode
  /// The toggle indicator's position in items (animates between whole numbers).
  let indicatorPosition: CGFloat
  let filterBar: FilterBarMotion
  /// 0 … 1 as the filter menu covers its button.
  let filterCovered: Float
  let hover: HoverFades
  let appearance: Appearance
  var controls: PageControls?
  /// The filter menu is open, so its button is the menu's first row.
  var isFilterOpen = false

  /// `.view-toggle [data-slot="segmented-control-item"]`.
  nonisolated static var toggleItemWidth: CGFloat { AppTokens.LayoutToggle.item.cg }
  /// `.search-field`: 10 pt padding, a 14 pt icon, an 8 pt gap, then the input.
  static var searchPadding: CGFloat { AppTokens.SearchField.padding.cg }
  static let searchIconWidth: CGFloat = 14
  static var searchIconGap: CGFloat { AppTokens.SearchField.iconGap.cg }
  static let searchPlaceholder = "Search name, email, amount or ID"

  private typealias M = PeriodBarMetrics

  /// The toolbar sticks over the list, so it draws a layer above it: within a layer ZeroKit draws
  /// every rect before any text, so a fill on the list's layer couldn't cover the rows' text.
  static let layer: RenderLayer = .cards

  func draw(in ctx: RenderContext) {
    drawBackground(ctx)
    Self.drawViewToggle(ctx, in: layout.viewToggle, selected: selectedLayout, indicatorPosition: indicatorPosition,
                        appearance: appearance, layer: Self.layer, controls: controls)
    var bar = FilterBarScene(bar: layout.filter, motion: filterBar, hover: hover, appearance: appearance, layer: Self.layer,
                             covered: filterCovered, controls: controls)
    if let controls {
      bar.menuButton = { [isFilterOpen] frame, label in
        if !isFilterOpen { controls.filterMenu(ctx, frame: frame, label: label) }
      }
    }
    bar.draw(in: ctx)
    controls?.search?.draw(ctx, field: layout.search)
  }

  /// `.toolbar`'s fill: solid canvas down to the controls' bottom edge, then fading out over the
  /// 32 pt below, so the list scrolls away beneath it.
  private func drawBackground(_ ctx: RenderContext) {
    let bar = layout.toolbar
    let solid = bar.height - PageLayout.toolbarFade
    ctx.addRect(CGRect(x: bar.minX, y: bar.minY, width: bar.width, height: solid), fill: Theme.canvas,
                layer: Self.layer)
    var clear = Theme.canvas
    clear.w = 0
    ctx.addRect(CGRect(x: bar.minX, y: bar.minY + solid, width: bar.width, height: PageLayout.toolbarFade),
                fill: Theme.canvas, fillBottom: clear, gradientAxis: 0, layer: Self.layer)
  }

  /// The layout toggle, in `toggle`.
  static func drawViewToggle(_ ctx: RenderContext, in toggle: CGRect, selected: LayoutMode, indicatorPosition: CGFloat,
                             appearance: Appearance, layer: RenderLayer, controls: PageControls? = nil) {
    let trayLayer = Chrome.tray(ctx, toggle, surface: appearance.buttons, glass: .layoutTray, layer: layer)
    func item(_ position: CGFloat) -> CGRect {
      CGRect(x: toggle.minX + M.inset + position * Self.toggleItemWidth, y: toggle.minY + M.pillTop,
             width: Self.toggleItemWidth, height: M.pillHeight)
    }
    let iconLayer = Chrome.buttonFace(ctx, item(indicatorPosition), surface: appearance.buttons, glass: .layoutIndicator, layer: layer)
    let icons: [LayoutMode: Icon] = [.list: .list, .grid: .grid, .timeline: .timeline]
    for mode in LayoutMode.allCases {
      let rect = item(CGFloat(mode.rawValue))
      // `.view-toggle svg`: ink at 50%, 80% when checked.
      ctx.draw(icons[mode] ?? .list, center: CGPoint(x: rect.midX, y: rect.midY), color: Theme.ink,
               opacity: Float(mode == selected ? AppTokens.LayoutToggle.selectedInk.value : AppTokens.LayoutToggle.ink.value), layer: iconLayer)
    }
    controls?.layoutToggle(ctx, bounds: toggle, items: LayoutMode.allCases.map { ($0, item(CGFloat($0.rawValue))) },
                           selected: selected, layer: trayLayer)
  }

}
