#if os(macOS)
import Accessibility
import AppKit
import Foundation
import ZeroKitCore
import ZeroKitUI

/// Ties a page's `UIRuntime` to its canvas: frames, a wake for the next timer, one shared idea of
/// focus, and the component tree as VoiceOver sees it. Does nothing for a page without one.
///
/// Like the bridge it extends, it builds nothing until an accessibility client asks, then at most
/// once per scene. Elements are nested as the parts are and stay the same objects while their parts
/// are on screen.
@MainActor
public final class ZeroKitComponentHost {
    private weak var canvas: ZeroKitCanvasView?
    private weak var attached: UIRuntime?
    private var wake: Timer?
    /// `systemUptime` less the runtime's time, as of the last frame.
    private var clockOffset: Double?
    private var isSettlingFocus = false
    private var hasFocusNotice = false

    private var ids: [String: PartRef] = [:]
    /// The hit regions that are text editors.
    private var editors: Set<String> = []
    private var windowNotices: [NSObjectProtocol] = []
    private var idsGeneration: UInt64?
    private var elements: [PartRef: ZeroKitComponentElement] = [:]
    private var reported: [PartRef: Facts] = [:]
    private var isReportScheduled = false

    /// Hears each accessibility notification as it's posted, for tests: the element's ID, or nil for
    /// the canvas, and the notification.
    public var onNotification: ((String?, NSAccessibility.Notification) -> Void)?

    init(canvas: ZeroKitCanvasView) { self.canvas = canvas }

    deinit { for notice in windowNotices { NotificationCenter.default.removeObserver(notice) } }

    var runtime: UIRuntime? { canvas?.controller?.componentRuntime }

    // MARK: Frames and timers

