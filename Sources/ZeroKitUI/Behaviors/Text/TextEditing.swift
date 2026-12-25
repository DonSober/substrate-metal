/// An editor's text and selection, in UTF-16 code units.
public struct TextContent: Equatable, Sendable {
  public var text: String
  public var selection: Range<Int>
  /// The end of the selection that moves.
  public var caret: Int

  /// `caret` is the selection's end unless you say.
  public init(_ text: String, selection: Range<Int>, caret: Int? = nil) {
    self.text = text
    self.selection = selection
    self.caret = caret ?? selection.upperBound
  }
}

/// What the person did to an editor.
public enum TextEditAction: Sendable { case insert, paste, delete, undo, redo, select }

/// A control that decides what each edit to its text means, like one that takes only digits, or holds tags among the words.
/// Give it to `ui.textEditor(_:frame:editing:)`. The editor types, deletes and moves the caret as in any field, tells the
/// control what that would leave, and shows whatever `content` is after.
///
/// A field that only takes or refuses text doesn't need this: `ui.textEditor(_:frame:text:)` does that.
@MainActor public protocol TextEditing: AnyObject {
  var content: TextContent { get }
  /// `next` is what the edit would leave. `undo` and `redo` leave the content as it is when `history` is the control's own.
  func edit(to next: TextContent, by action: TextEditAction)
  /// Whether there's something to undo and redo, for a control that keeps its own history. Nil: the editor keeps it.
  var history: (canUndo: Bool, canRedo: Bool)? { get }
  /// What copying each U+FFFC in the text writes, in order.
  var copiedAttachments: [String] { get }
  /// Whether a press puts the caret under the pointer. False for a control that answers presses itself.
  var selectsWithPointer: Bool { get }
}

extension TextEditing {
  public var history: (canUndo: Bool, canRedo: Bool)? { nil }
  public var copiedAttachments: [String] { [] }
  public var selectsWithPointer: Bool { true }
}

/// What an edit replaced, and with what.
public struct TextChange: Equatable, Sendable {
  /// In the text as it was, in UTF-16 code units.
  public var range: Range<Int>
  public var inserted: String

  /// The caret, which an edit leaves after what it put in, says which of two same letters went.
  public init(from old: String, to new: TextContent) {
    let before = Array(old.utf16), after = Array(new.text.utf16)
    let caret = min(max(0, new.selection.lowerBound), after.count)
    var tail = 0
    while tail < min(after.count - caret, before.count), before[before.count - 1 - tail] == after[after.count - 1 - tail] { tail += 1 }
    var head = 0
    while head < min(before.count, after.count) - tail, before[head] == after[head] { head += 1 }
    range = head..<(before.count - tail)
    inserted = String(decoding: after[head..<(after.count - tail)], as: UTF16.self)
  }
}
