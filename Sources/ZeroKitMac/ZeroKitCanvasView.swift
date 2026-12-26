#if os(macOS)
import AppKit
import Foundation
import Metal
import QuartzCore
import ZeroKitCore

/// Thin macOS `CAMetalLayer`-backed host `NSView` powering ZeroKit surfaces with:
/// - **Zero AppKit UI controls** (single host view; 0 `NSTextView`, 0 `NSScrollView`, 0 `NSButton`)
/// - **Zero-lag synchronous live resize** (parent-driven `updateLayer()` + `presentsWithTransaction` + 8ms dedup)
/// - **120Hz ProMotion `CADisplayLink`** with **true 0 Hz idle suspension** and **30 Hz native video pacing**
/// - **Native `NSTextInputClient`** (full macOS CJK IME, dead keys, dictation, emoji picker, Edit menu)
/// - **Strictly lazy `NSAccessibility`** projection (zero allocations when VoiceOver is off)
/// - **Unified H/V trackpad scroll axis disambiguation** + **trackpad pinch gestures**
@MainActor
public final class ZeroKitCanvasView: NSView, @preconcurrency NSTextInputClient, NSMenuItemValidation {
    public let compositor: Compositor
    public let renderContext: RenderContext
    public let metalLayer: CAMetalLayer
    private let rootLayer: CALayer
    var caBackdropLayer: CALayer?
    private var systemBackdropView: PassThroughDesktopGlassView?
    public private(set) lazy var axBridge = ZeroKitAccessibilityBridge(hostView: self)
    /// Ties the page's ZeroKitUI parts, if it has any, to this view.
    public private(set) lazy var components = ZeroKitComponentHost(canvas: self)

    /// Controls live behind-window desktop blending (`opaque`, public `NSGlassEffectView`/`NSVisualEffectView`,
    /// or private QuartzCore `CABackdropLayer` + `CAFilter` keeping strictly `1 NSView`).
    public var behindWindowMode: ZeroKitBehindWindowMode = .opaque {
        didSet {
            if behindWindowMode != oldValue {
                applyBehindWindowMode()
                requestRender()
            }
        }
    }

    /// True if private `CABackdropLayer` is currently active as the behind-window backdrop.
    public var isUsingPrivateCABackdropLayer: Bool { caBackdropLayer != nil }

    public weak var controller: ZeroKitPageController? {
        didSet {
            if controller !== oldValue {
                hoveredElementID = nil
                focusedElementID = nil
                components.attach()
                requestRender()
            }
        }
    }

    public var followSystemAppearance: Bool = true
    public var isLightMode: Bool = false {
        didSet {
            if isLightMode != oldValue { requestRender() }
        }
    }

    public private(set) var reduceMotion: Bool = false
    /// Stands in for the system's Reduce Motion setting, so a check runs the same on every Mac.
    public var reduceMotionOverride: Bool? {
        didSet {
            refreshSystemAccessibilityPreferences(notifyController: true)
            requestRender()
        }
    }
    public private(set) var reduceTransparency: Bool = false
    public private(set) var increaseContrast: Bool = false

    public internal(set) var lastScene: RenderScene?
    public internal(set) var sceneGeneration: UInt64 = 0
    public internal(set) var hoveredElementID: String?
    public var focusedElementID: String? {
        didSet {
            focusedElementID = components.settleFocus(focusedElementID)
            if focusedElementID != oldValue && !components.defersFocusNotice() {
                axBridge.notifyFocusChanged()
            }
        }
    }
    public internal(set) var pointerPt: CGPoint?
    public internal(set) var renderedFrameCount: Int = 0
    public internal(set) var lastStepMs: Double = 0
    public internal(set) var lastSceneBuildMs: Double = 0
    /// Total main-thread app work for the most recent frame (`step + layout + buildScene + finishScene + Metal encode`).
    public var lastTotalAppWorkMs: Double { lastStepMs + lastSceneBuildMs + compositor.lastMetrics.cpuEncodeMs }
    public internal(set) var synchronousResizeFrames: Int = 0
    public var idleSuspensionCount: Int { loop.idleSuspensionCount }
    public var isIdleSuspended: Bool { loop.isIdleSuspended }
    public var liveFPS: Double { clock.liveFPS }
    public var frameIntervalHistoryMs: [Double] { clock.frameIntervalHistoryMs }
    public var isDisplayLinkPaused: Bool { isIdleSuspended || loop.isLinkPaused }

