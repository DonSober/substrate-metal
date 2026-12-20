import CoreGraphics
import ZeroKitCore

/// The toolbar row under the period bar: layout toggle, filter, and the search field. The search
/// field is the one glass panel and the one real text field in M1.
extension SubstrateController {
  func drawToolbar(_ ctx: RenderContext) {
    // Layout toggle: three options, the first selected.
    ctx.addRect(Layout.segmentedRect, radiusPt: 16, fill: Theme.groupFill, border: Theme.hairline, borderWidthPt: 0.5)
    let selected = CGRect(x: Layout.segmentedRect.minX + 3, y: Layout.toolbarY + 3, width: 38, height: 26)
    drawPill(ctx, selected)
    let symbols = ["list.bullet", "square.grid.2x2", "rectangle.split.2x1"]
    for (index, symbol) in symbols.enumerated() {
      let x = Layout.segmentedRect.minX + 20 + CGFloat(index) * 40
      ctx.drawSymbol(symbol, centerXPt: Float(x), centerYPt: Float(Layout.toolbarY + 16), pointSize: 13, role: .medium,
                     color: index == 0 ? Theme.labelInk : Theme.mutedInk)
    }

    // Filter.
    ctx.addRect(Layout.filterRect, radiusPt: 16, fill: Theme.groupFill, border: Theme.hairline, borderWidthPt: 0.5)
    let filterPill = Layout.filterRect.insetBy(dx: 3, dy: 3)
    drawPill(ctx, filterPill)
    ctx.drawSymbol("line.3.horizontal.decrease", centerXPt: Float(filterPill.midX), centerYPt: Float(Layout.toolbarY + 16),
                   pointSize: 13, role: .medium, color: Theme.labelInk)

    // Search: one glass panel, with the real text field on it.
    ctx.drawSymbol("magnifyingglass", centerXPt: 466, centerYPt: Float(Layout.toolbarY + 16), pointSize: 13,
                   role: .medium, color: Theme.mutedInk)
    let fieldRect = CGRect(x: 470, y: Layout.searchRect.minY, width: 600, height: Layout.searchRect.height)
    let layout = ctx.textEditor(
      id: HitID.search,
      rect: fieldRect,
      state: search,
      placeholder: "Search name, email, amount or ID",
      role: .regular,
      fontSizePt: 13,
      multiline: false,
      isFocused: searchFocused,
      useGlass: true,
      axRole: .textField,
      layer: .glassChrome
    )
    searchLayout = layout
  }
}
