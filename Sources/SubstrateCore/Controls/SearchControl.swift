import CoreGraphics
import ZeroKitComponents
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// The page's search field: a tray holding its icon and a `FieldControl`.
@MainActor
final class SearchControl {
  private let field: FieldControl
  let states: ControlStates

  init(ui: ZeroKitRenderer, id: String, text: Control<String>, isFocused: @escaping @MainActor () -> Bool,
       focusChanged: @escaping @MainActor (Bool) -> Void) {
    states = ControlStates(ui: ui)
    field = FieldControl(ui: ui, id: id, label: ToolbarScene.searchPlaceholder, placeholder: ToolbarScene.searchPlaceholder,
                         isSearch: true, text: text, isFocused: isFocused, focusChanged: focusChanged)
  }

  var isFocused: Bool { field.isFocused }

  private static let text = "search.text"
  /// The magnifying glass, then the text in what room is left.
  private static var tray: Tray {
    Tray([.slot { $0.icon(.search, ink: AppTokens.Inks.searchIcon.alpha) }, Box(Element(id: text)).sized(width: .fill, height: .fill)])
  }

  func draw(_ ctx: RenderContext, field frame: CGRect, _ finish: Finish, layer: RenderLayer = .baseChrome) {
    let tray = Self.tray, placed = tray.place(in: frame), content = tray.kind.content(finish, layer)
    let states = AppTokens.States.searchField
    var state = self.states.state(states, field.ref)
    // Typing in it is its focus, by the pointer or the keyboard.
    if self.states.held[states.id] == nil { state.focus = isFocused ? 1 : 0 }
    tray.kind.house(ctx, frame, finish, layer: layer)
    // The whole tray answers the pointer, so its look is the tray's and not an element's.
    Chrome.wash(ctx, frame, radius: min(PeriodBarMetrics.trayRadius, frame.height / 2), states.look(state), layer: content)
    Tray.draw(ctx, placed, kind: tray.kind, finish, layer: layer)
    field.draw(frame: frame, style: TextEditorStyle {
      $0.fontSizePt = AppTokens.SearchField.textSize.cg // `.search-field-input`: 400 12px
      $0.drawsField = false
      // ZeroKit starts text 12 pt from the field's edge.
      $0.leadingInsetPt = placed.frame(Self.text).minX - frame.minX - 12
      $0.colors = Theme.fieldColors(ctx)
    }, layer: content)
  }
}
