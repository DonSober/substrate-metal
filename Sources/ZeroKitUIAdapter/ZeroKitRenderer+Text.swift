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
/// How a text field looks. The default is ZeroKit's field.
public struct TextEditorStyle {
  public var font: FontRole = .regular
  public var fontSizePt: CGFloat = 13.5
  /// False draws the text alone, over the field `background` drew.
  public var drawsField = true
  public var glass: GlassMaterial?
  /// The shadows the glass casts.
  public var glassShadows: [LiquidFieldShadow] = []
  /// The glass's corner radius, up to half its height. Nil: a capsule, or 14 pt with several lines.
  public var radiusPt: Float?
  public var focusBorder: (color: SIMD4<Float>, widthPt: Float)?
  /// Room for an icon at its start.
  public var leadingInsetPt: CGFloat = 0
  public var colors = TextEditorColors()

  public init(_ configure: (inout TextEditorStyle) -> Void = { _ in }) { configure(&self) }
}

extension ZeroKitRenderer {
  /// A text editor as it was last drawn.
  public struct Editor {
    public let id: String
    public internal(set) var state: TextEditorState
    public internal(set) var frame: CGRect
    public internal(set) var layout: TextEditorLayout
    public internal(set) var isMultiline: Bool
    public internal(set) var leadingInsetPt: CGFloat
    public internal(set) var trailingInsetPt: CGFloat
    /// Where the text is as drawn, inside the field, before any zoom.
    var textFrame: CGRect
    /// The same on the canvas, and the zoom between the two.
    var textOnCanvas: CGRect
    var zoom: CGFloat
    var isSelectable: Bool
    /// The text its owner has, which it goes back to when an edit is refused.
    var text: String
    var edit: (String) -> Bool
  }

