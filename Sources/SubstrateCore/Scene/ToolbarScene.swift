import CoreGraphics
import ZeroKitCore

/// Draws the toolbar under the hero: layout toggle, filter, and the search field. The search field
/// is one real text field.
@MainActor
struct ToolbarScene {
  let layout: PageLayout
  let selectedLayout: LayoutMode
  /// The toggle indicator's position in items (animates between whole numbers).
  let indicatorPosition: CGFloat
  let filterBar: FilterBarMotion
  /// 0 … 1 as the filter menu covers its button.
  let filterCovered: Float
  let appearance: Appearance
  var controls: PageControls?
  /// The filter menu is open, so its button is the menu's first row.
  var isFilterOpen = false

  static let searchPlaceholder = "Search name, email, amount or ID"

  /// The toolbar sticks over the list, so it draws a layer above it: within a layer ZeroKit draws
  /// every rect before any text, so a fill on the list's layer couldn't cover the rows' text.
  static let layer: RenderLayer = .cards

  func draw(in ctx: RenderContext) {
    drawBackground(ctx)
    Self.drawViewToggle(ctx, in: layout.viewToggle, selected: selectedLayout, indicatorPosition: indicatorPosition,
                        appearance: appearance, layer: Self.layer, controls: controls)
    var bar = FilterBarScene(bar: layout.filter, motion: filterBar, appearance: appearance, layer: Self.layer,
                             covered: filterCovered, controls: controls)
    if let controls {
      bar.menuButton = { [isFilterOpen] frame, label in
        if !isFilterOpen { controls.filterMenu(ctx, frame: frame, label: label) }
      }
    }
    bar.draw(in: ctx)
    controls?.search?.draw(ctx, field: layout.search, appearance.buttons.finish, layer: Self.layer)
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

  /// The layout toggle. Its one raised pill slides to the layout picked, `indicatorPosition` items along.
  nonisolated static func viewToggle(selected: LayoutMode, indicatorPosition: CGFloat) -> Tray {
    let icons: [LayoutMode: Icon] = [.list: .list, .grid: .grid, .timeline: .timeline]
    return Tray(LayoutMode.allCases.map { mode in
      .pill(icons[mode] ?? .list, id: HitID.layout(mode), style: mode == selected ? AppTokens.States.pillIcon : AppTokens.States.unpicked,
            isRaised: false)
    }, slide: indicatorPosition)
  }

  static func drawViewToggle(_ ctx: RenderContext, in toggle: CGRect, selected: LayoutMode, indicatorPosition: CGFloat,
                             appearance: Appearance, layer: RenderLayer, controls: PageControls? = nil) {
    let placed = viewToggle(selected: selected, indicatorPosition: indicatorPosition)
      .draw(ctx, in: toggle, appearance.buttons.finish, layer: layer, controls: controls)
    controls?.layoutToggle(ctx, bounds: toggle, items: LayoutMode.allCases.map { ($0, placed.frame(HitID.layout($0))) },
                           selected: selected, layer: appearance.buttons.finish.content(on: layer))
  }
}