    /// Takes over the runtime's platform hooks. Repeats do nothing.
    func attach() {
        let runtime = runtime
        guard runtime !== attached else { return }
        if let old = attached {
            old.onInvalidate = {}
            old.onAnnounce = { _, _ in }
            old.onReveal = { _ in }
            old.onFocusChange = { _ in }
            old.focusIsElsewhere = { false }
        }
        attached = runtime
        wake?.invalidate()
        wake = nil
        clockOffset = nil
        for notice in windowNotices { NotificationCenter.default.removeObserver(notice) }
        windowNotices = []
        guard let runtime else { return }
        // For any window, compared as it's posted: the canvas may move to another one.
        for (name, isKey) in [(NSWindow.didBecomeKeyNotification, true), (NSWindow.didResignKeyNotification, false)] {
            windowNotices.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] notice in
                let window = (notice.object as? NSWindow).map(ObjectIdentifier.init)
                MainActor.assumeIsolated {
                    guard let self, let own = self.canvas?.window, ObjectIdentifier(own) == window else { return }
                    self.attached?.windowChanged(isKey: isKey)
                }
            })
        }
        runtime.reducesMotion = canvas?.reduceMotion ?? false
        runtime.onInvalidate = { [weak self] in self?.canvas?.requestRender() }
        runtime.onAnnounce = { [weak self] in self?.announce($0, $1) }
        runtime.onReveal = { [weak self] in _ = self?.canvas?.controller?.scrollRegionToVisible(regionID: $0.description) }
        runtime.onFocusChange = { [weak self] in self?.focusChanged($0) }
        runtime.focusIsElsewhere = { [weak self] in
            guard let self, let id = self.canvas?.focusedElementID else { return false }
            return !self.owns(id)
        }
    }

    /// The canvas built a scene, so the runtime's time and tree are current.
    func frameBuilt() {
        attach()
        guard let canvas, let runtime else { return }
        runtime.reducesMotion = canvas.reduceMotion
        clockOffset = canvas.window?.isVisible == true ? ProcessInfo.processInfo.systemUptime - runtime.now : nil
        scheduleWake(for: runtime)
        guard canvas.axBridge.hasBeenQueried else {
            hasFocusNotice = false
            return
        }
        if hasFocusNotice {
            hasFocusNotice = false
            canvas.axBridge.notifyFocusChanged()
            onNotification?(canvas.focusedElementID, .focusedUIElementChanged)
        }
        scheduleReport()
    }

    /// One wake for the next timer, so the canvas can sleep at 0 Hz until it's due. The frame it
    /// asks for steps the runtime, and building it schedules the wake after.
    private func scheduleWake(for runtime: UIRuntime) {
        guard let due = runtime.nextTimer else {
            wake?.invalidate()
            wake = nil
            return
        }
        let date = Date(timeIntervalSinceNow: max(0, due - runtime.now))
        if let wake, wake.isValid, abs(wake.fireDate.timeIntervalSince(date)) < 0.002 { return }
        wake?.invalidate()
        let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.canvas?.requestRender() }
        }
        RunLoop.main.add(timer, forMode: .common)
        wake = timer
    }

    /// Brings the runtime up to the present before accessibility input, which may come long after the
    /// last frame, so a timer it starts counts from now.
    private func syncClock() {
        guard let runtime, let clockOffset, !runtime.needsFrames else { return }
        runtime.advance(by: ProcessInfo.processInfo.systemUptime - clockOffset - runtime.now)
    }

    // MARK: Parts by hit region ID

    /// The bound part a hit region stands for.
    private func ref(_ id: String) -> PartRef? {
        guard let canvas, let runtime else { return nil }
        if idsGeneration != canvas.sceneGeneration {
            idsGeneration = canvas.sceneGeneration
            ids = Dictionary(runtime.tree.ordered.map { ($0.ref.description, $0.ref) }) { first, _ in first }
        }
        return ids[id]
    }

    func owns(_ id: String) -> Bool { ref(id) != nil }

    /// Whether the canvas's Tab order stops at a hit region, or nil if it isn't a part's.
    func takesTab(_ id: String) -> Bool? {
        ref(id).map { runtime?.part($0)?.focusPolicy == .tabStop }
    }

    // MARK: Focus

    /// What the canvas's `focusedElementID` becomes when it's set to `id`. The runtime decides about
    /// its parts: naming one focuses it there, nil leaves focus on whichever part has it, and naming
    /// one of the page's own regions takes it away.
    func settleFocus(_ id: String?) -> String? {
        guard let runtime, !isSettlingFocus else { return id }
        isSettlingFocus = true
        defer { isSettlingFocus = false }
        if let id {
            if let part = ref(id) ?? runtime.focused.flatMap({ $0.description == id ? $0 : nil }) {
                if runtime.focused != part { runtime.focus(part) }
                return runtime.focused?.description
            }
            if runtime.focused != nil { runtime.focus(nil) }
            return runtime.focused?.description ?? id
        }
        return runtime.focused?.description
    }

    /// With parts on the page, focus is reported once the next scene has an element for it.
    func defersFocusNotice() -> Bool {
        guard runtime != nil else { return false }
        hasFocusNotice = true
        return true
    }

    private func focusChanged(_ ref: PartRef?) {
        guard !isSettlingFocus, let canvas else { return }
        // Losing a part's focus leaves the page's own regions alone.
        if ref == nil, let id = canvas.focusedElementID, !owns(id) { return }
        canvas.focusedElementID = ref?.description
    }

    // MARK: Projection

    /// The canvas's accessibility children: the page's own, and the parts, each where it was drawn.
    /// While a modal layer is open there's nothing but its content and the layers above it.
    func merged(with own: [ZeroKitAXElement], regions: [HitRegion], aboveZ: Int?) -> [ZeroKitAXElement] {
        guard let canvas, let runtime else { return own }
        editors = Set(regions.filter { $0.role == .textField || $0.role == .searchField || $0.role == .textArea }.map(\.id))
        var seen: Set<PartRef> = []
        var top: [ZeroKitAXElement] = []
        if let scope = runtime.layers.scope, scope.contains(where: { runtime.tree[$0] != nil }) {
            for ref in scope {
                // A layer drawn inside another in scope is reached through it.
                let around = runtime.tree.path(from: ref).dropFirst()
                guard let node = runtime.tree[ref], !scope.contains(where: around.contains) else { continue }
                top += project(node, &seen)
            }
        } else {
            let own = Dictionary(own.map { ($0.regionID, $0) }) { first, _ in first }
            var roots = Dictionary(runtime.tree.roots.map { ($0.ref.description, $0) }) { first, _ in first }
            for region in regions {
                if let element = own[region.id] {
                    top.append(element)
                } else if let root = roots.removeValue(forKey: region.id), root.z >= aboveZ ?? .min {
                    top += project(root, &seen)
                }
            }
        }
        for element in top where element is ZeroKitComponentElement { element.setAccessibilityParent(canvas) }
        for (ref, element) in elements where !seen.contains(ref) { element.invalidate() }
        elements = elements.filter { seen.contains($0.key) }
        for element in elements.values { link(element) }
        return top
    }

    /// The elements a node amounts to: one, holding those inside it; or, for a part that means
    /// nothing by itself, just those inside it.
    private func project(_ node: ComponentNode, _ seen: inout Set<PartRef>) -> [ZeroKitComponentElement] {
        let semantics = node.part.semantics
        guard !semantics.isHidden, let canvas else { return [] }
        let role = node.part.role
        let name = name(of: node, role: role, semantics: semantics)
        guard role != nil || name != nil else { return node.children.flatMap { project($0, &seen) } }
        var children = node.children.flatMap { project($0, &seen) }
        if role?.speaksForContent == true {
            // Its text and decoration are already in its name. What can be used by itself stays.
            for child in children where !child.isOperable { seen.remove(child.ref) }
            children.removeAll { !$0.isOperable }
        }
        let isEmpty = node.frame.width < 1 || node.frame.height < 1
        if isEmpty, children.isEmpty, runtime?.focused != node.ref { return [] }
        seen.insert(node.ref)
        let element = elements[node.ref] ?? ZeroKitComponentElement(ref: node.ref, canvas: canvas, host: self)
        elements[node.ref] = element
        element.update(node: node, role: role, name: name, semantics: semantics, isText: editors.contains(node.ref.description),
                       help: semantics.describedBy.flatMap { runtime?.tree[$0] }.flatMap(text), children: children)
        return [element]
    }

    private func name(of node: ComponentNode, role: Role?, semantics: Semantics) -> String? {
        if let labels = semantics.labelledBy.flatMap({ runtime?.tree[$0] }), let text = text(of: labels) { return text }
        if let label = semantics.label, !label.isEmpty { return label }
        return role?.isNamedByContent == true ? contentText(of: node) : nil
    }

    /// What a part says as text: its own label or value, or else that of the parts inside it.
    private func text(of node: ComponentNode) -> String? {
        let semantics = node.part.semantics
        if let own = semantics.label ?? semantics.value, !own.isEmpty { return own }
        return contentText(of: node)
    }
    private func contentText(of node: ComponentNode) -> String? {
        var parts = node.children.filter { !$0.part.semantics.isHidden }.compactMap(text)
        // What was drawn in it and is no part: `ZeroKitRenderer.says`.
        if let drawn = node.text { parts.insert(drawn, at: 0) }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Relations between elements, once all of them exist.
    private func link(_ element: ZeroKitComponentElement) {
        let semantics = element.semantics
        element.setAccessibilityLinkedUIElements(semantics.controls.flatMap { runtime?.tree[$0] }.map(outermost) ?? [])
        element.setAccessibilitySharedFocusElements(semantics.activeDescendant.flatMap { elements[$0] }.map { [$0] } ?? [])
        guard let role = element.role, role.isCollection else { return }
        let inside = element.descendants
        element.setAccessibilitySelectedChildren(inside.filter { $0.semantics.isSelected == true })
        guard role == .table || role == .grid || role == .tree else { return }
        let rows = inside.filter { $0.role == .row || $0.role == .treeItem }
        element.setAccessibilityRows(rows)
        element.setAccessibilityVisibleRows(rows)
        element.setAccessibilitySelectedRows(rows.filter { $0.semantics.isSelected == true })
        element.setAccessibilityRowCount(rows.compactMap(\.semantics.setSize).first ?? rows.count)
        guard role != .tree else { return }
        var columns = 0
        for (index, row) in rows.enumerated() {
            let at = row.semantics.position.map { $0 - 1 } ?? index
            row.setAccessibilityIndex(at)
            let cells = row.descendants.filter { $0.role?.isCell == true }
            columns = max(columns, cells.count)
            for (column, cell) in cells.enumerated() {
                cell.setAccessibilityRowIndexRange(NSRange(location: at, length: 1))
                cell.setAccessibilityColumnIndexRange(NSRange(location: cell.semantics.position.map { $0 - 1 } ?? column, length: 1))
            }
        }
        element.setAccessibilityColumnCount(columns)
        element.setAccessibilityColumnHeaderUIElements(inside.filter { $0.role == .columnHeader })
    }

    /// A part's element or, for one that is nothing by itself, those of the parts inside it.
    private func outermost(_ node: ComponentNode) -> [ZeroKitComponentElement] {
        elements[node.ref].map { [$0] } ?? node.children.flatMap(outermost)
    }

    func element(_ id: String) -> ZeroKitComponentElement? { ref(id).flatMap { elements[$0] } }

    /// The part's element, or the closest one around it that has one.
    private func closestElement(to ref: PartRef) -> ZeroKitComponentElement? {
        runtime?.tree.path(from: ref).lazy.compactMap { self.elements[$0] }.first
    }

    func element(at point: CGPoint) -> ZeroKitComponentElement? {
        runtime?.tree.hit(point).flatMap { closestElement(to: $0.ref) }
    }

    /// Whether a part is drawn over one of the page's own regions at a point.
    func covers(_ region: HitRegion, at point: CGPoint) -> Bool {
        guard let runtime, let node = runtime.tree.hit(point), let regions = canvas?.lastScene?.hitRegions else { return false }
        guard node.z == region.zOrder else { return node.z > region.zOrder }
        let path = Set(runtime.tree.path(from: node.ref).map(\.description))
        let part = regions.lastIndex { path.contains($0.id) } ?? 0
        return part > regions.lastIndex { $0.id == region.id } ?? 0
    }

    /// Where VoiceOver's keyboard focus is: the focused part or, in a list that keeps focus while a
    /// current item moves, that item. A text field stays the focus, so typing in it is still read.
    func focusedElement(_ id: String) -> ZeroKitComponentElement? {
        guard let ref = ref(id), let element = closestElement(to: ref) else { return nil }
        guard !element.isText, let current = element.semantics.activeDescendant else { return element }
        return elements[current] ?? element
    }

    // MARK: Input

    fileprivate func perform(_ action: AccessibilityAction, on ref: PartRef) -> Bool {
        guard let runtime else { return false }
        syncClock()
        let taken = runtime.accessibility(action, on: ref)
        canvas?.requestRender()
        return taken
    }

    fileprivate func dismiss(_ ref: PartRef) -> Bool {
        guard let runtime else { return false }
        for part in runtime.tree.path(from: ref) where perform(.dismiss, on: part) { return true }
        return runtime.layers.escape(.accessibility(.dismiss))
    }

    /// Confirms a text field as Return does: the key goes to the part, and one it doesn't take is the page's
    /// submit. An input method composing text keeps its Return, so nothing is confirmed then.
    fileprivate func confirm(_ ref: PartRef) -> Bool {
        guard let runtime, let canvas, !canvas.hasMarkedText() else { return false }
        // Before the focus moves: a timer that starts would otherwise count from the last frame.
        syncClock()
        guard runtime.focus(ref) else { return false }
        if !runtime.key(KeyPress(.enter)) { canvas.controller?.handleTextInputSubmit() }
        canvas.requestRender()
        return true
    }

    /// Opens or closes a branch as its arrow keys do. WAI-ARIA has rows and tree items answer Right and
    /// Left, while a press may also select.
    fileprivate func disclose(_ isOpen: Bool, _ ref: PartRef) {
        guard let runtime, runtime.focus(ref) else { return }
        syncClock()
        runtime.key(KeyPress(isOpen == (runtime.layoutDirection == .leftToRight) ? .right : .left))
        canvas?.requestRender()
    }

    /// Whether a part or one around it has a menu to show.
    fileprivate func hasMenu(_ ref: PartRef) -> Bool {
        runtime?.tree.path(from: ref).contains {
            guard let semantics = runtime?.part($0)?.semantics else { return false }
            return semantics.hasPopup == .menu && !semantics.isDisabled
        } ?? false
    }

    fileprivate func isInLayer(_ ref: PartRef) -> Bool {
        runtime?.layers.layers.contains { runtime?.isInside(ref, $0.content) == true } ?? false
    }

    fileprivate func setFocus(_ isFocused: Bool, on ref: PartRef) {
        guard let runtime else { return }
        syncClock()
        if isFocused {
            if runtime.focus(ref) { runtime.reveal(ref) }
        } else if runtime.focused == ref {
            runtime.focus(nil)
        }
        canvas?.requestRender()
    }

    // MARK: Notifications

    /// What of an element clients are told about when it changes.
    private struct Facts: Equatable {
        var name: String?
        var value: String?
        var isExpanded: Bool?
        var isSelected: Bool?
        var isEnabled: Bool
        var activeDescendant: PartRef?
        var collection: PartRef?
    }

    /// Frames can come 120 times a second, so changes are gathered for a tenth of one.
    private func scheduleReport() {
        guard !isReportScheduled else { return }
        isReportScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.isReportScheduled = false
            self?.reportChanges()
        }
    }

    /// Posts what changed since the last report.
    public func reportChanges() {
        guard let canvas, runtime != nil else { return }
        _ = canvas.axBridge.children()
        let old = reported
        reported = elements.mapValues { element in
            Facts(name: element.name, value: element.spokenValue, isExpanded: element.semantics.isExpanded,
                  isSelected: element.semantics.isSelected, isEnabled: !element.semantics.isDisabled,
                  activeDescendant: element.semantics.activeDescendant,
                  collection: element.semantics.isSelected == nil ? nil : element.collection?.ref)
        }
        guard !old.isEmpty else { return }
        var added: [ZeroKitComponentElement] = []
        var reselected: Set<PartRef> = []
        for (ref, facts) in reported.sorted(by: { $0.key.description < $1.key.description }) {
            guard let element = elements[ref] else { continue }
            guard let was = old[ref] else {
                added.append(element)
                continue
            }
            guard was != facts else { continue }
            if was.value != facts.value { post(element, .valueChanged) }
            if was.name != facts.name { post(element, .titleChanged) }
            if was.isExpanded != facts.isExpanded {
                let isRow = element.role == .treeItem || element.role == .row
                post(element, isRow ? (facts.isExpanded == true ? .rowExpanded : .rowCollapsed) : .expandedChanged)
            }
            if was.isSelected != facts.isSelected, let collection = facts.collection { reselected.insert(collection) }
            if was.activeDescendant != facts.activeDescendant, canvas.focusedElementID == ref.description {
                if let current = facts.activeDescendant.flatMap({ elements[$0] }) {
                    if element.isText {
                        if let collection = current.collection { reselected.insert(collection.ref) }
                    } else {
                        post(current, .focusedUIElementChanged)
                    }
                }
            }
        }
        for ref in reselected {
            guard let element = elements[ref] else { continue }
            let hasRows = element.role == .tree || element.role == .table || element.role == .grid
            post(element, hasRows ? .selectedRowsChanged : .selectedChildrenChanged)
        }
        if !added.isEmpty || old.contains(where: { reported[$0.key] == nil }) {
            NSAccessibility.post(element: canvas, notification: .layoutChanged, userInfo: [.uiElements: added])
            onNotification?(nil, .layoutChanged)
        }
    }

    private func post(_ element: ZeroKitComponentElement, _ notification: NSAccessibility.Notification) {
        NSAccessibility.post(element: element, notification: notification)
        onNotification?(element.regionID, notification)
    }

    private func announce(_ message: String, _ priority: AnnouncementPriority) {
        guard let canvas else { return }
        let level: NSAccessibilityPriorityLevel = priority == .assertive ? .high : .medium
        NSAccessibility.post(element: canvas.window ?? canvas, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: level.rawValue])
        onNotification?(nil, .announcementRequested)
    }
}

