#if os(macOS)
import AppKit
import Foundation
import QuartzCore
import ZeroKitCore

// The canvas's text: what the input method sends (`NSTextInputClient`: composing, dead keys, dictation, emoji), the
// commands it turns keys into, and the Edit menu's actions. All of it edits the controller's active text editor.
// Keys and the pointer are in ZeroKitCanvasView+Input.swift.

extension ZeroKitCanvasView {
    func ensureActiveEditorCaretVisible() {
        guard let ctx = controller?.activeTextInputContext else { return }
        let vpW = Float(ctx.textRectPt.width), vpH = Float(ctx.textRectPt.height)
        controller?.mutateActiveTextEditor { editor in
            let updatedLayout = TextEditorLayout.compute(
                text: editor.text,
                atlas: compositor.atlas,
                role: ctx.layout.role,
                fontSizePt: ctx.layout.fontSizePt,
                lineHeightPt: ctx.layout.lineHeightPt,
                maxWidthPt: vpW,
                multiline: ctx.multiline,
                attachments: editor.attachments
            )
            editor.ensureCaretVisible(
                viewportWidth: vpW,
                viewportHeight: vpH,
                layout: updatedLayout,
                atlas: compositor.atlas,
                multiline: ctx.multiline
            )
        }
        axBridge.notifyValueChanged(regionID: ctx.id)
        axBridge.notifySelectedTextChanged(regionID: ctx.id)
    }

    // MARK: - Pure-Metal NSTextInputClient (CJK IME, Dead Keys, Dictation, Emoji)

    public func insertText(_ string: Any, replacementRange: NSRange) {
        let str: String
        if let attr = string as? NSAttributedString { str = attr.string }
        else if let s = string as? String { str = s }
        else { return }

        let rep: Range<Int>? = (replacementRange.location != NSNotFound)
            ? replacementRange.location..<(replacementRange.location + replacementRange.length)
            : nil
        controller?.mutateActiveTextEditor { editor in
            editor.insertText(str, replacementRangeUTF16: rep)
        }
        ensureActiveEditorCaretVisible()
        requestRender()
    }

    public func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let str: String
        var clauses: [MarkedClauseSpan] = []
        if let attr = string as? NSAttributedString {
            str = attr.string
            attr.enumerateAttribute(.underlineStyle, in: NSRange(location: 0, length: attr.length), options: []) { val, range, _ in
                let style = (val as? Int) ?? 0
                let isActive = (style & NSUnderlineStyle.thick.rawValue) != 0
                clauses.append(MarkedClauseSpan(relativeUTF16Range: range.location..<(range.location + range.length), isActive: isActive))
            }
        } else if let s = string as? String {
            str = s
        } else {
            return
        }

