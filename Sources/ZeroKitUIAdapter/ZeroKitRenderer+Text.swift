import CoreGraphics
import ZeroKitCore
import ZeroKitUI

/// Text fields. The canvas edits a `TextEditorState`; a field's primitive keeps the text. These keep
/// the two the same.
///
///     ui.textEditor(name.part(\.control), frame: frame, text: name.api.value) { name.api.setText($0) }
///
/// The page controller tells the canvas which one is active:
///
///     var activeTextInputContext: ActiveTextInputContext? {
///       ui.activeEditor.map { ActiveTextInputContext(id: $0.id, rectPt: $0.frame, layout: $0.layout, multiline: $0.isMultiline) }
///     }
///     func readActiveTextEditor() -> TextEditorState? { ui.activeEditor?.state }
///     func mutateActiveTextEditor(_ mutate: (inout TextEditorState) -> Void) { ui.editText(mutate) }
extension ZeroKitRenderer {
  /// A text editor as it was last drawn.
  public struct Editor {
    public let id: String
    public internal(set) var state: TextEditorState
    public internal(set) var frame: CGRect
    public internal(set) var layout: TextEditorLayout
    public internal(set) var isMultiline: Bool
    /// The text its owner has, which it goes back to when an edit is refused.
    var text: String
    var edit: (String) -> Bool
  }

  /// Renders a part as a text editor that shows `text`.
  ///
  /// - Parameters:
  ///   - trailingInsetPt: Room for a button at its end.
  ///   - edit: Hears each edit, and returns whether it's taken; the editor goes back otherwise. Text an
  ///     input method is still composing waits until it's settled.
  /// - Returns: Whether the part is present.
  @discardableResult public func textEditor(
    _ part: AnyPart, frame: CGRect, text: String, isMultiline: Bool = false, trailingInsetPt: CGFloat = 0,
    layer: RenderLayer = .baseChrome, edit: @escaping (String) -> Bool
  ) -> Bool {
    self.part(part, frame: frame) { look in
      guard let context else { return }
      let id = look.ref.description
      var state = editors[id]?.state ?? TextEditorState(text: text)
      if state.text != text, !state.hasMarkedText { state.setText(text) }
      // Its region has the part's ID, so whichever of the two is on top, the part has it.
      let layout = context.textEditor(
        id: id, rect: frame, state: state, placeholder: look.semantics.placeholder ?? "", multiline: isMultiline,
        isFocused: look.isFocused, axRole: look.role == .searchField ? .searchField : isMultiline ? .textArea : .textField,
        trailingInsetPt: trailingInsetPt, layer: layer, zOrder: context.hitRegions.last { $0.id == id }?.zOrder ?? 0)
      editors[id] = Editor(id: id, state: state, frame: frame, layout: layout, isMultiline: isMultiline, text: text, edit: edit)
    }
  }

  /// The editor in the focused part, which the canvas types into.
  public var activeEditor: Editor? { runtime.focused.flatMap { editors[$0.description] } }

  /// Changes the active editor, and passes on what that did to its text.
  public func editText(_ mutate: (inout TextEditorState) -> Void) {
    guard let old = activeEditor else { return }
    var state = old.state
    mutate(&state)
    editors[old.id]?.state = state
    guard !state.hasMarkedText, state.text != old.text else { return }
    sync()
    editors[old.id]?.text = state.text
    guard !old.edit(state.text) else { return }
    editors[old.id]?.text = old.text
    if old.state.text == old.text { editors[old.id]?.state = old.state } else { editors[old.id]?.state.setText(old.text) }
  }

  /// Selects a field's text, like after a click on its label.
  public func selectText(in part: PartRef) { editors[part.description]?.state.perform(.selectAll) }
}