/// One part as an accessibility element. Text editing is the bridge's, through the controller's
/// `textEditorContext(forRegionID:)`, whose ID for a part is its `ref.description`.
@MainActor
public final class ZeroKitComponentElement: ZeroKitAXElement, @preconcurrency AXCustomContentProvider {
    public let ref: PartRef
    private weak var canvas: ZeroKitCanvasView?
    private weak var host: ZeroKitComponentHost?
    private var node: ComponentNode?
    fileprivate private(set) var role: Role?
    fileprivate private(set) var name: String?
    fileprivate private(set) var semantics = Semantics()
    private var content: [AXCustomContent] = []

    init(ref: PartRef, canvas: ZeroKitCanvasView, host: ZeroKitComponentHost) {
        self.ref = ref
        self.canvas = canvas
        self.host = host
        super.init(id: ref.description, hostView: canvas)
    }

    public override func invalidate() {
        super.invalidate()
        node = nil
    }

    // MARK: Facts

    fileprivate var part: AnyPart? { node?.part }
    private var editor: TextEditorState? { canvas?.controller?.textEditorContext(forRegionID: regionID)?.state }
    /// The text as it's read out. The part's own, where some of it isn't text, like a tag.
    private var text: String? { editor.map { $0.attachments.isEmpty ? $0.text : semantics.value ?? $0.text } ?? semantics.value }
    /// The part is drawn as a text editor, focused or not.
    fileprivate private(set) var isText = false
    fileprivate var isOperable: Bool {
        guard let part else { return false }
        return part.hasPress || part.focusPolicy != .none || !semantics.customActions.isEmpty
    }
    private var isAdjustable: Bool {
        switch role {
        case .slider, .spinButton: true
        case .scrollbar, .separator: semantics.numericValue != nil
        default: false
        }
    }
    private var canDisclose: Bool { role == .treeItem && semantics.isExpanded != nil && !semantics.isDisabled }
    private var children: [ZeroKitComponentElement] { accessibilityChildren() as? [ZeroKitComponentElement] ?? [] }
    /// Those inside it, down to and including the edges of collections nested in it.
    fileprivate var descendants: [ZeroKitComponentElement] {
        children.flatMap { [$0] + ($0.role?.isCollection == true ? [] : $0.descendants) }
    }
    /// The closest collection around it.
    fileprivate var collection: ZeroKitComponentElement? {
        var next = accessibilityParent() as? ZeroKitComponentElement
        while let element = next, element.role?.isCollection != true { next = element.accessibilityParent() as? ZeroKitComponentElement }
        return next
    }
    fileprivate var spokenValue: String? { semantics.value ?? accessibilityValue().map { "\($0)" } }