    public static let disabledLayerActions: [String: CAAction] = [
        "bounds": NSNull(),
        "position": NSNull(),
        "frame": NSNull(),
        "contents": NSNull(),
        "contentsScale": NSNull(),
        "contentsGravity": NSNull(),
        "drawableSize": NSNull(),
        "isOpaque": NSNull(),
        "opacity": NSNull(),
        "hidden": NSNull(),
        "cornerRadius": NSNull(),
        "backgroundColor": NSNull()
    ]

    /// Set `true` during a programmatic window-resize sweep so `CAMetalLayer.presentsWithTransaction`
    /// stays latched continuously (matching manual `inLiveResize`) instead of toggling per frame.
    public var isProgrammaticLiveResize: Bool = false {
        didSet {
            guard isProgrammaticLiveResize != oldValue else { return }
            if isProgrammaticLiveResize {
                clock.cancelPresentRestore()
                metalLayer.maximumDrawableCount = 3
                metalLayer.presentsWithTransaction = true
                requestRender()
            } else {
                if !inLiveResize {
                    metalLayer.presentsWithTransaction = false
                    metalLayer.maximumDrawableCount = Self.drawableCount
                    let scale = currentBackingScale()
                    let pxW = max(4, Int((bounds.width * CGFloat(scale)).rounded()))
                    let pxH = max(4, Int((bounds.height * CGFloat(scale)).rounded()))
                    compositor.trimOversizedTargets(currentPxW: pxW, currentPxH: pxH)
                }
                requestRender()
            }
        }
    }

    // What the frames in ZeroKitCanvasView+Frames.swift keep between one and the next. It's internal only so that file can reach it.
    var effectiveLiveResize: Bool { inLiveResize || isProgrammaticLiveResize }

    /// After 10.6s (~10 full blink cycles) with no editing, settle the caret solid-visible so
    /// Metal sees 0 render passes/s and Apple's GPU driver releases its ~193 MB idle driver heap.
    public var caretBlinkSettleSeconds: CFTimeInterval = 10.6
    /// Drawables in the swap chain (see `init`).
    static let drawableCount = 3
    public var isCaretBlinkVisible: Bool { loop.isCaretVisible }
    /// The display link, the caret's blink and the canvas's rest. Their state is its own (`CanvasLoop`).
    let loop = CanvasLoop()
    /// When frames are due and what has been drawn. Its state is its own (`CanvasFrameClock`).
    let clock = CanvasFrameClock()
    /// The buttons and keys that are down between events. Their state is its own (`CanvasHeld`).
    let held = CanvasHeld()
    /// The left button is down on something that took the press, and hasn't come up.
    public var isPointerDragging: Bool { held.press }
    /// Scrolling between its events and the frames. Its state is its own (`CanvasScroll`).
    private(set) lazy var scroll: CanvasScroll = {
        let scroll = CanvasScroll()
        scroll.whenStatelessTimesOut = { [weak self] in self?.finishStatelessScrollGesture() }
        return scroll
    }()
    private var trackingAreaRef: NSTrackingArea?

