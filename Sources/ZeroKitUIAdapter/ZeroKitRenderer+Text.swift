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
///       ui.activeEditor.map { ActiveTextInputContext(id: $0.id, rectPt: $0.frame, layout: $0.layout, multiline: $0.isMultiline, textRectPt: $0.textRect) }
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
  /// False draws nothing: the control shows its text itself, like one box for each character.
  public var drawsText = true
  /// Nil: the font's own. What's set among the text needs room above and below it.
  public var lineHeightPt: CGFloat?
  /// Above and below the text. Nil: 10 pt with several lines, and what centres one.
  public var verticalInsetPt: CGFloat?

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
    /// Where the text is on the canvas.
    public var textRect: CGRect { textOnCanvas }
    var zoom: CGFloat
    var isSelectable: Bool
    /// The text its owner has, which it goes back to when an edit is refused.
    var text: String
    var edit: (String) -> Bool
    /// Who decides what an edit means, instead of `edit`.
    weak var editing: (any TextEditing)?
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
      var state = editors[look.ref.description]?.state ?? TextEditorState(text: text)
      if state.text != text, !state.hasMarkedText {
        state.setText(text)
        if let selection { state.setSelection(utf16Range: selection, anchor: selection.lowerBound) }
      }
      place(look, state, text, frame: frame, isMultiline: isMultiline, trailingInsetPt: trailingInsetPt, layer: layer, style: style, edit: edit)
    }
  }

  /// Renders a part as a text editor whose control decides what each edit means.
  ///
  /// - Parameters:
  ///   - attachmentWidths: The room for each U+FFFC in the text, in order, like a tag's.
  ///   - content: Draws what goes over the text, given where each of those is.
  @discardableResult public func textEditor(
    _ part: AnyPart, frame: CGRect, editing: any TextEditing, attachmentWidths: [CGFloat] = [], isMultiline: Bool = false,
    trailingInsetPt: CGFloat = 0, clip: CGRect? = nil, layer: RenderLayer = .baseChrome, style: TextEditorStyle = TextEditorStyle(),
    background: (PartVisuals) -> Void = { _ in }, content: ([CGRect]) -> Void
  ) -> Bool {
    self.part(part, frame: frame, clip: clip) { look in
      background(look)
      guard let context else { return }
      let wanted = editing.content
      var state = editors[look.ref.description]?.state ?? TextEditorState(text: wanted.text)
      if !state.hasMarkedText { state.show(wanted) }
      let copied = editing.copiedAttachments
      state.attachments = attachmentWidths.enumerated().map { index, width in
        TextAttachment(widthPt: Float(width), copiedText: index < copied.count ? copied[index] : "")
      }
      state.ownedHistory = editing.history.map { TextHistory(canUndo: $0.canUndo, canRedo: $0.canRedo) }
      place(look, state, wanted.text, frame: frame, isMultiline: isMultiline, trailingInsetPt: trailingInsetPt, layer: layer, style: style,
            editing: editing) { _ in false }
      guard let editor = editors[look.ref.description] else { return }
      let origin = CGPoint(x: editor.textFrame.minX - CGFloat(state.scrollX), y: editor.textFrame.minY - CGFloat(state.scrollY))
      let places = attachmentWidths.isEmpty ? []
        : editor.layout.attachmentFrames(atlas: context.atlas).map { $0.offsetBy(dx: origin.x, dy: origin.y) }
      // What's drawn in place of the text keeps its rings; what scrolls with it is cut off where it is.
      if style.drawsText { context.withClip(editor.textFrame.insetBy(dx: -4, dy: -4)) { content(places) } } else { content(places) }
    }
  }

  /// How many lines text takes in an editor with several, `width` wide, for a field that grows with what's in it.
  public func lineCount(_ text: String, attachmentWidths: [CGFloat] = [], width: CGFloat, trailingInsetPt: CGFloat = 0,
                        style: TextEditorStyle = TextEditorStyle()) -> Int {
    guard let context else { return 1 }
    let room = RenderContext.textEditorTextRect(in: CGRect(x: 0, y: 0, width: width, height: 100), multiline: true, fontSizePt: style.fontSizePt,
                                                leadingInsetPt: style.leadingInsetPt, trailingInsetPt: trailingInsetPt)
    return TextEditorLayout.compute(
      text: text, atlas: context.atlas, role: style.font, fontSizePt: style.fontSizePt, lineHeightPt: 1, maxWidthPt: Float(room.width),
      attachments: attachmentWidths.map { TextAttachment(widthPt: Float($0), copiedText: "") }).lines.count
  }

  /// Draws an editor and keeps it, for the canvas to type into.
  private func place(_ look: PartVisuals, _ state: TextEditorState, _ text: String, frame: CGRect, isMultiline: Bool, trailingInsetPt: CGFloat,
                     layer: RenderLayer, style: TextEditorStyle, editing: (any TextEditing)? = nil, edit: @escaping (String) -> Bool) {
    guard let context else { return }
    let id = look.ref.description
    let textFrame = RenderContext.textEditorTextRect(
      in: frame, multiline: isMultiline, fontSizePt: style.fontSizePt, leadingInsetPt: style.leadingInsetPt,
      trailingInsetPt: trailingInsetPt, verticalInsetPt: style.verticalInsetPt)
    let layout: TextEditorLayout
    if style.drawsText {
      // Its region has the part's ID, so whichever of the two is on top, the part has it.
      layout = context.textEditor(
        id: id, rect: frame, state: state, placeholder: look.semantics.placeholder ?? "", role: style.font,
        fontSizePt: style.fontSizePt, multiline: isMultiline, isFocused: look.isFocused, glass: style.glass, glassShadows: style.glassShadows,
        glassRadiusPt: style.radiusPt,
        drawsField: style.drawsField,
        axRole: look.role == .searchField ? .searchField : isMultiline ? .textArea : .textField,
        trailingInsetPt: trailingInsetPt, leadingInsetPt: style.leadingInsetPt, focusBorderOverride: style.focusBorder,
        layer: layer, zOrder: context.hitRegions.last { $0.id == id }.map { $0.zOrder - context.floor * RenderContext.floorHeight } ?? 0, colors: style.colors,
        lineHeightPt: style.lineHeightPt.map(Float.init), verticalInsetPt: style.verticalInsetPt)
    } else {
      layout = TextEditorLayout.compute(
        text: state.text, atlas: context.atlas, role: style.font, fontSizePt: style.fontSizePt,
        lineHeightPt: context.atlas.lineHeight(role: style.font, sizePt: style.fontSizePt), maxWidthPt: Float(textFrame.width), multiline: isMultiline)
    }
    editors[id] = Editor(
      id: id, state: state, frame: context.zoomed(frame), layout: layout, isMultiline: isMultiline,
      leadingInsetPt: style.leadingInsetPt, trailingInsetPt: trailingInsetPt, textFrame: textFrame,
      textOnCanvas: context.zoomed(textFrame), zoom: CGFloat(context.zoom),
      isSelectable: !look.isDisabled && editing?.selectsWithPointer != false, text: text, edit: edit, editing: editing)
  }

  /// The editor in the focused part, which the canvas types into.
  public var activeEditor: Editor? { runtime.focused.flatMap { editors[$0.description] } }

  /// Changes the active editor, and passes on what that did to its text.
  public func editText(_ mutate: (inout TextEditorState) -> Void) {
    guard let old = activeEditor else { return }
    var state = old.state
    state.lastEdit = nil
    mutate(&state)
    if old.editing != nil { return settle(state, in: old) }
    editors[old.id]?.state = state
    guard !state.hasMarkedText, state.text != old.text else { return }
    sync()
    editors[old.id]?.text = state.text
    guard !old.edit(state.text) else { return }
    editors[old.id]?.text = old.text
    if old.state.text == old.text { editors[old.id]?.state = old.state } else { editors[old.id]?.state.setText(old.text) }
  }

  /// Takes an editor's new text and selection to the control that has a say in them, and shows what it made of them.
  private func settle(_ state: TextEditorState, in old: Editor) {
    editors[old.id]?.state = state
    guard let editing = old.editing, !state.hasMarkedText,
          state.lastEdit != nil || TextContent(state) != TextContent(old.state) || old.state.hasMarkedText else { return }
    sync()
    editing.edit(to: TextContent(state), by: state.lastEdit.map(TextEditAction.init) ?? .select)
    let made = editing.content
    // Refused, it goes back to what it was, history and all.
    var shown = made.text != state.text && made.text == old.state.text && !old.state.hasMarkedText ? old.state : state
    shown.lastEdit = nil
    if TextContent(shown) != made { shown.revise(text: made.text, selection: made.selection, anchor: made.anchor) }
    editors[old.id]?.state = shown
    runtime.invalidate()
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
    if editor.editing != nil { return settle(state, in: editor) }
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
    if editor.editing != nil { return settle(state, in: editor) }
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
    change(part) { $0.setSelection(utf16Range: $0.utf16Length..<$0.utf16Length) }
  }

  /// Selects a field's text, like after a click on its label.
  public func selectText(in part: PartRef) { change(part) { $0.perform(.selectAll) } }

  private func change(_ part: PartRef, _ body: (inout TextEditorState) -> Void) {
    guard let editor = editors[part.description] else { return }
    var state = editor.state
    body(&state)
    if editor.editing != nil { settle(state, in: editor) } else { editors[part.description]?.state = state }
  }
}

extension TextContent {
  init(_ state: TextEditorState) { self.init(state.text, selection: state.selectionUTF16, caret: state.caretUTF16) }
  var anchor: Int { caret == selection.lowerBound ? selection.upperBound : selection.lowerBound }
}

extension TextEditorState {
  /// Follows content its owner changed by itself.
  fileprivate mutating func show(_ content: TextContent) {
    if text != content.text { setText(content.text) }
    if TextContent(self) != content { setSelection(utf16Range: content.selection, anchor: content.anchor) }
  }
}

extension TextEditAction {
  fileprivate init(_ kind: TextEditKind) {
    self = switch kind {
    case .insert: .insert
    case .paste: .paste
    case .delete: .delete
    case .undo: .undo
    case .redo: .redo
    }
  }
}