    // MARK: Projection

    fileprivate func update(node: ComponentNode, role: Role?, name: String?, semantics: Semantics, isText: Bool, help: String?,
                            children: [ZeroKitComponentElement]) {
        self.node = node
        self.role = role
        self.name = name
        self.semantics = semantics
        self.isText = isText
        let native = (role ?? .group).native(for: semantics, isText: isText)
        // The bridge's text protocol reads the region, by role. Everything else is set below.
        update(from: HitRegion(id: regionID, rectPt: node.frame, clipRectPt: node.clip, zOrder: node.z,
                               role: isText ? role?.textRole ?? .textField : .group,
                               label: name ?? "", value: isText ? text : nil),
               parent: canvas)
        setAccessibilityRole(native.role)
        setAccessibilitySubrole(native.subrole)
        setAccessibilityRoleDescription(native.description ?? native.role.description(with: native.subrole))
        // Static text is its value, and a label too would be read twice.
        setAccessibilityLabel(role == .text || role == .option ? nil : name)
        setAccessibilityTitle(role == .heading ? name : nil)
        let hints = [semantics.help, help].compactMap { $0 }.filter { !$0.isEmpty }
        setAccessibilityHelp(hints.isEmpty ? nil : hints.joined(separator: ", "))
        setAccessibilityEnabled(!semantics.isDisabled)
        setAccessibilityValueDescription(semantics.numericValue == nil ? nil : semantics.value)
        setAccessibilityMinValue(semantics.range.map { NSNumber(value: $0.lowerBound) })
        setAccessibilityMaxValue(semantics.range.map { NSNumber(value: $0.upperBound) })
        setAccessibilityPlaceholderValue(semantics.placeholder)
        setAccessibilityRequired(semantics.isRequired)
        setAccessibilitySelected(semantics.isSelected ?? false)
        setAccessibilityExpanded(semantics.isExpanded ?? false)
        setAccessibilityModal(semantics.isModal)
        setAccessibilityOrientation(semantics.orientation.map { $0 == .vertical ? .vertical : .horizontal } ?? .unknown)
        setAccessibilityIndex(semantics.position.map { $0 - 1 } ?? NSNotFound)
        if role == .treeItem {
            super.setAccessibilityDisclosed(semantics.isExpanded ?? false)
            setAccessibilityDisclosureLevel((semantics.level ?? 1) - 1)
        }
        setAccessibilityCustomActions(semantics.customActions.map { action in
            NSAccessibilityCustomAction(name: action) { [weak self] in
                guard let self else { return false }
                return self.host?.perform(.custom(action), on: self.ref) ?? false
            }
        })
        content = customContent()
        for child in children { child.setAccessibilityParent(self) }
        setAccessibilityChildren(children)
    }

