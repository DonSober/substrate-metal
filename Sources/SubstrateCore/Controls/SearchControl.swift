import CoreGraphics
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// The page's search field: a `FieldControl` on glass, behind its icon.
@MainActor
final class SearchControl {
  private let field: FieldControl

  init(ui: ZeroKitRenderer, id: String, text: Control<String>, isFocused: @escaping @MainActor () -> Bool,
       focusChanged: @escaping @MainActor (Bool) -> Void) {
    field = FieldControl(ui: ui, id: id, label: ToolbarScene.searchPlaceholder, placeholder: ToolbarScene.searchPlaceholder,
                         isSearch: true, text: text, isFocused: isFocused, focusChanged: focusChanged)
  }

  var isFocused: Bool { field.isFocused }

  func draw(_ ctx: RenderContext, field frame: CGRect) {
    // ZeroKit pads text 12 pt from the field's edge; the web puts it after the padding, icon and gap.
    let textStart = ToolbarScene.searchPadding + ToolbarScene.searchIconWidth + ToolbarScene.searchIconGap
    let glass = GlassSurface.searchField.style
    let style = TextEditorStyle {
      $0.font = .regular
      $0.fontSizePt = AppTokens.SearchField.textSize.cg // `.search-field-input`: 400 12px
      $0.glass = glass.material
      $0.glassShadows = glass.fieldShadows()
      $0.radiusPt = Float(PeriodBarMetrics.trayRadius)
      $0.leadingInsetPt = textStart - 12
      $0.colors = Theme.fieldColors(ctx)
      // `.search-field:focus-within`: only the inset stroke darkens, to ink at 24%; no ring.
      $0.focusBorder = (Theme.searchEdge, Theme.hairlineWidth)
    }
    field.draw(frame: frame, style: style, layer: .glassChrome)
    // Drawn after the glass, on its layer, so the icon sits on the panel rather than under it.
    ctx.draw(.search, center: CGPoint(x: frame.minX + ToolbarScene.searchPadding + ToolbarScene.searchIconWidth / 2,
                                      y: frame.midY),
             color: Theme.ink, opacity: AppTokens.Inks.searchIcon.alpha, layer: .glassChrome)
  }
}