  /// Renders a part as a text editor that shows `text`.
  ///
  /// - Parameters:
  ///   - selection: What to select, in UTF-16, when `text` replaces what the editor has, like an
  ///     autocomplete's `completion`.
  ///   - trailingInsetPt: Room for a button at its end.
  ///   - clip: Clips the field, on top of the clips around it.
  ///   - style: How it looks.
  ///   - background: Draws what's under the text, like a field of your own with `drawsField` off.
  ///   - edit: Hears each edit, and returns whether it's taken; the editor goes back otherwise. Text an
  ///     input method is still composing waits until it's settled.
  /// - Returns: Whether the part is present.
  @discardableResult public func textEditor(
    _ part: AnyPart, frame: CGRect, text: String, selection: Range<Int>? = nil, isMultiline: Bool = false,
    trailingInsetPt: CGFloat = 0, clip: CGRect? = nil,
    layer: RenderLayer = .baseChrome, style: TextEditorStyle = TextEditorStyle(),
    background: (PartVisuals) -> Void = { _ in }, edit: @escaping (String) -> Bool
  ) -> Bool {
    self.part(part, frame: frame, clip: clip) { look in
      background(look)
      guard let context else { return }
      let id = look.ref.description
      var state = editors[id]?.state ?? TextEditorState(text: text)
      if state.text != text, !state.hasMarkedText {
        state.setText(text)
        if let selection { state.setSelection(utf16Range: selection, anchor: selection.lowerBound) }
      }
      // Its region has the part's ID, so whichever of the two is on top, the part has it.
      let layout = context.textEditor(
        id: id, rect: frame, state: state, placeholder: look.semantics.placeholder ?? "", role: style.font,
        fontSizePt: style.fontSizePt, multiline: isMultiline, isFocused: look.isFocused, glass: style.glass, glassShadows: style.glassShadows,
        glassRadiusPt: style.radiusPt,
        drawsField: style.drawsField,
        axRole: look.role == .searchField ? .searchField : isMultiline ? .textArea : .textField,
        trailingInsetPt: trailingInsetPt, leadingInsetPt: style.leadingInsetPt, focusBorderOverride: style.focusBorder,
        layer: layer, zOrder: context.hitRegions.last { $0.id == id }.map { $0.zOrder - context.floor * RenderContext.floorHeight } ?? 0, colors: style.colors)
      let textFrame = RenderContext.textEditorTextRect(
        in: frame, multiline: isMultiline, fontSizePt: style.fontSizePt, leadingInsetPt: style.leadingInsetPt,
        trailingInsetPt: trailingInsetPt)
      editors[id] = Editor(
        id: id, state: state, frame: context.zoomed(frame), layout: layout, isMultiline: isMultiline,
        leadingInsetPt: style.leadingInsetPt, trailingInsetPt: trailingInsetPt, textFrame: textFrame,
        textOnCanvas: context.zoomed(textFrame), zoom: CGFloat(context.zoom), isSelectable: !look.isDisabled, text: text, edit: edit)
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

  // MARK: Selecting with the pointer

  /// A press in a field's text: one click puts the caret there, two take the word, three the line, and
  /// Shift stretches the selection there is.
  func pressText(in id: String, at point: CGPoint, clickCount: Int, modifiers: KeyModifiers) {
    guard var editor = editors[id], editor.isSelectable, activeEditor?.id == id, let context else { return }
    let offset = offset(at: point, in: editor)
    var state = editor.state
    state.unmarkText()
    let unit: TextDrag.Unit = modifiers.contains(.shift) ? .character : clickCount == 2 ? .word : clickCount > 2 ? .line : .character
    let anchor = modifiers.contains(.shift) ? state.selectionAnchorUTF16..<state.selectionAnchorUTF16
      : range(of: unit, at: offset, in: state, layout: editor.layout)
    textDrag = TextDrag(id: id, unit: unit, anchor: anchor)
    select(from: anchor, to: modifiers.contains(.shift) ? offset..<offset : anchor, &state)
    reveal(&state, in: editor, context)
    editor.state = state
    editors[id] = editor
  }

  /// The pointer moved with that press still down.
  func dragText(to point: CGPoint) {
    guard let drag = textDrag, var editor = editors[drag.id], let context else { return }
    var state = editor.state
    let offset = offset(at: point, in: editor)
    select(from: drag.anchor, to: range(of: drag.unit, at: offset, in: state, layout: editor.layout), &state)
    reveal(&state, in: editor, context)
    editor.state = state
    editors[drag.id] = editor
  }

  private func offset(at point: CGPoint, in editor: Editor) -> Int {
    guard let context else { return 0 }
    let local = CGPoint(x: (point.x - editor.textOnCanvas.minX) / editor.zoom + CGFloat(editor.state.scrollX),
                        y: (point.y - editor.textOnCanvas.minY) / editor.zoom + CGFloat(editor.state.scrollY))
    return editor.layout.utf16Offset(atLocalPoint: local, atlas: context.atlas)
  }

  private func range(of unit: TextDrag.Unit, at offset: Int, in state: TextEditorState, layout: TextEditorLayout) -> Range<Int> {
    var probe = state
    switch unit {
    case .character: return offset..<offset
    case .word: probe.selectWord(atUTF16: offset)
    case .line: probe.selectLine(atUTF16: offset, layout: layout)
    }
    return probe.selectionUTF16
  }

  /// From where the press began to where the pointer is, keeping the whole of both. The caret ends up
  /// on the pointer's side.
  private func select(from anchor: Range<Int>, to head: Range<Int>, _ state: inout TextEditorState) {
    let backward = head.lowerBound < anchor.lowerBound
    let lower = min(anchor.lowerBound, head.lowerBound), upper = max(anchor.upperBound, head.upperBound)
    state.setSelection(utf16Range: lower..<upper, anchor: backward ? upper : lower)
  }

  private func reveal(_ state: inout TextEditorState, in editor: Editor, _ context: RenderContext) {
    state.ensureCaretVisible(viewportWidth: Float(editor.textFrame.width), viewportHeight: Float(editor.textFrame.height),
                             layout: editor.layout, atlas: context.atlas, multiline: editor.isMultiline)
  }

  /// Puts a field's caret after its text, as when a shortcut takes you to it.
  public func moveCaretToEnd(in part: PartRef) {
    guard var state = editors[part.description]?.state else { return }
    state.setSelection(utf16Range: state.utf16Length..<state.utf16Length)
    editors[part.description]?.state = state
  }

  /// Selects a field's text, like after a click on its label.
  public func selectText(in part: PartRef) { editors[part.description]?.state.perform(.selectAll) }
}