    /// Meanings AppKit has no attribute for, which VoiceOver reads after the element.
    private func customContent() -> [AXCustomContent] {
        var content: [AXCustomContent] = []
        func add(_ label: String, _ value: String, _ importance: AXCustomContent.Importance = .high) {
            let item = AXCustomContent(label: label, value: value)
            item.importance = importance
            content.append(item)
        }
        if semantics.isInvalid { add("Validity", "invalid data") }
        // A menu item's mark has no attribute here, and an option's value is its text.
        if role == .menuItemCheckbox || role == .menuItemRadio || role == .option, let checked = semantics.checked, checked != .off {
            add("State", checked == .mixed ? "mixed" : "checked")
        }
        if semantics.isBusy { add("Status", "busy") }
        if semantics.isReadOnly { add("Editing", "read-only") }
        if let position = semantics.position, let size = semantics.setSize { add("Position", "\(position) of \(size)") }
        if semantics.isMultiselectable { add("Selection", "multiple", .default) }
        if let shortcut = semantics.shortcut { add("Shortcut", shortcut, .default) }
        return content
    }
    public var accessibilityCustomContent: [AXCustomContent]! {
        get { content }
        set { content = newValue ?? [] }
    }

    public override func accessibilityValue() -> Any? {
        if isText { return text ?? "" }
        if let number = semantics.numericValue { return NSNumber(value: number) }
        if role == .heading { return semantics.level.map { NSNumber(value: $0) } }
        // Options export as text, whose value is what's read.
        if role == .text || role == .option { return semantics.value ?? name }
        if let checked = semantics.checked { return NSNumber(value: checked == .mixed ? 2 : checked == .on ? 1 : 0) }
        if let isPressed = semantics.isPressed { return NSNumber(value: isPressed ? 1 : 0) }
        if role == .tab || role == .radio { return NSNumber(value: semantics.isSelected == true ? 1 : 0) }
        return semantics.value
    }

