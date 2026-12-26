#if os(macOS)
import AppKit
import Foundation
import QuartzCore
import ZeroKitCore

// The canvas's input: the pointer, the right button, scrolling, pinching and keys. Each has an entry point that
// takes plain values, which the `NSEvent` overrides here call and a harness with no window calls too. The state
// they keep is the canvas's own, in ZeroKitCanvasView.swift. Text from the input method is in ZeroKitCanvasView+TextInput.swift.

extension ZeroKitCanvasView {
    // MARK: - Pointer, Scroll, Pinch & Keyboard Events

    private func mapModifiers(_ flags: NSEvent.ModifierFlags) -> KeyModifiers {
        var m: KeyModifiers = []
        if flags.contains(.shift) { m.insert(.shift) }
        if flags.contains(.control) { m.insert(.control) }
        if flags.contains(.option) { m.insert(.option) }
        if flags.contains(.command) { m.insert(.command) }
        return m
    }

    private func updateCursor(for hit: HitRegion?, pointPt: CGPoint) {
        if let custom = controller?.preferredCursor(for: hit?.id, pointPt: pointPt) {
            custom.set()
            return
        }
        guard let hit else {
            NSCursor.arrow.set()
            return
        }
        switch hit.role {
        case .textField, .textArea, .searchField:
            NSCursor.iBeam.set()
        default:
            NSCursor.arrow.set()
        }
    }

    // MARK: Input by value
    //
    // The window's events and a harness's both come through these, so what a check presses is what a person
    // presses. An override below only takes the point, the count and the modifiers out of its event, and keeps
    // what needs the event itself: the input method, and dragging the window.

    /// What a press came to.
    public enum PressOutcome: Equatable, Sendable {
        /// The controller took it, and hears the drag and the release.
        case held
        /// It went to the region under it, named here.
        case acted(String)
        /// It's on chrome that drags the window.
        case dragsWindow
        /// Nothing was under it.
        case missed
    }

    /// What a key came to.
    public enum KeyOutcome: Equatable, Sendable {
        /// The controller took it, or it moved the keyboard focus, or it pressed what has the focus.
        case handled
        /// It belongs to the text being edited, so the input method gets it.
        case text
        case unhandled
    }

    /// The pointer is at `pt`, or with none has left the canvas.
    public func pointerMoved(to pt: CGPoint?) {
        pointerPt = pt
        let hit = pt.flatMap { lastScene?.hitTest(pointPt: $0) }
        hoveredElementID = hit?.id
        if let pt { updateCursor(for: hit, pointPt: pt) } else { NSCursor.arrow.set() }
        controller?.handleHover(id: hit?.id, pointerPt: pt)
        requestRender()
    }

    /// The button went down at `pt`. The controller has the press first, and one it leaves acts on what's under it.
    @discardableResult
    public func pointerDown(at pt: CGPoint, clickCount: Int = 1, modifiers mods: KeyModifiers = []) -> PressOutcome {
        pointerPt = pt
        loop.restartCaret(at: CACurrentMediaTime())
        if hasMarkedText(), let curCtx = controller?.activeTextInputContext, !curCtx.rectPt.contains(pt) {
            inputContext?.discardMarkedText()
            controller?.mutateActiveTextEditor { $0.unmarkText() }
        }
        if controller?.handlePointerDown(pointPt: pt, clickCount: clickCount, modifiers: mods) == true {
            held.pressTaken()
            if let activeID = controller?.activeTextInputContext?.id {
                focusedElementID = activeID
            }
            syncCaretBlinkTimer()
            requestRender(immediateWake: true)
            return .held
        }
        guard let hit = lastScene?.hitTest(pointPt: pt) else {
            // Empty titlebar and chrome drag the window.
            return controller?.isWindowDragRegion(pointPt: pt) == true ? .dragsWindow : .missed
        }
        if hit.role == .group && controller?.isWindowDragRegion(pointPt: pt) == true { return .dragsWindow }
        if focusedElementID != hit.id && hasMarkedText() {
            inputContext?.discardMarkedText()
            controller?.mutateActiveTextEditor { $0.unmarkText() }
        }
        focusedElementID = hit.id
        controller?.handleAction(id: hit.id, pointPt: pt, modifiers: mods, clickCount: clickCount)
        requestRender(immediateWake: true)
        return .acted(hit.id)
    }