        let selRel = selectedRange.location..<(selectedRange.location + selectedRange.length)
        let rep: Range<Int>? = (replacementRange.location != NSNotFound)
            ? replacementRange.location..<(replacementRange.location + replacementRange.length)
            : nil
        controller?.mutateActiveTextEditor { editor in
            editor.setMarkedText(str, selectedRangeRelative: selRel, replacementRangeUTF16: rep, clauses: clauses)
        }
        ensureActiveEditorCaretVisible()
        requestRender()
    }

    public func unmarkText() {
        controller?.mutateActiveTextEditor { $0.unmarkText() }
        requestRender()
    }

    public func selectedRange() -> NSRange {
        // Never return NSNotFound when a text client is queried — third-party CJK IMEs
        // (Sogou, WeType, Rime, Apple Pinyin) can abort candidate placement on NSNotFound.
        guard let ed = controller?.readActiveTextEditor() else { return NSRange(location: 0, length: 0) }
        return NSRange(location: ed.selectionUTF16.lowerBound, length: ed.selectionUTF16.count)
    }

    public func markedRange() -> NSRange {
        guard let mr = controller?.readActiveTextEditor()?.markedRangeUTF16 else {
            return NSRange(location: NSNotFound, length: 0)
        }
        return NSRange(location: mr.lowerBound, length: mr.count)
    }

    public func hasMarkedText() -> Bool {
        controller?.readActiveTextEditor()?.hasMarkedText ?? false
    }

    public func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        guard let ed = controller?.readActiveTextEditor(), range.location != NSNotFound else { return nil }
        let len = ed.utf16Length
        let lo = max(0, min(len, range.location))
        let hi = max(lo, min(len, range.location + range.length))
        actualRange?.pointee = NSRange(location: lo, length: hi - lo)
        return NSAttributedString(string: ed.substring(inUTF16Range: lo..<hi))
    }

    public func validAttributesForMarkedText() -> [NSAttributedString.Key] {
        [.underlineStyle, .markedClauseSegment]
    }

    public func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let ctx = controller?.activeTextInputContext,
              let ed = controller?.readActiveTextEditor(),
              let win = window else { return .zero }
        let pos = max(0, min(ed.utf16Length, range.location == NSNotFound ? ed.caretUTF16 : range.location))
        let endPos = max(pos, min(ed.utf16Length, pos + max(0, range.length)))
        let p0 = ctx.layout.caretPoint(forUTF16: pos, atlas: compositor.atlas)
        let p1 = ctx.layout.caretPoint(forUTF16: endPos, atlas: compositor.atlas)
        let sameLine = (p0.lineIndex == p1.lineIndex)
        let rawX = ctx.textRectPt.minX + CGFloat(p0.xPt - ed.scrollX)
        let rawY = ctx.textRectPt.minY + CGFloat(p0.yPt - ed.scrollY)
        let clampedX = max(ctx.rectPt.minX + 4, min(ctx.rectPt.maxX - 4, rawX))
        let clampedY = max(ctx.rectPt.minY + 2, min(ctx.rectPt.maxY - CGFloat(ctx.layout.lineHeightPt), rawY))
        let width = sameLine ? max(2, CGFloat(p1.xPt - p0.xPt)) : max(2, ctx.rectPt.maxX - clampedX - 8)
        actualRange?.pointee = NSRange(location: pos, length: sameLine ? (endPos - pos) : 0)
        let localRect = NSRect(x: clampedX, y: clampedY, width: width, height: CGFloat(ctx.layout.lineHeightPt))
        let inWin = convert(localRect, to: nil)
        return win.convertToScreen(inWin)
    }

    public func characterIndex(for point: NSPoint) -> Int {
        guard let ctx = controller?.activeTextInputContext,
              let ed = controller?.readActiveTextEditor(),
              let win = window else { return NSNotFound }
        let winPt = win.convertPoint(fromScreen: point)
        let viewPt = convert(winPt, from: nil)
        let localPt = CGPoint(x: viewPt.x - ctx.textRectPt.minX + CGFloat(ed.scrollX), y: viewPt.y - ctx.textRectPt.minY + CGFloat(ed.scrollY))
        return ctx.layout.utf16Offset(atLocalPoint: localPt, atlas: compositor.atlas)
    }

    public override func doCommand(by selector: Selector) {
        guard let ctx = controller?.activeTextInputContext else { return }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            if ctx.multiline {
                controller?.mutateActiveTextEditor { $0.perform(.insertNewline, layout: ctx.layout, atlas: compositor.atlas) }
            } else {
                controller?.handleTextInputSubmit()
            }
            requestRender()
            return
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            if hasMarkedText() {
                inputContext?.discardMarkedText()
                controller?.mutateActiveTextEditor { $0.setMarkedText("", selectedRangeRelative: 0..<0) }
                requestRender()
            }
            return
        }
        if selector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
            if ctx.multiline {
                controller?.mutateActiveTextEditor { $0.perform(.insertNewline, layout: ctx.layout, atlas: compositor.atlas) }
                requestRender()
            }
            return
        }
        let cmd: TextEditorCommand? = switch selector {
        case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveBackward(_:)): .moveLeft
        case #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveForward(_:)): .moveRight
        case #selector(NSResponder.moveUp(_:)): .moveUp
        case #selector(NSResponder.moveDown(_:)): .moveDown
        case #selector(NSResponder.moveLeftAndModifySelection(_:)), #selector(NSResponder.moveBackwardAndModifySelection(_:)): .moveLeftAndModifySelection
        case #selector(NSResponder.moveRightAndModifySelection(_:)), #selector(NSResponder.moveForwardAndModifySelection(_:)): .moveRightAndModifySelection
        case #selector(NSResponder.moveUpAndModifySelection(_:)): .moveUpAndModifySelection
        case #selector(NSResponder.moveDownAndModifySelection(_:)): .moveDownAndModifySelection
        case #selector(NSResponder.moveWordLeft(_:)), #selector(NSResponder.moveWordBackward(_:)): .moveWordLeft
        case #selector(NSResponder.moveWordRight(_:)), #selector(NSResponder.moveWordForward(_:)): .moveWordRight
        case #selector(NSResponder.moveWordLeftAndModifySelection(_:)), #selector(NSResponder.moveWordBackwardAndModifySelection(_:)): .moveWordLeftAndModifySelection
        case #selector(NSResponder.moveWordRightAndModifySelection(_:)), #selector(NSResponder.moveWordForwardAndModifySelection(_:)): .moveWordRightAndModifySelection
        case #selector(NSResponder.moveToBeginningOfLine(_:)), #selector(NSResponder.moveToLeftEndOfLine(_:)), #selector(NSResponder.moveToBeginningOfParagraph(_:)): .moveToBeginningOfLine
        case #selector(NSResponder.moveToEndOfLine(_:)), #selector(NSResponder.moveToRightEndOfLine(_:)), #selector(NSResponder.moveToEndOfParagraph(_:)): .moveToEndOfLine
        case #selector(NSResponder.moveToBeginningOfLineAndModifySelection(_:)), #selector(NSResponder.moveToLeftEndOfLineAndModifySelection(_:)), #selector(NSResponder.moveToBeginningOfParagraphAndModifySelection(_:)): .moveToBeginningOfLineAndModifySelection
        case #selector(NSResponder.moveToEndOfLineAndModifySelection(_:)), #selector(NSResponder.moveToRightEndOfLineAndModifySelection(_:)), #selector(NSResponder.moveToEndOfParagraphAndModifySelection(_:)): .moveToEndOfLineAndModifySelection
        case #selector(NSResponder.moveToBeginningOfDocument(_:)): .moveToBeginningOfDocument
        case #selector(NSResponder.moveToEndOfDocument(_:)): .moveToEndOfDocument
        case #selector(NSResponder.moveToBeginningOfDocumentAndModifySelection(_:)): .moveToBeginningOfDocumentAndModifySelection
        case #selector(NSResponder.moveToEndOfDocumentAndModifySelection(_:)): .moveToEndOfDocumentAndModifySelection
        case #selector(NSResponder.insertTab(_:)): ctx.multiline ? .insertTab : nil
        case #selector(NSResponder.pageUp(_:)), #selector(NSResponder.scrollPageUp(_:)): .pageUp
        case #selector(NSResponder.pageDown(_:)), #selector(NSResponder.scrollPageDown(_:)): .pageDown
        case #selector(NSResponder.deleteBackward(_:)), #selector(NSResponder.deleteBackwardByDecomposingPreviousCharacter(_:)): .deleteBackward
        case #selector(NSResponder.deleteForward(_:)): .deleteForward
        case #selector(NSResponder.deleteWordBackward(_:)): .deleteWordBackward
        case #selector(NSResponder.deleteWordForward(_:)): .deleteWordForward
        case #selector(NSResponder.deleteToBeginningOfLine(_:)), #selector(NSResponder.deleteToBeginningOfParagraph(_:)): .deleteToBeginningOfLine
        case #selector(NSResponder.deleteToEndOfLine(_:)): .deleteToEndOfLine
        case #selector(NSResponder.deleteToEndOfParagraph(_:)): .deleteToEndOfParagraph
        case #selector(NSResponder.yank(_:)): .yank
        case #selector(NSResponder.transpose(_:)): .transpose
        case #selector(NSResponder.selectAll(_:)): .selectAll
        default: nil
        }
        if let cmd {
            controller?.mutateActiveTextEditor { $0.perform(cmd, layout: ctx.layout, atlas: compositor.atlas) }
            requestRender()
        }
    }

    // MARK: - Standard macOS Edit Menu Actions

    @objc public func copy(_ sender: Any?) {
        if let ed = controller?.readActiveTextEditor(), !ed.selectedText.isEmpty {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(ed.copiedText, forType: .string)
            return
        }
        _ = controller?.copyReadOnlySelection()
    }

    @objc public func cut(_ sender: Any?) {
        guard let ed = controller?.readActiveTextEditor(), !ed.selectedText.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ed.copiedText, forType: .string)
        controller?.mutateActiveTextEditor { $0.perform(.deleteBackward) }
        ensureActiveEditorCaretVisible()
        requestRender()
    }

    @objc public func paste(_ sender: Any?) {
        guard let raw = NSPasteboard.general.string(forType: .string), !raw.isEmpty else { return }
        let multiline = controller?.activeTextInputContext?.multiline ?? true
        let s = multiline ? raw : raw.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        controller?.mutateActiveTextEditor { $0.paste(s) }
        ensureActiveEditorCaretVisible()
        requestRender()
    }

    @objc public override func selectAll(_ sender: Any?) {
        controller?.mutateActiveTextEditor { $0.perform(.selectAll) }
        ensureActiveEditorCaretVisible()
        requestRender()
    }

    @objc public func undo(_ sender: Any?) {
        controller?.mutateActiveTextEditor { _ = $0.undo() }
        ensureActiveEditorCaretVisible()
        requestRender()
    }

    @objc public func redo(_ sender: Any?) {
        controller?.mutateActiveTextEditor { _ = $0.redo() }
        ensureActiveEditorCaretVisible()
        requestRender()
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(copy(_:)) {
            if let ed = controller?.readActiveTextEditor(), !ed.selectedText.isEmpty { return true }
            return controller?.canCopyReadOnlySelection() ?? false
        }
        guard controller?.activeTextInputContext != nil,
              let ed = controller?.readActiveTextEditor() else { return false }
        switch menuItem.action {
        case #selector(cut(_:)):
            return !ed.selectedText.isEmpty
        case #selector(paste(_:)):
            return NSPasteboard.general.string(forType: .string) != nil
        case #selector(undo(_:)):
            return ed.canUndo
        case #selector(redo(_:)):
            return ed.canRedo
        case #selector(selectAll(_:)):
            return !ed.text.isEmpty
        default:
            return true
        }
    }
}
#endif