    public override func accessibilityFrame() -> NSRect {
        guard let canvas, let window = canvas.window, let node else { return .zero }
        // Scrolled out of view, an element still says where it is.
        let visible = node.clip.map(node.frame.intersection) ?? node.frame
        return window.convertToScreen(canvas.convert(visible.isEmpty ? node.frame : visible, to: nil))
    }

    public override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        guard let part else { return false }
        switch selector {
        case #selector(accessibilityPerformPress): return part.hasPress && !semantics.isDisabled
        case #selector(accessibilityPerformConfirm): return isText
        case #selector(accessibilityPerformIncrement), #selector(accessibilityPerformDecrement):
            return isAdjustable && !semantics.isDisabled && !semantics.isReadOnly
        case #selector(accessibilityPerformShowMenu):
            return semantics.hasPopup != nil && !semantics.isDisabled || host?.hasMenu(ref) == true
        case #selector(accessibilityPerformCancel): return host?.isInLayer(ref) ?? false
        case #selector(setAccessibilityFocused(_:)): return part.focusPolicy != .none
        case #selector(setAccessibilityValue(_:)):
            return (isText || isAdjustable) && !semantics.isDisabled && !semantics.isReadOnly
        case #selector(isAccessibilityExpanded): return semantics.isExpanded != nil
        case #selector(setAccessibilityDisclosed(_:)): return canDisclose
        case #selector(isAccessibilitySelected): return semantics.isSelected != nil
        case #selector(isAccessibilityRequired): return semantics.isRequired || isText
        case #selector(isAccessibilityModal): return semantics.isModal
        case #selector(isAccessibilityDisclosed), #selector(accessibilityDisclosureLevel): return role == .treeItem
        case #selector(accessibilityOrientation): return semantics.orientation != nil
        case #selector(NSAccessibilityRow.accessibilityIndex): return semantics.position != nil || role == .row
        case #selector(accessibilityMinValue), #selector(accessibilityMaxValue): return semantics.range != nil
        case #selector(accessibilityValueDescription): return semantics.numericValue != nil && semantics.value != nil
        case #selector(accessibilityPlaceholderValue): return semantics.placeholder != nil
        case #selector(accessibilityHelp): return accessibilityHelp() != nil
        case #selector(accessibilityLinkedUIElements): return accessibilityLinkedUIElements()?.isEmpty == false
        case #selector(accessibilitySharedFocusElements): return accessibilitySharedFocusElements()?.isEmpty == false
        case #selector(accessibilityCustomActions): return !semantics.customActions.isEmpty
        case #selector(accessibilityNumberOfCharacters), #selector(accessibilitySelectedTextRange),
             #selector(accessibilitySelectedText), #selector(accessibilityVisibleCharacterRange): return isText
        case #selector(accessibilitySelectedChildren): return role?.isCollection == true
        default: return super.isAccessibilitySelectorAllowed(selector)
        }
    }

    /// AppKit counts any attribute whose setter a class overrides as settable, so say which are.
    @available(macOS, deprecated: 10.10)
    public override func accessibilityIsAttributeSettable(_ attribute: NSAccessibility.Attribute) -> Bool {
        switch attribute {
        case .value: isAccessibilitySelectorAllowed(#selector(setAccessibilityValue(_:)))
        case .focused: isAccessibilitySelectorAllowed(#selector(setAccessibilityFocused(_:)))
        case .disclosing: canDisclose
        default: super.accessibilityIsAttributeSettable(attribute)
        }
    }

    // MARK: Actions

    public override func isAccessibilityFocused() -> Bool { node != nil && canvas?.focusedElementID == regionID }
    public override func setAccessibilityFocused(_ focused: Bool) { if node != nil { host?.setFocus(focused, on: ref) } }

    public override func accessibilityPerformPress() -> Bool { node != nil && host?.perform(.press, on: ref) == true }
    public override func accessibilityPerformIncrement() -> Bool { node != nil && host?.perform(.increment, on: ref) == true }
    public override func accessibilityPerformDecrement() -> Bool { node != nil && host?.perform(.decrement, on: ref) == true }
    /// A part that opens a popup opens it when pressed, if it has no other answer.
    public override func accessibilityPerformShowMenu() -> Bool {
        guard node != nil, let host else { return false }
        return host.perform(.showMenu, on: ref) || (semantics.hasPopup != nil && host.perform(.press, on: ref))
    }
    /// A page of parts hears Return as a key, not as a submit, so the canvas's own confirm would do nothing here.
    public override func accessibilityPerformConfirm() -> Bool { node != nil && isText && host?.confirm(ref) == true }
    public override func accessibilityPerformCancel() -> Bool { node != nil && host?.dismiss(ref) == true }
    /// VoiceOver's own key for opening a row sets this.
    public override func setAccessibilityDisclosed(_ isDisclosed: Bool) {
        guard node != nil, canDisclose, isDisclosed != semantics.isExpanded else {
            return super.setAccessibilityDisclosed(isDisclosed)
        }
        host?.disclose(isDisclosed, ref)
    }
    public override func setAccessibilityValue(_ value: Any?) {
        guard node != nil, let value, isAccessibilitySelectorAllowed(#selector(setAccessibilityValue(_:))) else { return }
        // The part first; then the canvas's text editor, if it's in this one.
        if host?.perform(.setValue("\(value)"), on: ref) != true, isText { super.setAccessibilityValue(value) }
    }
}

extension NSAccessibility.Notification {
    /// As WebKit posts it for anything but an outline's row.
    static let expandedChanged = NSAccessibility.Notification(rawValue: "AXExpandedChanged")
}

extension Role {
    fileprivate var textRole: AXRole { self == .textArea ? .textArea : self == .searchField ? .searchField : .textField }
    var isCell: Bool { self == .gridCell || self == .cell || self == .columnHeader || self == .rowHeader }
    /// Holds items that can be selected.
    var isCollection: Bool {
        switch self {
        case .listbox, .list, .tabList, .radioGroup, .tree, .grid, .table, .menu, .menuBar: true
        default: false
        }
    }
    /// WAI-ARIA's "name from content": without a label, the text inside is the name.
    var isNamedByContent: Bool {
        switch self {
        case .button, .link, .checkbox, .switch, .radio, .tab, .menuItem, .menuItemCheckbox, .menuItemRadio, .option,
             .treeItem, .row, .gridCell, .cell, .columnHeader, .rowHeader, .heading, .text, .tooltip: true
        default: false
        }
    }
    /// WAI-ARIA's "children presentational", and other names from content whose text would repeat them.
    var speaksForContent: Bool {
        switch self {
        case .button, .link, .checkbox, .switch, .radio, .slider, .tab, .menuItem, .menuItemCheckbox, .menuItemRadio,
             .option, .progressBar, .meter, .image, .separator, .scrollbar, .heading, .text, .spinButton: true
        default: false
        }
    }

    /// The AppKit role, and a subrole where one says more, as WebKit and Chromium map them.
    func native(for semantics: Semantics, isText: Bool)
        -> (role: NSAccessibility.Role, subrole: NSAccessibility.Subrole?, description: String?) {
        switch self {
        case .button:
            if semantics.isPressed != nil { return (.checkBox, .toggle, nil) }
            switch semantics.hasPopup {
            case .menu: return (.menuButton, nil, nil)
            case .listbox, .tree, .grid: return (.popUpButton, nil, nil)
            default: return (.button, nil, nil)
            }
        case .link: return (.link, nil, nil)
        case .checkbox: return (.checkBox, nil, nil)
        case .switch: return (.checkBox, .switch, nil)
        case .radio: return (.radioButton, nil, nil)
        case .radioGroup: return (.radioGroup, nil, nil)
        case .slider: return (.slider, nil, nil)
        case .spinButton: return isText ? (.textField, nil, "stepper field") : (.incrementor, nil, nil)
        case .tab: return (.radioButton, .init(rawValue: "AXTabButton"), nil)
        case .tabList: return (.tabGroup, nil, nil)
        case .tabPanel: return (.group, .init(rawValue: "AXTabPanel"), "tab panel")
        case .menu: return (.menu, nil, nil)
        case .menuBar: return (.menuBar, nil, nil)
        case .menuItem, .menuItemCheckbox, .menuItemRadio: return (.menuItem, nil, nil)
        case .listbox: return (.list, nil, "list box")
        case .option: return (.staticText, nil, "option")
        case .combobox: return isText ? (.comboBox, nil, nil) : (.popUpButton, nil, nil)
        case .tree: return (.outline, nil, nil)
        case .treeItem: return (.row, .outlineRow, nil)
        case .grid, .table: return (.table, nil, nil)
        case .row: return (.row, .tableRow, nil)
        case .gridCell, .cell: return (.cell, nil, nil)
        case .columnHeader: return (.cell, nil, "column header")
        case .rowHeader: return (.cell, nil, "row header")
        case .list: return (.list, .contentList, nil)
        case .listItem, .group: return (.group, nil, nil)
        case .region: return (.group, .init(rawValue: "AXLandmarkRegion"), "region")
        case .toolbar: return (.toolbar, nil, nil)
        case .separator: return (.splitter, nil, nil)
        case .scrollbar: return (.scrollBar, nil, nil)
        case .dialog: return (.group, .init(rawValue: "AXApplicationDialog"), "dialog")
        case .alertDialog: return (.group, .init(rawValue: "AXApplicationAlertDialog"), "alert dialog")
        case .tooltip: return (.group, .init(rawValue: "AXUserInterfaceTooltip"), "tooltip")
        case .alert: return (.group, .init(rawValue: "AXApplicationAlert"), "alert")
        case .status: return (.group, .init(rawValue: "AXApplicationStatus"), "status")
        case .textField: return (.textField, nil, nil)
        case .searchField: return (.textField, .searchField, nil)
        case .textArea: return (.textArea, nil, nil)
        case .progressBar: return (.progressIndicator, nil, nil)
        case .meter: return (.levelIndicator, nil, nil)
        case .image: return (.image, nil, nil)
        case .heading: return (.init(rawValue: "AXHeading"), nil, nil)
        case .text: return (.staticText, nil, nil)
        case .form: return (.group, nil, "form")
        case .navigation: return (.group, .init(rawValue: "AXLandmarkNavigation"), "navigation")
        }
    }
}
#endif