    /// The pointer moved with the button down. Only a press the controller took has a drag.
    public func pointerDragged(to pt: CGPoint) {
        pointerPt = pt
        guard held.press else { return }
        controller?.handlePointerDrag(pointPt: pt)
        requestRender()
    }

    /// The button came up.
    public func pointerUp(at pt: CGPoint) {
        guard held.pressEnded() else { return }
        controller?.handlePointerUp(pointPt: pt)
        requestRender()
    }

    /// A key went down. With ⌘ it's offered as a shortcut first, as AppKit does before it sends the key itself.
    public func keyPressed(_ key: KeyEvent) -> KeyOutcome {
        if key.modifiers.contains(.command), shortcutPressed(key) { return .handled }
        return plainKeyPressed(key)
    }

    /// A key came up. Only one the controller took going down is told to it.
    @discardableResult
    public func keyReleased(code: UInt16) -> Bool {
        guard let pressed = held.keyEnded(code: code) else { return false }
        controller?.handleKeyUp(pressed)
        requestRender(immediateWake: true)
        return true
    }

    /// Text from the keyboard, as the input method hands it over: `insertText(_:replacementRange:)` with no range.
    public func insertTyped(_ text: String) {
        insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    public override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        // While the page scrolls under a still pointer, what's under it isn't hovered.
        if (CACurrentMediaTime() - scroll.lastScrollTime) < 0.14 {
            pointerPt = pt
            return
        }
        pointerMoved(to: pt)
    }

