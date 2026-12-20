import CoreGraphics
import ZeroKitCore

/// Draws the toolbar under the hero: layout toggle, filter, and the search field. The search field
/// is M1's one glass panel and one real text field.
struct ToolbarScene {
  let layout: PageLayout
  let selectedLayout: LayoutMode
  /// The toggle indicator's position in items (animates between whole numbers).
  let indicatorPosition: CGFloat
  let search: TextEditorState
  let isSearchFocused: Bool
  let appearance: Appearance

  /// `.view-toggle [data-slot="segmented-control-item"]`.
  static let toggleItemWidth: CGFloat = 38
  /// `.search-field`: 10 pt padding, a 14 pt icon, an 8 pt gap, then the input.
  static let searchPadding: CGFloat = 10
  static let searchIconWidth: CGFloat = 14
  static let searchIconGap: CGFloat = 8
  static let searchPlaceholder = "Search name, email, amount or ID"

  private typealias M = PeriodBarMetrics

  /// Returns the search field's text layout, which text input needs for caret and IME geometry.
  func draw(in ctx: RenderContext) -> TextEditorLayout {
    drawViewToggle(ctx)
    drawFilter(ctx)
    return drawSearch(ctx)
  }

  private func drawViewToggle(_ ctx: RenderContext) {
    let toggle = layout.viewToggle
    Chrome.tray(ctx, toggle)
    func item(_ position: CGFloat) -> CGRect {
      CGRect(x: toggle.minX + M.inset + position * Self.toggleItemWidth, y: toggle.minY + M.inset,
             width: Self.toggleItemWidth, height: M.pillHeight)
    }
    let iconLayer = Chrome.buttonFace(ctx, item(indicatorPosition), surface: appearance.buttons)
    let icons: [LayoutMode: Icon] = [.list: .list, .grid: .grid, .timeline: .timeline]
    for mode in LayoutMode.allCases {
      let rect = item(CGFloat(mode.rawValue))
      // `.view-toggle svg`: ink at 50%, 80% when checked.
      ctx.draw(icons[mode] ?? .list, center: CGPoint(x: rect.midX, y: rect.midY), color: Theme.ink,
               opacity: mode == selectedLayout ? 0.8 : 0.5, layer: iconLayer)
      Chrome.button(ctx, id: HitID.layout(mode), rect: rect, label: mode.accessibilityLabel,
                    isSelected: mode == selectedLayout)
    }
  }

  private func drawFilter(_ ctx: RenderContext) {
    let filter = layout.filter
    Chrome.tray(ctx, filter)
    let face = filter.insetBy(dx: M.inset, dy: M.inset)
    let iconLayer = Chrome.buttonFace(ctx, face, surface: appearance.buttons)
    ctx.draw(.filter, center: CGPoint(x: face.midX, y: face.midY), color: Theme.ink, opacity: 0.8, layer: iconLayer)
    // The status menu it opens lands with the menus in M2.
    Chrome.button(ctx, id: HitID.filter, rect: filter, label: "Filter by status")
  }

  private func drawSearch(_ ctx: RenderContext) -> TextEditorLayout {
    let field = layout.search
    // ZeroKit pads text 12 pt from the field's edge; the web puts it after the padding, icon and gap.
    let textStart = Self.searchPadding + Self.searchIconWidth + Self.searchIconGap
    let textLayout = ctx.textEditor(
      id: HitID.search,
      rect: field,
      state: search,
      placeholder: Self.searchPlaceholder,
      role: .regular,
      fontSizePt: 12, // `.search-field-input`: 400 12px
      multiline: false,
      isFocused: isSearchFocused,
      useGlass: true,
      axRole: .textField,
      leadingInsetPt: textStart - 12,
      layer: .glassChrome
    )
    // Drawn after the glass, on its layer, so the icon sits on the panel rather than under it.
    ctx.draw(.search, center: CGPoint(x: field.minX + Self.searchPadding + Self.searchIconWidth / 2, y: field.midY),
             color: Theme.ink, opacity: 0.5, layer: .glassChrome)
    return textLayout
  }
}
