import CoreGraphics
import ZeroKitCore
import ZeroKitUI
import ZeroKitUIAdapter

/// A text field on the `input` primitive: focus, keyboard, pointer selection and VoiceOver.
///
/// Its owner says whether it has focus, and hears when the keyboard or pointer moved it.
@MainActor
final class FieldControl {
  private typealias Instance = PrimitiveInstance<InputOptions, InputState, InputApi, InputSlots>

  let ui: ZeroKitRenderer
  private let field: Instance
  private let text: Control<String>
  private let isWanted: @MainActor () -> Bool
  /// Selects all the text when its owner gives it focus, rather than putting the caret at its end.
  var selectsAll = false
  private var hadFocus = false
  private var isSelectionDue = false
  private var observation: Cleanup?

  init(ui: ZeroKitRenderer, id: String, label: String, placeholder: String = "", isSearch: Bool = false,
       text: Control<String>, isFocused: @escaping @MainActor () -> Bool,
       focusChanged: @escaping @MainActor (Bool) -> Void) {
    self.ui = ui
    self.text = text
    isWanted = isFocused
    field = input.make(id: id, host: ui.runtime, options: InputOptions(text) {
      $0.label = label
      $0.placeholder = placeholder.isEmpty ? nil : placeholder
      $0.isSearch = isSearch
    })
    observation = ui.runtime.observe(HostObserver(focus: { [weak self] focused in
      guard let self else { return }
      let has = focused == ref
      guard has != hadFocus else { return }
      hadFocus = has
      focusChanged(has)
    }))
  }

  private var ref: PartRef { field.part(\.control).ref }
  var isFocused: Bool { ui.runtime.focused == ref }

  func draw(frame: CGRect, style: TextEditorStyle, clip: CGRect? = nil, multiline: Bool = false,
            trailingInsetPt: CGFloat = 0, layer: RenderLayer = .baseChrome) {
    ui.textEditor(field.part(\.control), frame: frame, text: text.start, isMultiline: multiline,
                  trailingInsetPt: trailingInsetPt, clip: clip, layer: layer, style: style) {
      [weak field] new in field?.api.setText(new) ?? false
    }
    keepFocus()
    if isSelectionDue, isFocused {
      isSelectionDue = false
      ui.selectText(in: ref)
      ui.runtime.onInvalidate()
    }
  }

  /// Selects all of the next text drawn, when the field moves on to another value while focused.
  func selectAllNext() { isSelectionDue = isFocused }

  /// The button that empties the field, while there's text to empty.
  func clearButton(frame: CGRect, content: (PartVisuals) -> Void) {
    ui.part(field.part(\.clear), frame: frame, z: 20, content: content)
  }

  /// Brings the focus in line with what the owner says.
  private func keepFocus() {
    let wanted = isWanted()
    guard wanted != isFocused else { return }
    if !wanted {
      ui.runtime.focus(nil)
    } else if ui.runtime.focus(ref) {
      if selectsAll { ui.selectText(in: ref) } else { ui.moveCaretToEnd(in: ref) }
    } else {
      // The part isn't mounted until this frame ends.
      ui.runtime.onInvalidate()
    }
  }
}