    public override var isFlipped: Bool { true }
    public override var wantsUpdateLayer: Bool { true }
    public override var acceptsFirstResponder: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        behindWindowMode == .transparentOverlay ? true : super.acceptsFirstMouse(for: event)
    }

    public init(frame: NSRect = .zero, device: MTLDevice? = nil) throws {
        guard let dev = device ?? MTLCreateSystemDefaultDevice() else {
            throw CompositorError.failedToCreateCommandQueue
        }
        let comp = try Compositor(device: dev, symbolRasterizer: MacSymbolRasterizer.rasterizer)
        self.compositor = comp
        self.renderContext = RenderContext(atlas: comp.atlas)

        let root = CALayer()
        root.actions = Self.disabledLayerActions
        root.backgroundColor = nil
        self.rootLayer = root

        let layer = CAMetalLayer()
        layer.device = dev
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.displayP3)
        layer.framebufferOnly = true
        // Triple-buffered always: with two drawables any frame that runs long blocks `nextDrawable()`
        // on the main thread for a whole vsync, which shows as a dropped frame mid-scroll.
        layer.maximumDrawableCount = Self.drawableCount
        layer.isOpaque = true
        layer.zPosition = 10
        layer.actions = Self.disabledLayerActions
        self.metalLayer = layer
        root.addSublayer(layer)

        super.init(frame: frame)

        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
        layerContentsPlacement = .topLeft
        rootLayer.needsDisplayOnBoundsChange = true
        metalLayer.needsDisplayOnBoundsChange = true

        let pinch = NSMagnificationGestureRecognizer(target: self, action: #selector(handleMagnification(_:)))
        addGestureRecognizer(pinch)

        refreshSystemAccessibilityPreferences(notifyController: false)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    deinit {
        // The display link, the caret's timer and the App Nap opt-out end with `loop`.
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    /// Recursively counts all live `NSView` instances hosted inside this view's `window.contentView`.
    public func totalWindowNSViewCount() -> Int {
        guard let root = window?.contentView else { return 1 }
        func countViews(_ v: NSView) -> Int {
            1 + v.subviews.reduce(0) { $0 + countViews($1) }
        }
        return countViews(root)
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        guard followSystemAppearance else { return }
        let match = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
        let light = (match == .aqua)
        if isLightMode != light {
            isLightMode = light
        }
    }

    @objc private func handleWorkspaceAccessibilityChange() {
        refreshSystemAccessibilityPreferences(notifyController: true)
        applyBehindWindowMode()
        requestRender()
    }

    private func refreshSystemAccessibilityPreferences(notifyController: Bool) {
        reduceMotion = reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        increaseContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        if notifyController {
            controller?.handleSystemPreferencesChanged(
                reduceMotion: reduceMotion,
                reduceTransparency: reduceTransparency,
                increaseContrast: increaseContrast
            )
        }
    }

    public override func makeBackingLayer() -> CALayer {
        rootLayer
    }

    private func applyBehindWindowMode() {
        let effectiveMode: ZeroKitBehindWindowMode = (behindWindowMode == .transparentOverlay)
            ? .transparentOverlay
            : (reduceTransparency ? .opaque : behindWindowMode)
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        switch effectiveMode {
        case .opaque:
            caBackdropLayer?.removeFromSuperlayer()
            caBackdropLayer = nil
            systemBackdropView?.removeFromSuperview()
            systemBackdropView = nil
            metalLayer.isOpaque = true
            window?.isOpaque = true
            window?.backgroundColor = NSColor(red: 0.048, green: 0.052, blue: 0.064, alpha: 1.0)

        case .transparentOverlay:
            caBackdropLayer?.removeFromSuperlayer()
            caBackdropLayer = nil
            systemBackdropView?.removeFromSuperview()
            systemBackdropView = nil
            metalLayer.isOpaque = false
            window?.isOpaque = false
            window?.backgroundColor = .clear

        case .systemDesktopGlass:
            caBackdropLayer?.removeFromSuperlayer()
            caBackdropLayer = nil
            mountSystemDesktopGlassIfNeeded()
            metalLayer.isOpaque = false
            window?.isOpaque = false
            window?.backgroundColor = .clear

        case .caBackdropLayer(let blurRadius, let saturation):
            systemBackdropView?.removeFromSuperview()
            systemBackdropView = nil
            if let existing = caBackdropLayer {
                ZeroKitCABackdropFactory.updateFilters(on: existing, blurRadius: blurRadius, saturation: saturation)
                existing.frame = bounds
            } else if let created = ZeroKitCABackdropFactory.makeBackdropLayer(blurRadius: blurRadius, saturation: saturation) {
                created.frame = bounds
                created.zPosition = 0
                rootLayer.insertSublayer(created, below: metalLayer)
                caBackdropLayer = created
            } else {
                // Graceful fallback to public macOS Desktop Glass if private SPI is unavailable
                mountSystemDesktopGlassIfNeeded()
            }
            metalLayer.isOpaque = false
            window?.isOpaque = false
            window?.backgroundColor = .clear
        }

        CATransaction.commit()
        window?.invalidateShadow()
    }

    private func mountSystemDesktopGlassIfNeeded() {
        if systemBackdropView == nil {
            let v = PassThroughDesktopGlassView(frame: bounds)
            v.autoresizingMask = [.width, .height]
            v.layer?.zPosition = -10
            addSubview(v, positioned: .below, relativeTo: nil)
            systemBackdropView = v
        } else {
            systemBackdropView?.frame = bounds
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        guard let win = window else {
            stopDisplayLink()
            loop.endAppNapOptOut()
            compositor.enterIdleMemoryReclaim()
            return
        }
        NotificationCenter.default.addObserver(self, selector: #selector(handleBackingChange), name: NSWindow.didChangeBackingPropertiesNotification, object: win)
        NotificationCenter.default.addObserver(self, selector: #selector(handleScreenChange), name: NSWindow.didChangeScreenNotification, object: win)
        NotificationCenter.default.addObserver(self, selector: #selector(handleWindowMove), name: NSWindow.didMoveNotification, object: win)
        NotificationCenter.default.addObserver(self, selector: #selector(handleKeyWindowChange), name: NSWindow.didBecomeKeyNotification, object: win)
        NotificationCenter.default.addObserver(self, selector: #selector(handleKeyWindowChange), name: NSWindow.didResignKeyNotification, object: win)
        NotificationCenter.default.addObserver(self, selector: #selector(handleOcclusionChange), name: NSWindow.didChangeOcclusionStateNotification, object: win)
        NotificationCenter.default.addObserver(self, selector: #selector(handleWillMiniaturize), name: NSWindow.willMiniaturizeNotification, object: win)
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleWorkspaceAccessibilityChange),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil
        )
        if followSystemAppearance {
            let match = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
            isLightMode = (match == .aqua)
        }
        refreshSystemAccessibilityPreferences(notifyController: true)
        applyBehindWindowMode()
        loop.optOutOfAppNap()
        setupDisplayLinkIfNeeded()
        presentSynchronously(force: false)
    }

    public override func viewDidHide() {
        super.viewDidHide()
        stopDisplayLink()
        loop.endAppNapOptOut()
        compositor.enterIdleMemoryReclaim()
    }

    public override func viewDidUnhide() {
        super.viewDidUnhide()
        loop.optOutOfAppNap()
        setupDisplayLinkIfNeeded()
        requestRender()
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    @objc private func handleWindowMove() {
        inputContext?.invalidateCharacterCoordinates()
    }

    @objc private func handleKeyWindowChange() {
        if window?.isKeyWindow == false { windowResignedKey() }
        loop.restartCaret(at: CACurrentMediaTime())
        syncCaretBlinkTimer()
        requestRender()
    }

    // MARK: - Lazy NSAccessibility Delegation

    public override func isAccessibilityElement() -> Bool { false }
    public override func accessibilityRole() -> NSAccessibility.Role? { .group }
    public override func accessibilityChildren() -> [Any]? { axBridge.children() }
    public override func accessibilityHitTest(_ point: NSPoint) -> Any? { axBridge.hitTest(point) ?? self }
    public override var accessibilityFocusedUIElement: Any? { axBridge.focusedElement() ?? self }

    public func performAccessibilityPress(regionID: String, centerPt: CGPoint) {
        // Parts answer Return, Space and VoiceOver themselves: one named here has already declined.
        if components.owns(regionID) { return }
        focusedElementID = regionID
        controller?.handleAction(id: regionID, pointPt: centerPt, modifiers: [], clickCount: 1)
        requestRender()
    }
}
#endif