    public override func mouseExited(with event: NSEvent) {
        pointerMoved(to: nil)
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if hasMarkedText(), inputContext?.handleEvent(event) == true {
            requestRender()
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        if pointerDown(at: pt, clickCount: event.clickCount, modifiers: mapModifiers(event.modifierFlags)) == .dragsWindow {
            window?.performDrag(with: event)
        }
    }

    /// What a press of the right button came to.
    public enum SecondaryOutcome {
        /// A menu to show where it was pressed: the controller's, or the text's own.
        case menu(NSMenu)
        /// A part took it, and hears the drag and the release.
        case held
        /// Nobody wanted it.
        case passed
    }

    /// The right button went down at `pt`.
    public func secondaryDown(at pt: CGPoint) -> SecondaryOutcome {
        pointerPt = pt
        let hit = lastScene?.hitTest(pointPt: pt)

        // If right-clicking directly inside an editable text field/area, focus it first
        if let h = hit, (h.role == .textField || h.role == .textArea || h.role == .searchField) {
            if controller?.activeTextInputContext?.id != h.id {
                if hasMarkedText() {
                    inputContext?.discardMarkedText()
                    controller?.mutateActiveTextEditor { $0.unmarkText() }
                }
                focusedElementID = h.id
                controller?.handleAction(id: h.id, pointPt: pt, modifiers: [], clickCount: 1)
                requestRender()
            }
        }

        let defaultMenu: NSMenu?
        if let h = hit, (h.role == .textField || h.role == .textArea || h.role == .searchField),
           controller?.activeTextInputContext != nil {
            let menu = NSMenu(title: "Edit")
            menu.addItem(withTitle: "Cut", action: #selector(cut(_:)), keyEquivalent: "")
            menu.addItem(withTitle: "Copy", action: #selector(copy(_:)), keyEquivalent: "")
            menu.addItem(withTitle: "Paste", action: #selector(paste(_:)), keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: "Select All", action: #selector(selectAll(_:)), keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: "Undo", action: #selector(undo(_:)), keyEquivalent: "")
            menu.addItem(withTitle: "Redo", action: #selector(redo(_:)), keyEquivalent: "")
            for item in menu.items { item.target = self }
            defaultMenu = menu
        } else if controller?.canCopyReadOnlySelection() == true {
            let menu = NSMenu(title: "Selection")
            let copyItem = NSMenuItem(title: "Copy", action: #selector(copy(_:)), keyEquivalent: "")
            copyItem.target = self
            menu.addItem(copyItem)
            defaultMenu = menu
        } else {
            defaultMenu = nil
        }

        if let finalMenu = controller?.contextMenu(at: pt, hit: hit, defaultMenu: defaultMenu), !finalMenu.items.isEmpty {
            return .menu(finalMenu)
        }
        if !held.press, controller?.componentRuntime?.captured != nil {
            held.secondaryTaken()
            return .held
        }
        return .passed
    }

    /// The pointer moved with the right button down. Only a press a part took has a drag.
    @discardableResult
    public func secondaryDragged(to pt: CGPoint) -> Bool {
        guard held.secondary else { return false }
        pointerPt = pt
        controller?.handlePointerDrag(pointPt: pt)
        requestRender()
        return true
    }

    /// The right button came up.
    @discardableResult
    public func secondaryUp(at pt: CGPoint) -> Bool {
        guard held.secondaryEnded() else { return false }
        controller?.handlePointerUp(pointPt: pt)
        requestRender()
        return true
    }

    public override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        switch secondaryDown(at: convert(event.locationInWindow, from: nil)) {
        case .menu(let menu):
            updateLayer()
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            requestRender()
        case .held:
            break
        case .passed:
            super.rightMouseDown(with: event)
        }
    }

    /// A part that took the right button's press hears the rest of it like any drag.
    public override func rightMouseDragged(with event: NSEvent) {
        if !secondaryDragged(to: convert(event.locationInWindow, from: nil)) { super.rightMouseDragged(with: event) }
    }

    public override func rightMouseUp(with event: NSEvent) {
        if !secondaryUp(at: convert(event.locationInWindow, from: nil)) { super.rightMouseUp(with: event) }
    }

    public override func quickLook(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if controller?.handleQuickLook(at: pt) == true {
            requestRender()
            return
        }
        super.quickLook(with: event)
    }

    public override func mouseDragged(with event: NSEvent) {
        if hasMarkedText(), inputContext?.handleEvent(event) == true {
            requestRender()
            return
        }
        pointerDragged(to: convert(event.locationInWindow, from: nil))
    }

    public override func mouseUp(with event: NSEvent) {
        if hasMarkedText(), inputContext?.handleEvent(event) == true {
            requestRender()
            return
        }
        pointerUp(at: convert(event.locationInWindow, from: nil))
    }

    public override func scrollWheel(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let isPrecise = event.hasPreciseScrollingDeltas
        let dx = Float(-event.scrollingDeltaX) * (isPrecise ? 1.0 : 10.0)
        let dy = Float(-event.scrollingDeltaY) * (isPrecise ? 1.0 : 10.0)
        processScrollEvent(
            deltaX: dx,
            deltaY: dy,
            locationPt: pt,
            isPrecise: isPrecise,
            phase: event.phase,
            momentumPhase: event.momentumPhase,
            timestamp: event.timestamp
        )
    }

    /// Unified precise/discrete scroll dispatcher (public for deterministic XCTest verification).
    public func processScrollEvent(
        deltaX dx: Float,
        deltaY dy: Float,
        locationPt pt: CGPoint,
        isPrecise: Bool,
        phase: NSEvent.Phase,
        momentumPhase: NSEvent.Phase,
        timestamp: TimeInterval? = nil
    ) {
        pointerPt = pt
        guard scroll.event(deltaX: dx, deltaY: dy, isPrecise: isPrecise, phase: phase, momentumPhase: momentumPhase, timestamp: timestamp,
                           sidewaysZone: { self.lastScene?.horizontalScrollZone(at: pt)?.id },
                           controller: controller, viewportPt: bounds.size) else { return }
        inputContext?.invalidateCharacterCoordinates()
        // The next vsync draws it. Drawing now, between vsyncs, would put the first frame of every
        // scroll off the display's cadence.
        requestRender()
    }

    /// Terminates an active phase-less precise scroll gesture (invoked on inactivity timeout or tests).
    public func finishStatelessScrollGesture() {
        if scroll.finishStateless() { requestRender() }
    }

    @objc func handleMagnification(_ recognizer: NSMagnificationGestureRecognizer) {
        let phase: NSEvent.Phase
        switch recognizer.state {
        case .began: phase = .began
        case .changed: phase = .changed
        case .ended, .cancelled: phase = .ended
        default: return
        }
        let delta = Float(recognizer.magnification)
        recognizer.magnification = 0
        pinched(by: delta, phase: phase)
    }

    /// Two fingers moved apart by `delta` of the size they started at, or together with one below zero.
    public func pinched(by delta: Float, phase: NSEvent.Phase = .changed) {
        controller?.handlePinch(magnificationDelta: delta, phase: phase, timestamp: CACurrentMediaTime())
        requestRender()
    }

    private func cycleKeyboardFocus(backward: Bool) -> Bool {
        guard let scene = lastScene else { return false }
        let modalTrapped = controller?.isModalOverlayOpen ?? false
        var parts = Set<String>()
        let focusable = scene.hitRegions.filter { r in
            if let takesTab = components.takesTab(r.id) { return takesTab && parts.insert(r.id).inserted }
            guard r.isEnabled else { return false }
            if modalTrapped && r.zOrder < 190 { return false }
            switch r.role {
            case .button, .toggle, .tab, .slider, .popUpButton, .textField, .textArea, .searchField:
                return r.rectPt.width >= 6 && r.rectPt.height >= 6
            default:
                return false
            }
        }
        guard !focusable.isEmpty else { return false }
        if let cur = focusedElementID, let idx = focusable.firstIndex(where: { $0.id == cur }) {
            let nextIdx = backward
                ? (idx - 1 + focusable.count) % focusable.count
                : (idx + 1) % focusable.count
            focusedElementID = focusable[nextIdx].id
        } else {
            focusedElementID = (backward ? focusable.last : focusable.first)?.id
        }
        return true
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown, event.modifierFlags.contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }
        // Do not steal Command shortcuts while an embedded SwiftUI subview/responder owns focus
        if let fr = window?.firstResponder, fr !== self, fr !== window {
            if let v = fr as? NSView, v.isDescendant(of: self) {
                return super.performKeyEquivalent(with: event)
            }
            if fr is NSTextView {
                return super.performKeyEquivalent(with: event)
            }
        }
        return shortcutPressed(keyEvent(event)) || super.performKeyEquivalent(with: event)
    }

    private func keyEvent(_ event: NSEvent) -> KeyEvent {
        KeyEvent(
            keyCode: event.keyCode,
            characters: event.characters ?? "",
            charactersIgnoringModifiers: event.charactersIgnoringModifiers ?? "",
            modifiers: mapModifiers(event.modifierFlags),
            isRepeat: event.isARepeat
        )
    }

    /// A ⌘ key the controller takes as a shortcut. It's told no release: AppKit sends none while ⌘ is down.
    private func shortcutPressed(_ keyEv: KeyEvent) -> Bool {
        let prevEditorID = controller?.activeTextInputContext?.id
        let hadMarked = hasMarkedText()
        guard controller?.handleKeyDown(keyEv) == true else { return false }
        let nextEditorID = controller?.activeTextInputContext?.id
        if hadMarked && prevEditorID != nextEditorID {
            inputContext?.discardMarkedText()
        }
        window?.makeFirstResponder(self)
        loop.restartCaret(at: CACurrentMediaTime())
        if let activeID = nextEditorID {
            focusedElementID = activeID
        } else if prevEditorID != nil {
            focusedElementID = nil
        }
        syncCaretBlinkTimer()
        requestRender(immediateWake: true)
        return true
    }

    /// A key as `keyDown` gets it: the controller first, then Tab between controls, then Space or Return on the
    /// one with the focus. What's left is the edited text's, or nobody's.
    private func plainKeyPressed(_ keyEv: KeyEvent) -> KeyOutcome {
        loop.restartCaret(at: CACurrentMediaTime())
        let activeTextBefore = controller?.activeTextInputContext
        if controller?.handleKeyDown(keyEv) == true {
            held.keyTaken(keyEv)
            if let activeID = controller?.activeTextInputContext?.id {
                focusedElementID = activeID
            } else if activeTextBefore != nil {
                focusedElementID = nil
            }
            syncCaretBlinkTimer()
            requestRender(immediateWake: true)
            return .handled
        }
        let activeText = controller?.activeTextInputContext
        // Keyboard Tab / Shift+Tab focus loop across interactive controls (except multiline Tab indent)
        if keyEv.keyCode == 48 {
            let backward = keyEv.modifiers.contains(.shift)
            if activeText == nil || activeText?.multiline == false || backward {
                if cycleKeyboardFocus(backward: backward) {
                    if let fid = focusedElementID,
                       let region = lastScene?.hitRegions.first(where: { $0.id == fid }),
                       (region.role == .textField || region.role == .textArea || region.role == .searchField) {
                        if controller?.activeTextInputContext?.id != region.id && hasMarkedText() {
                            inputContext?.discardMarkedText()
                            controller?.mutateActiveTextEditor { $0.unmarkText() }
                        }
                        controller?.handleAction(id: region.id, pointPt: CGPoint(x: region.rectPt.midX, y: region.rectPt.midY), modifiers: [], clickCount: 1)
                    }
                    syncCaretBlinkTimer()
                    requestRender()
                    return .handled
                }
            }
        }
        // Space or Return activates the keyboard-focused button/tab/toggle when not editing text
        if activeText == nil, (keyEv.keyCode == 36 || keyEv.keyCode == 49),
           let fid = focusedElementID,
           let region = lastScene?.hitRegions.first(where: { $0.id == fid && $0.isEnabled }) {
            performAccessibilityPress(regionID: region.id, centerPt: CGPoint(x: region.rectPt.midX, y: region.rectPt.midY))
            return .handled
        }
        return activeText != nil ? .text : .unhandled
    }

    public override func keyDown(with event: NSEvent) {
        // Escape during active IME composition cancels marked text FIRST before switching logical focus!
        if event.keyCode == 53 && controller?.activeTextInputContext != nil && hasMarkedText() {
            loop.restartCaret(at: CACurrentMediaTime())
            interpretKeyEvents([event])
            ensureActiveEditorCaretVisible()
            requestRender()
            return
        }
        switch plainKeyPressed(keyEvent(event)) {
        case .handled:
            break
        case .text:
            interpretKeyEvents([event])
            ensureActiveEditorCaretVisible()
            requestRender()
        case .unhandled:
            super.keyDown(with: event)
        }
    }

    public override func keyUp(with event: NSEvent) {
        if !keyReleased(code: event.keyCode) { super.keyUp(with: event) }
    }

    public override func flagsChanged(with event: NSEvent) {
        // AppKit sends no key-up for a key let go while ⌘ is down.
        if event.modifierFlags.contains(.command) { releaseHeldKeys() }
        super.flagsChanged(with: event)
    }

    private func releaseHeldKeys() {
        let keys = held.takeKeys()
        guard !keys.isEmpty else { return }
        for key in keys { controller?.handleKeyUp(key) }
        requestRender()
    }

    /// The window stopped being key. A button or key that was down then is never reported up, so everything held is
    /// let go here: the press, the right button, the scroll gesture in hand, and the keys. A harness with no window
    /// calls this to say the same.
    public func windowResignedKey() {
        held.dropButtons()
        scroll.forgetGesture()
        controller?.cancelActiveGestures()
        releaseHeldKeys()
        requestRender()
    }
}
#endif
