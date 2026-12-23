#if os(macOS)
import AppKit
import Foundation
import Metal
import QuartzCore
import ZeroKitCore

/// Weak proxy preventing `CADisplayLink` <-> `NSView` retain cycles.
private final class WeakDisplayLinkProxy: NSObject {
    weak var target: ZeroKitCanvasView?
    init(_ target: ZeroKitCanvasView) { self.target = target }
    @MainActor @objc func tick(_ link: CADisplayLink) { target?.handleDisplayLinkTick(link) }
}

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
    private var caBackdropLayer: CALayer?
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

    public private(set) var lastScene: RenderScene?
    public private(set) var sceneGeneration: UInt64 = 0
    public private(set) var hoveredElementID: String?
    public var focusedElementID: String? {
        didSet {
            focusedElementID = components.settleFocus(focusedElementID)
            if focusedElementID != oldValue && !components.defersFocusNotice() {
                axBridge.notifyFocusChanged()
            }
        }
    }
    public private(set) var pointerPt: CGPoint?
    public func setSyntheticPointer(_ pt: CGPoint?, hoveredID: String? = nil) {
        self.pointerPt = pt
        self.hoveredElementID = hoveredID
    }
    public private(set) var renderedFrameCount: Int = 0
    public private(set) var lastStepMs: Double = 0
    public private(set) var lastSceneBuildMs: Double = 0
    /// Total main-thread app work for the most recent frame (`step + layout + buildScene + finishScene + Metal encode`).
    public var lastTotalAppWorkMs: Double { lastStepMs + lastSceneBuildMs + compositor.lastMetrics.cpuEncodeMs }
    public private(set) var synchronousResizeFrames: Int = 0
    public private(set) var idleSuspensionCount: Int = 0
    public private(set) var isIdleSuspended: Bool = false
    public private(set) var liveFPS: Double = 0
    public private(set) var frameIntervalHistoryMs: [Double] = []
    public var isDisplayLinkPaused: Bool { isIdleSuspended || (displayLink?.isPaused ?? true) }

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
                syncPresentRestoreGen &+= 1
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

    private var effectiveLiveResize: Bool { inLiveResize || isProgrammaticLiveResize }

    private var displayLink: CADisplayLink?
    private var displayLinkProxy: WeakDisplayLinkProxy?
    private var caretBlinkTimer: Timer?
    private var caretBlinkStartTime: CFTimeInterval = CACurrentMediaTime()
    /// After 10.6s (~10 full blink cycles) with no editing, settle the caret solid-visible so
    /// Metal sees 0 render passes/s and Apple's GPU driver releases its ~193 MB idle driver heap.
    public var caretBlinkSettleSeconds: CFTimeInterval = 10.6
    private var idleReclaimWorkItem: DispatchWorkItem?
    /// Drawables in the swap chain (see `init`).
    static let drawableCount = 3
    private var appNapActivityToken: NSObjectProtocol?
    public private(set) var isCaretBlinkVisible: Bool = true
    private var isDirty: Bool = true
    private var isRenderingFrame: Bool = false
    private var syncPresentRestoreGen: UInt64 = 0
    /// The display link's `targetTimestamp` at the last frame it stepped, or 0 after a wake or an
    /// out-of-band step: motion advances from one frame's display time to the next.
    private var lastTargetTimestamp: CFTimeInterval = 0
    private var lastPhysicsStepTime: CFTimeInterval = 0
    private var lastActivityTime: CFTimeInterval = CACurrentMediaTime()
    private var lastSyncResizeSizePx: (Int, Int) = (0, 0)
    private var lastSyncResizeTime: CFTimeInterval = 0
    private var lastVideoDrawTime: CFTimeInterval = 0
    private var recentFrameTimestamps: [CFTimeInterval] = []
    private var isPointerDragging: Bool = false
    /// The right button is down, on a part that took it.
    private var isSecondaryDragging = false
    private var lastScrollTime: CFTimeInterval = 0
    /// Which axis a trackpad gesture has committed to: decided on its first deltas, kept through
    /// its momentum.
    private enum ScrollAxisLock: Equatable {
        case undecided
        case vertical
        case horizontal(zoneID: String)
    }

    private var scrollAxisLock: ScrollAxisLock = .undecided
    private var scrollAccumDX: Float = 0
    private var scrollAccumDY: Float = 0
    private var scrollSignedDX: Float = 0
    private var scrollSignedDY: Float = 0
    private var scrollGestureDispatchedBegan: Bool = false
    private var isStatelessScrollActive: Bool = false
    /// Vertical trackpad scrolling, resampled to the display (`ScrollResampler`): the controller
    /// hears it once per frame from the frame loop, never from the event.
    private var verticalScroll = ScrollResampler()
    /// The controller has been told a vertical scroll began and not yet that it ended.
    private var verticalScrollOpen = false
    /// Extra friction on the current vertical momentum (`MomentumFriction`), from the controller.
    private var verticalMomentum = MomentumFriction()
    /// Sideways trackpad swipes over a horizontal scroll zone, finger only, resampled the same way;
    /// the zone they're moving, and whether the controller has heard they began.
    private var horizontalScroll = ScrollResampler()
    private var horizontalScrollZone: String?
    private var horizontalScrollOpen = false
    /// The newest vertical trackpad movement is the system's momentum, not the finger.
    private var verticalStreamIsMomentum = false
    /// Trackpad events received since the last frame (for the scroll trace).
    private var scrollEventsSinceFrame = 0
    /// `ZEROKIT_SCROLL_TRACE=1`: one line per frame on stderr while scrolling (see `traceFrame`).
    private let tracesScroll = ProcessInfo.processInfo.environment["ZEROKIT_SCROLL_TRACE"] == "1"
    private var scrollStatelessEndWorkItem: DispatchWorkItem?
    private var trackingAreaRef: NSTrackingArea?
    private var startTime: CFTimeInterval = CACurrentMediaTime()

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
        displayLink?.invalidate()
        caretBlinkTimer?.invalidate()
        idleReclaimWorkItem?.cancel()
        if let token = appNapActivityToken {
            ProcessInfo.processInfo.endActivity(token)
        }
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
            endAppNapOptOut()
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
        beginAppNapOptOutIfNeeded()
        setupDisplayLinkIfNeeded()
        presentAtomically(reason: .windowAttach)
    }

    private func beginAppNapOptOutIfNeeded() {
        guard appNapActivityToken == nil else { return }
        // Opt out of macOS App Nap timer throttling (eliminates cold-wake scroll stutter after idle)
        // while still allowing normal idle system sleep.
        appNapActivityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: "ZeroKit 120Hz interactive Metal UI"
        )
    }

    private func endAppNapOptOut() {
        if let token = appNapActivityToken {
            ProcessInfo.processInfo.endActivity(token)
            appNapActivityToken = nil
        }
    }

    public override func viewDidHide() {
        super.viewDidHide()
        stopDisplayLink()
        endAppNapOptOut()
        compositor.enterIdleMemoryReclaim()
    }

    public override func viewDidUnhide() {
        super.viewDidUnhide()
        beginAppNapOptOutIfNeeded()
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

    // MARK: - Synchronous Live Resize & Mixed-DPI Lock

    public override func setFrameSize(_ newSize: NSSize) {
        let changed = (newSize != frame.size)
        super.setFrameSize(newSize)
        if changed && window != nil {
            presentAtomically(reason: .liveResize)
        }
    }

    public override func updateLayer() {
        if window != nil {
            presentAtomically(reason: .liveResize)
        }
    }

    public override func viewWillStartLiveResize() {
        super.viewWillStartLiveResize()
        metalLayer.maximumDrawableCount = 3
        metalLayer.presentsWithTransaction = true
    }

    public override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        metalLayer.presentsWithTransaction = false
        metalLayer.maximumDrawableCount = Self.drawableCount
        let scale = currentBackingScale()
        let pxW = max(4, Int((bounds.width * CGFloat(scale)).rounded()))
        let pxH = max(4, Int((bounds.height * CGFloat(scale)).rounded()))
        compositor.trimOversizedTargets(currentPxW: pxW, currentPxH: pxH)
        inputContext?.invalidateCharacterCoordinates()
        requestRender(immediateWake: true)
    }

    @objc private func handleBackingChange() {
        presentAtomically(reason: .backingChange)
        inputContext?.invalidateCharacterCoordinates()
    }

    @objc private func handleScreenChange() {
        // Rebind CADisplayLink to the new display's refresh rate (e.g. 60Hz <-> 120Hz ProMotion)
        let wasPaused = displayLink?.isPaused ?? true
        stopDisplayLink()
        setupDisplayLinkIfNeeded()
        displayLink?.isPaused = wasPaused
        presentAtomically(reason: .backingChange)
        inputContext?.invalidateCharacterCoordinates()
    }

    @objc private func handleWindowMove() {
        inputContext?.invalidateCharacterCoordinates()
    }

    /// Keys the controller took and hasn't been told are up.
    private var heldKeys: [UInt16: KeyEvent] = [:]

    @objc private func handleKeyWindowChange() {
        if window?.isKeyWindow == false {
            isPointerDragging = false
            scrollStatelessEndWorkItem?.cancel()
            scrollStatelessEndWorkItem = nil
            isStatelessScrollActive = false
            scrollAxisLock = .undecided
            scrollAccumDX = 0
            scrollAccumDY = 0
            scrollSignedDX = 0
            scrollSignedDY = 0
            scrollGestureDispatchedBegan = false
            controller?.cancelActiveGestures()
            releaseHeldKeys()
        }
        isCaretBlinkVisible = true
        caretBlinkStartTime = CACurrentMediaTime()
        syncCaretBlinkTimer()
        requestRender()
    }

    @objc private func handleOcclusionChange() {
        guard let win = window else { return }
        if !win.occlusionState.contains(.visible) {
            pauseDisplayLinkForIdle(renderFinalIdleFrame: false, countAsIdleRest: false)
            endAppNapOptOut()
            compositor.enterIdleMemoryReclaim()
        } else {
            beginAppNapOptOutIfNeeded()
            requestRender()
        }
    }

    @objc private func handleWillMiniaturize() {
        pauseDisplayLinkForIdle(renderFinalIdleFrame: false, countAsIdleRest: false)
        endAppNapOptOut()
        compositor.enterIdleMemoryReclaim()
    }

    private func currentBackingScale() -> Float {
        Float(max(1.0, window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0))
    }

    private func syncLayerGeometry() -> (pxW: Int, pxH: Int, scale: Float) {
        let scale = currentBackingScale()
        let w = max(1.0, bounds.width)
        let h = max(1.0, bounds.height)
        let pxW = max(4, Int((w * CGFloat(scale)).rounded()))
        let pxH = max(4, Int((h * CGFloat(scale)).rounded()))
        let targetBounds = CGRect(origin: .zero, size: CGSize(width: w, height: h))
        if metalLayer.frame != targetBounds {
            metalLayer.frame = targetBounds
        }
        if let bd = caBackdropLayer, bd.frame != targetBounds {
            bd.frame = targetBounds
        }
        if abs(metalLayer.contentsScale - CGFloat(scale)) > 0.001 {
            metalLayer.contentsScale = CGFloat(scale)
        }
        let target = CGSize(width: pxW, height: pxH)
        if metalLayer.drawableSize != target {
            metalLayer.drawableSize = target
        }
        return (pxW, pxH, scale)
    }

    /// Synchronously presents one Metal frame with `presentsWithTransaction` so window swaps (e.g. Shatter overlay) have zero flash.
    @discardableResult
    public func presentSynchronously(force: Bool = true) -> Bool {
        presentAtomically(reason: force ? .forcedSync : .windowAttach)
    }

    private enum AtomicReason {
        case windowAttach, liveResize, backingChange, forcedSync
    }

    @discardableResult
    private func presentAtomically(reason: AtomicReason) -> Bool {
        guard bounds.width > 1, bounds.height > 1, !isRenderingFrame else { return false }
        idleReclaimWorkItem?.cancel()
        idleReclaimWorkItem = nil
        let geom = syncLayerGeometry()
        let now = CACurrentMediaTime()
        // Deduplicate back-to-back windowAttach / setFrameSize / updateLayer synchronous presents for the exact same size
        if (reason == .liveResize || reason == .windowAttach) && lastSyncResizeSizePx == (geom.pxW, geom.pxH) && (now - lastSyncResizeTime) < 0.032 {
            return false
        }
        // Keep 120 Hz animations (e.g. Reflow Auto-Drift, Orbit, Springs) running smoothly during live window resize!
        let stepDt: Float
        if reason == .liveResize {
            let rawDt = lastPhysicsStepTime > 0 ? (now - lastPhysicsStepTime) : (1.0 / 120.0)
            stepDt = Float(max(1.0 / 240.0, min(1.0 / 20.0, rawDt)))
            lastPhysicsStepTime = now
            lastTargetTimestamp = 0
            _ = controller?.step(dt: stepDt, viewportPt: bounds.size, now: now)
        } else {
            stepDt = 1.0 / 120.0
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if reason == .liveResize && metalLayer.maximumDrawableCount < 3 {
            metalLayer.maximumDrawableCount = 3
        }
        metalLayer.presentsWithTransaction = true
        let submitted = renderSingleFrame(dt: stepDt, scale: geom.scale, presentsWithTransaction: true)
        if submitted {
            lastSyncResizeSizePx = (geom.pxW, geom.pxH)
            lastSyncResizeTime = now
            if reason == .liveResize {
                synchronousResizeFrames += 1
                inputContext?.invalidateCharacterCoordinates()
            }
        }
        CATransaction.commit()
        // Keep presentsWithTransaction continuously latched during manual OR programmatic live resize
        // so CAMetalLayer never stalls toggling transaction mode every frame!
        if !effectiveLiveResize {
            syncPresentRestoreGen &+= 1
            let gen = syncPresentRestoreGen
            DispatchQueue.main.async { [weak self] in
                guard let self, self.syncPresentRestoreGen == gen, !self.effectiveLiveResize else { return }
                self.metalLayer.presentsWithTransaction = false
                self.metalLayer.maximumDrawableCount = Self.drawableCount
            }
        }
        return submitted
    }

    // MARK: - 120Hz ProMotion CADisplayLink & True 0 Hz Idle Suspension

    public func requestRender(immediateWake: Bool = false) {
        let wasIdle = isIdleSuspended
        idleReclaimWorkItem?.cancel()
        idleReclaimWorkItem = nil
        isDirty = true
        isIdleSuspended = false
        lastActivityTime = CACurrentMediaTime()
        beginAppNapOptOutIfNeeded()
        setupDisplayLinkIfNeeded()
        if let dl = displayLink, dl.isPaused {
            let wakeNow = CACurrentMediaTime()
            lastTargetTimestamp = 0
            lastPhysicsStepTime = wakeNow
            compositor.timingRing.resetPresentedBaseline()
            dl.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            dl.isPaused = false
        }
        // Immediate wake from 0 Hz idle on user input: submit immediately instead of waiting up to 1 full vsync!
        if immediateWake && wasIdle && window != nil && !isRenderingFrame && !effectiveLiveResize {
            let geom = syncLayerGeometry()
            isDirty = false
            _ = renderSingleFrame(dt: 1.0 / 120.0, scale: geom.scale, presentsWithTransaction: false)
        }
    }

    private func setupDisplayLinkIfNeeded() {
        guard displayLink == nil, window != nil else { return }
        let proxy = WeakDisplayLinkProxy(self)
        let dl = self.displayLink(target: proxy, selector: #selector(WeakDisplayLinkProxy.tick(_:)))
        dl.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        dl.add(to: .main, forMode: .common)
        self.displayLinkProxy = proxy
        self.displayLink = dl
        self.lastTargetTimestamp = 0
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        displayLinkProxy = nil
        caretBlinkTimer?.invalidate()
        caretBlinkTimer = nil
        idleReclaimWorkItem?.cancel()
        idleReclaimWorkItem = nil
    }

    /// Lightweight 0.56s (~1.8Hz) caret blink timer matching macOS NSTextView cadence.
    /// Automatically pauses whenever no text field is focused, text is selected, window resigns key,
    /// OR after `caretBlinkSettleSeconds` (10.6s) of editing inactivity so the caret settles solid-visible
    /// and Metal sees 0 passes/s — allowing Apple's GPU driver to release its ~193 MB idle driver heap!
    private func syncCaretBlinkTimer() {
        let shouldBlink: Bool = {
            guard window?.isKeyWindow == true,
                  window?.occlusionState.contains(.visible) == true,
                  controller?.activeTextInputContext != nil,
                  let ed = controller?.readActiveTextEditor(),
                  ed.selectionUTF16.isEmpty,
                  !ed.hasMarkedText else { return false }
            let sinceEdit = Date().timeIntervalSinceReferenceDate - ed.lastEditWallTime
            let sinceFocus = CACurrentMediaTime() - caretBlinkStartTime
            if min(sinceEdit, sinceFocus) >= caretBlinkSettleSeconds {
                return false
            }
            return true
        }()
        if !shouldBlink {
            if caretBlinkTimer != nil {
                caretBlinkTimer?.invalidate()
                caretBlinkTimer = nil
            }
            if !isCaretBlinkVisible {
                isCaretBlinkVisible = true
            }
            return
        }
        guard caretBlinkTimer == nil else { return }
        let timer = Timer(timeInterval: 0.56, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard let ed = self.controller?.readActiveTextEditor(),
                      self.window?.isKeyWindow == true,
                      ed.selectionUTF16.isEmpty,
                      !ed.hasMarkedText else {
                    self.syncCaretBlinkTimer()
                    return
                }
                let elapsed = Date().timeIntervalSinceReferenceDate - ed.lastEditWallTime
                let sinceFocus = CACurrentMediaTime() - self.caretBlinkStartTime
                if min(elapsed, sinceFocus) >= self.caretBlinkSettleSeconds {
                    // Settle solid-visible and stop waking Metal so GPU driver releases ~193 MB idle heap
                    self.caretBlinkTimer?.invalidate()
                    self.caretBlinkTimer = nil
                    if !self.isCaretBlinkVisible {
                        self.isCaretBlinkVisible = true
                        self.requestRender()
                    }
                    return
                }
                if elapsed < 0.50 {
                    if !self.isCaretBlinkVisible {
                        self.isCaretBlinkVisible = true
                        self.requestRender()
                    }
                    return
                }
                self.isCaretBlinkVisible.toggle()
                self.requestRender()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        caretBlinkTimer = timer
    }

    /// Unconditionally encodes and presents one live frame right now (respecting `metalLayer.presentsWithTransaction`
    /// without blocking the main thread on `waitUntilScheduled` during normal non-resize presentation).
    @discardableResult
    public func renderNowSynchronously(settleIdle: Bool = false) -> Bool {
        guard window != nil, !isRenderingFrame else { return false }
        idleReclaimWorkItem?.cancel()
        idleReclaimWorkItem = nil
        isDirty = false
        lastActivityTime = CACurrentMediaTime()
        let geom = syncLayerGeometry()
        let useSync = metalLayer.presentsWithTransaction
        if useSync {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
        }
        let ok = renderSingleFrame(
            dt: 1.0 / 120.0,
            scale: geom.scale,
            presentsWithTransaction: useSync,
            isFinalIdleFrame: settleIdle
        )
        if useSync {
            CATransaction.commit()
        }
        if settleIdle {
            if let dl = displayLink, !dl.isPaused {
                dl.isPaused = true
            }
            if !isIdleSuspended {
                isIdleSuspended = true
                idleSuspensionCount += 1
            }
            liveFPS = 0
            recentFrameTimestamps.removeAll(keepingCapacity: true)
            let item = DispatchWorkItem { [weak self] in
                guard let self, self.isIdleSuspended else { return }
                self.endAppNapOptOut()
                self.compositor.enterIdleMemoryReclaim()
            }
            idleReclaimWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: item)
        }
        return ok
    }

    public func settleIdleIfInactive(renderFinalIdleFrame: Bool = true) {
        if let dl = displayLink, !dl.isPaused {
            pauseDisplayLinkForIdle(renderFinalIdleFrame: renderFinalIdleFrame)
        } else if !isIdleSuspended {
            isIdleSuspended = true
            idleSuspensionCount += 1
            liveFPS = 0
            recentFrameTimestamps.removeAll(keepingCapacity: true)
            if renderFinalIdleFrame, window != nil {
                let geom = syncLayerGeometry()
                renderSingleFrame(dt: 1.0 / 120.0, scale: geom.scale, presentsWithTransaction: false, isFinalIdleFrame: true)
            }
        }
    }

    private func pauseDisplayLinkForIdle(renderFinalIdleFrame: Bool = true, countAsIdleRest: Bool = true) {
        guard let dl = displayLink, !dl.isPaused else { return }
        dl.isPaused = true
        isIdleSuspended = true
        if countAsIdleRest {
            idleSuspensionCount += 1
        }
        liveFPS = 0
        recentFrameTimestamps.removeAll(keepingCapacity: true)
        // Encode one final quiescent frame so on-screen telemetry visibly reflects "Idle · 0 Hz"
        // before the display link stays completely asleep.
        if renderFinalIdleFrame, window != nil {
            let geom = syncLayerGeometry()
            renderSingleFrame(dt: 1.0 / 120.0, scale: geom.scale, presentsWithTransaction: false, isFinalIdleFrame: true)
        }
        // Schedule GPU/atlas idle memory reclamation & release App Nap exemption 1.5s after pausing (after in-flight GPU work drains)
        idleReclaimWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isIdleSuspended else { return }
            self.endAppNapOptOut()
            self.compositor.enterIdleMemoryReclaim()
        }
        idleReclaimWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: item)
    }

    @objc fileprivate func handleDisplayLinkTick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        // Motion is stepped from one frame's display time to the next, not by when this callback
        // happened to run: callback jitter would otherwise move springs and eases unevenly.
        let target = link.targetTimestamp
        let rawDt = lastTargetTimestamp > 0 ? target - lastTargetTimestamp : target - link.timestamp
        let dt = Float(max(1.0 / 240.0, min(1.0 / 20.0, rawDt)))
        lastTargetTimestamp = target

        // Allow vblank-synced programmatic window resize sweeps to present cleanly once per vblank
        // (zero unaligned Timer drift, zero re-entrancy, zero double-render).
        if controller?.prepareVBlankWindowFrame(now: now) == true {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            isDirty = false
            return
        }

        let geom = syncLayerGeometry()

        // Deduplication guard against live-resize & programmatic synchronous presents
        if lastSyncResizeSizePx == (geom.pxW, geom.pxH) && (now - lastSyncResizeTime) < 0.016 {
            return
        }

        lastPhysicsStepTime = now
        let scrollEvents = scrollEventsSinceFrame
        scrollEventsSinceFrame = 0
        let scrollDelta = drainVerticalScroll(frameTime: link.timestamp)
        drainHorizontalScroll(frameTime: link.timestamp)
        let scrolling = !verticalScroll.isSettled || !horizontalScroll.isSettled
        let tStep0 = CACurrentMediaTime()
        let ctrlAnimating = controller?.step(dt: dt, viewportPt: bounds.size, now: now) ?? false
        lastStepMs = (CACurrentMediaTime() - tStep0) * 1000.0
        let hasVideo = controller?.hasActiveVideo ?? false
        let needsFrame = isDirty || ctrlAnimating || scrolling || (lastScene?.isAnimating ?? false)

        if !needsFrame {
            if hasVideo {
                // Native 30 Hz video idle cadence
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
                if (now - lastVideoDrawTime) < (1.0 / 32.0) { return }
                lastVideoDrawTime = now
                renderSingleFrame(dt: dt, scale: geom.scale, presentsWithTransaction: false)
                return
            }
            if (now - lastActivityTime) >= 1.2 {
                pauseDisplayLinkForIdle()
            }
            return
        }

        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        isDirty = false
        let tFrame0 = CACurrentMediaTime()
        renderSingleFrame(dt: dt, scale: geom.scale, presentsWithTransaction: false)
        if tracesScroll && (scrolling || scrollDelta != 0 || scrollEvents > 0) {
            traceFrame(link: link, dt: Double(dt), events: scrollEvents, delta: scrollDelta, scale: Double(geom.scale),
                       frameMs: (CACurrentMediaTime() - tFrame0) * 1000)
        }
    }

    /// Hands the controller this frame's share of the vertical trackpad scroll, then the scroll's
    /// end once all of it has been shown. Returns the movement handed over.
    private func drainVerticalScroll(frameTime: CFTimeInterval) -> Double {
        let wasSettled = verticalScroll.isSettled
        let delta = verticalScroll.step(frameTime: frameTime)
        if delta != 0 {
            let began = !verticalScrollOpen
            verticalScrollOpen = true
            controller?.handleVerticalScroll(deltaY: Float(delta), isPrecise: true, began: began, ended: false,
                                             isMomentum: verticalStreamIsMomentum, viewportPt: bounds.size)
            isDirty = true
            lastActivityTime = CACurrentMediaTime()
        }
        if verticalScroll.isSettled && verticalScrollOpen && (!wasSettled || delta == 0) {
            verticalScrollOpen = false
            controller?.handleVerticalScroll(deltaY: 0, isPrecise: true, began: false, ended: true,
                                             isMomentum: verticalStreamIsMomentum, viewportPt: bounds.size)
        }
        return delta
    }

    /// Hands the controller this frame's share of a sideways swipe, then its end once all of it
    /// has been shown.
    private func drainHorizontalScroll(frameTime: CFTimeInterval) {
        guard let zone = horizontalScrollZone else { return }
        let wasSettled = horizontalScroll.isSettled
        let delta = horizontalScroll.step(frameTime: frameTime)
        if delta != 0 {
            let began = !horizontalScrollOpen
            horizontalScrollOpen = true
            controller?.handleHorizontalScroll(zoneID: zone, deltaX: Float(delta), isPrecise: true, began: began,
                                               ended: false, isMomentum: false, cancelled: false, viewportPt: bounds.size)
            isDirty = true
            lastActivityTime = CACurrentMediaTime()
        }
        if horizontalScroll.isSettled && horizontalScrollOpen && (!wasSettled || delta == 0) {
            horizontalScrollOpen = false
            controller?.handleHorizontalScroll(zoneID: zone, deltaX: 0, isPrecise: true, began: false, ended: true,
                                               isMomentum: false, cancelled: false, viewportPt: bounds.size)
            isDirty = true
        }
    }

    /// One scroll trace line: when the frame was due and shown, the time stepped, the trackpad
    /// events that came in since the last frame, the movement handed over (and on device pixels,
    /// what the eye sees), and how long the frame took on the main thread.
    private var traceDrawn = 0.0
    private func traceFrame(link: CADisplayLink, dt: Double, events: Int, delta: Double, scale: Double, frameMs: Double) {
        let drawnNow = (verticalScroll.sampled * scale).rounded() / scale
        let drawnStep = drawnNow - traceDrawn
        traceDrawn = drawnNow
        let line = String(format: "scroll vsync=%.4f target=%.4f dt=%.2fms events=%d delta=%+.2f drawn=%+.1f interval=%.2fms lag=%.2fms build=%.2fms frame=%.2fms\n",
                          link.timestamp, link.targetTimestamp, dt * 1000, events, delta, drawnStep,
                          verticalScroll.interval * 1000, verticalScroll.latency * 1000, lastSceneBuildMs, frameMs)
        FileHandle.standardError.write(line.data(using: .utf8)!)
    }

    @discardableResult
    private func renderSingleFrame(dt: Float, scale: Float, presentsWithTransaction: Bool, isFinalIdleFrame: Bool = false) -> Bool {
        guard !isRenderingFrame, let ctrl = controller, bounds.width > 1, bounds.height > 1 else { return false }
        isRenderingFrame = true
        defer { isRenderingFrame = false }
        let effectiveSyncPresent = presentsWithTransaction || metalLayer.presentsWithTransaction
        let now = CACurrentMediaTime()
        let tBuild0 = CACurrentMediaTime()
        compositor.atlas.beginFrame(now: now)

        renderContext.beginFrame(
            viewportPt: bounds.size,
            scale: scale,
            isLightMode: isLightMode,
            time: Float(now - startTime),
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        )
        ctrl.buildScene(
            ctx: renderContext,
            viewportPt: bounds.size,
            scale: scale,
            isLightMode: isLightMode,
            hoveredID: hoveredElementID,
            focusedID: focusedElementID,
            pointerPt: pointerPt
        )
        let scene = renderContext.finishScene()
        lastSceneBuildMs = (CACurrentMediaTime() - tBuild0) * 1000.0
        lastScene = scene
        sceneGeneration &+= 1
        components.frameBuilt()
        syncCaretBlinkTimer()

        let tDrawable0 = CACurrentMediaTime()
        guard let drawable = metalLayer.nextDrawable() else { return false }
        let drawableWaitMs = (CACurrentMediaTime() - tDrawable0) * 1000.0
        let vsyncMs: Double = {
            if let screen = window?.screen ?? NSScreen.main, screen.maximumFramesPerSecond > 0 {
                return 1000.0 / Double(screen.maximumFramesPerSecond)
            }
            return 8.333
        }()
        let m = compositor.encode(
            scene: scene,
            drawable: drawable,
            presentsWithTransaction: effectiveSyncPresent,
            drawableWaitMs: drawableWaitMs,
            expectedVsyncMs: vsyncMs
        )
        // Release transient GPU arrays on `lastScene` immediately after encode copies them to Metal ring
        // buffers so `renderContext`'s backing arrays remain uniquely referenced (zero 120 Hz COW churn!).
        lastScene?.releaseGeometryStorage()
        guard m.wasSubmitted else { return false }
        let totalAppWorkMs = lastStepMs + lastSceneBuildMs + m.cpuEncodeMs
        ctrl.didCommitFrame(totalAppWorkMs: totalAppWorkMs, cpuEncodeMs: m.cpuEncodeMs, gpuExecMs: m.gpuTimingValid ? m.gpuExecMs : nil)
        renderedFrameCount += 1

        if isFinalIdleFrame {
            liveFPS = 0
            return true
        }

        // Record live FPS & frame-interval history
        if let prev = recentFrameTimestamps.last {
            let intervalMs = (now - prev) * 1000.0
            if intervalMs > 0.5 && intervalMs < 250 {
                frameIntervalHistoryMs.append(intervalMs)
                if frameIntervalHistoryMs.count > 90 { frameIntervalHistoryMs.removeFirst() }
            }
        }
        recentFrameTimestamps.append(now)
        while let first = recentFrameTimestamps.first, (now - first) > 1.0 {
            recentFrameTimestamps.removeFirst()
        }
        liveFPS = Double(recentFrameTimestamps.count)
        return true
    }

    /// Headless deterministic snapshot of the current controller at the current viewport & scale.
    public func captureHeadlessSnapshot(scaleOverride: Float? = nil) throws -> (image: CGImage, scene: RenderScene, metrics: PerfMetrics) {
        let scale = scaleOverride ?? currentBackingScale()
        let size = bounds.width > 10 ? bounds.size : CGSize(width: 1280, height: 820)
        let now = CACurrentMediaTime()
        compositor.atlas.beginFrame(now: now)
        renderContext.beginFrame(
            viewportPt: size,
            scale: scale,
            isLightMode: isLightMode,
            time: Float(now - startTime),
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        )
        controller?.buildScene(
            ctx: renderContext,
            viewportPt: size,
            scale: scale,
            isLightMode: isLightMode,
            hoveredID: hoveredElementID,
            focusedID: focusedElementID,
            pointerPt: pointerPt
        )
        let scene = renderContext.finishScene()
        lastScene = scene
        sceneGeneration &+= 1
        components.frameBuilt()
        syncCaretBlinkTimer()
        let (img, metrics) = try compositor.encodeOffscreen(scene: scene)
        return (img, scene, metrics)
    }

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

    public override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        pointerPt = pt
        if (CACurrentMediaTime() - lastScrollTime) < 0.14 { return }
        let hit = lastScene?.hitTest(pointPt: pt)
        hoveredElementID = hit?.id
        updateCursor(for: hit, pointPt: pt)
        controller?.handleHover(id: hit?.id, pointerPt: pt)
        requestRender()
    }

    public override func mouseExited(with event: NSEvent) {
        pointerPt = nil
        hoveredElementID = nil
        NSCursor.arrow.set()
        controller?.handleHover(id: nil, pointerPt: nil)
        requestRender()
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if hasMarkedText(), inputContext?.handleEvent(event) == true {
            requestRender()
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        pointerPt = pt
        isCaretBlinkVisible = true
        caretBlinkStartTime = CACurrentMediaTime()
        let mods = mapModifiers(event.modifierFlags)
        if hasMarkedText(), let curCtx = controller?.activeTextInputContext, !curCtx.rectPt.contains(pt) {
            inputContext?.discardMarkedText()
            controller?.mutateActiveTextEditor { $0.unmarkText() }
        }
        if controller?.handlePointerDown(pointPt: pt, clickCount: event.clickCount, modifiers: mods) == true {
            isPointerDragging = true
            if let activeID = controller?.activeTextInputContext?.id {
                focusedElementID = activeID
            }
            syncCaretBlinkTimer()
            requestRender(immediateWake: true)
            return
        }
        if let hit = lastScene?.hitTest(pointPt: pt) {
            if hit.role == .group && controller?.isWindowDragRegion(pointPt: pt) == true {
                window?.performDrag(with: event)
                return
            }
            if focusedElementID != hit.id && hasMarkedText() {
                inputContext?.discardMarkedText()
                controller?.mutateActiveTextEditor { $0.unmarkText() }
            }
            focusedElementID = hit.id
            controller?.handleAction(id: hit.id, pointPt: pt, modifiers: mods, clickCount: event.clickCount)
            requestRender(immediateWake: true)
            return
        }
        // Drag window smoothly from empty titlebar/chrome areas
        if controller?.isWindowDragRegion(pointPt: pt) == true {
            window?.performDrag(with: event)
        }
    }

    public override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let pt = convert(event.locationInWindow, from: nil)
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
            updateLayer()
            NSMenu.popUpContextMenu(finalMenu, with: event, for: self)
            requestRender()
        } else if !isPointerDragging, controller?.componentRuntime?.captured != nil {
            isSecondaryDragging = true
        } else {
            super.rightMouseDown(with: event)
        }
    }

    /// A part that took the right button's press hears the rest of it like any drag.
    public override func rightMouseDragged(with event: NSEvent) {
        guard isSecondaryDragging else { return super.rightMouseDragged(with: event) }
        let pt = convert(event.locationInWindow, from: nil)
        pointerPt = pt
        controller?.handlePointerDrag(pointPt: pt)
        requestRender()
    }

    public override func rightMouseUp(with event: NSEvent) {
        guard isSecondaryDragging else { return super.rightMouseUp(with: event) }
        isSecondaryDragging = false
        controller?.handlePointerUp(pointPt: convert(event.locationInWindow, from: nil))
        requestRender()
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
        let pt = convert(event.locationInWindow, from: nil)
        pointerPt = pt
        if isPointerDragging {
            controller?.handlePointerDrag(pointPt: pt)
            requestRender()
        }
    }

    public override func mouseUp(with event: NSEvent) {
        if hasMarkedText(), inputContext?.handleEvent(event) == true {
            requestRender()
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        if isPointerDragging {
            isPointerDragging = false
            controller?.handlePointerUp(pointPt: pt)
            requestRender()
        }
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
        lastScrollTime = CACurrentMediaTime()
        // The event's hardware time (the display link's clock), never later than now.
        let eventTime = min(timestamp ?? lastScrollTime, lastScrollTime)
        pointerPt = pt
        let mayBegin = phase == .mayBegin
        let began = phase == .began
        let cancelled = phase == .cancelled || momentumPhase == .cancelled
        let gestureEnded = phase == .ended || phase == .cancelled
        let isMomentum = momentumPhase != []
        let momentumEnded = momentumPhase == .ended || momentumPhase == .cancelled
        let statelessPrecise = isPrecise && phase == [] && !isMomentum

        if mayBegin || began {
            scrollStatelessEndWorkItem?.cancel()
            scrollStatelessEndWorkItem = nil
            isStatelessScrollActive = false
            scrollAxisLock = .undecided
            scrollAccumDX = 0
            scrollAccumDY = 0
            scrollSignedDX = 0
            scrollSignedDY = 0
            scrollGestureDispatchedBegan = false
            if mayBegin { return }
        }

        if isPrecise {
            if statelessPrecise {
                if !isStatelessScrollActive {
                    scrollAxisLock = .undecided
                    scrollAccumDX = 0
                    scrollAccumDY = 0
                    scrollSignedDX = 0
                    scrollSignedDY = 0
                    scrollGestureDispatchedBegan = false
                    isStatelessScrollActive = true
                }
                scheduleStatelessScrollEnd()
            } else if isStatelessScrollActive {
                scrollStatelessEndWorkItem?.cancel()
                scrollStatelessEndWorkItem = nil
                isStatelessScrollActive = false
            }

            var justLocked = false
            if scrollAxisLock == .undecided {
                scrollAccumDX += abs(dx)
                scrollAccumDY += abs(dy)
                scrollSignedDX += dx
                scrollSignedDY += dy
                // Nothing scrolls sideways here: vertical from the first event, with nothing held back.
                let sideways = lastScene?.horizontalScrollZone(at: pt)
                if scrollAccumDX + scrollAccumDY >= 4.0 || sideways == nil {
                    if let hZone = lastScene?.horizontalScrollZone(at: pt),
                       scrollAccumDX > scrollAccumDY * 1.15 {
                        scrollAxisLock = .horizontal(zoneID: hZone.id)
                    } else {
                        scrollAxisLock = .vertical
                    }
                    justLocked = true
                } else if !gestureEnded && !momentumEnded {
                    return
                }
            }

            let effDX = justLocked ? scrollSignedDX : dx
            let effDY = justLocked ? scrollSignedDY : dy

            switch scrollAxisLock {
            case .horizontal(let zoneID):
                if !isMomentum {
                    // The finger's movement, on a timeline the frame loop samples once per frame
                    // (`drainHorizontalScroll`), as vertical scrolling is.
                    if cancelled {
                        horizontalScroll.reset()
                        if horizontalScrollOpen, let zone = horizontalScrollZone {
                            controller?.handleHorizontalScroll(zoneID: zone, deltaX: 0, isPrecise: true, began: false, ended: true, isMomentum: false, cancelled: true, viewportPt: bounds.size)
                        }
                        horizontalScrollOpen = false
                        scrollGestureDispatchedBegan = false
                        scrollAxisLock = .undecided
                    } else {
                        if abs(effDX) > 0.05 {
                            if horizontalScrollZone != zoneID || (!horizontalScrollOpen && horizontalScroll.isSettled) {
                                horizontalScroll.reset()
                            }
                            horizontalScrollZone = zoneID
                            horizontalScroll.add(Double(effDX), at: eventTime, arrival: lastScrollTime)
                            scrollGestureDispatchedBegan = true
                        }
                        if gestureEnded {
                            horizontalScroll.end()
                            scrollGestureDispatchedBegan = false
                        }
                    }
                } else {
                    if abs(effDX) > 0.05 && !cancelled {
                        controller?.handleHorizontalScroll(zoneID: zoneID, deltaX: effDX, isPrecise: true, began: false, ended: false, isMomentum: true, cancelled: false, viewportPt: bounds.size)
                    }
                    if momentumEnded || abs(effDX) < 0.05 {
                        controller?.handleHorizontalScroll(zoneID: zoneID, deltaX: 0, isPrecise: true, began: false, ended: true, isMomentum: true, cancelled: cancelled, viewportPt: bounds.size)
                    }
                    if momentumEnded {
                        scrollAxisLock = .undecided
                        scrollGestureDispatchedBegan = false
                    }
                }
            case .vertical, .undecided:
                // Finger and momentum deltas alike, 1:1 (macOS supplies the inertia), on a timeline
                // the frame loop samples once per frame (`drainVerticalScroll`). Momentum is damped
                // first by the controller's extra friction, and dropped once that has run it out.
                var dy = Double(effDY)
                if isMomentum {
                    if momentumPhase == .began { verticalMomentum.begin(at: eventTime) }
                    if let damped = verticalMomentum.damp(dy, at: eventTime) {
                        dy = damped
                    } else {
                        dy = 0
                        verticalScroll.end()
                    }
                } else {
                    verticalMomentum = MomentumFriction(friction: controller?.verticalMomentumFriction ?? 0)
                }
                if !cancelled && abs(effDY) > 0.05 && dy != 0 {
                    verticalScroll.add(dy, at: eventTime, arrival: lastScrollTime)
                    verticalStreamIsMomentum = isMomentum
                    scrollEventsSinceFrame += 1
                    scrollGestureDispatchedBegan = true
                }
                // Lifted, momentum done, or cancelled: no more prediction, settle on what came in.
                // Momentum that follows a lift reopens the stream.
                if gestureEnded || momentumEnded || cancelled {
                    verticalScroll.end()
                }
                if gestureEnded { scrollGestureDispatchedBegan = false }
                if momentumEnded || cancelled {
                    scrollAxisLock = .undecided
                    scrollGestureDispatchedBegan = false
                }
            }
        } else {
            // A wheel notch: the controller eases toward it (`isPrecise: false`).
            controller?.handleVerticalScroll(deltaY: dy, isPrecise: false, began: false, ended: false, viewportPt: bounds.size)
        }
        inputContext?.invalidateCharacterCoordinates()
        // The next vsync draws it. Drawing now, between vsyncs, would put the first frame of every
        // scroll off the display's cadence.
        requestRender()
    }

    private func scheduleStatelessScrollEnd() {
        scrollStatelessEndWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isStatelessScrollActive else { return }
            self.finishStatelessScrollGesture()
        }
        scrollStatelessEndWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: item)
    }

    /// Terminates an active phase-less precise scroll gesture (invoked on inactivity timeout or tests).
    public func finishStatelessScrollGesture() {
        scrollStatelessEndWorkItem?.cancel()
        scrollStatelessEndWorkItem = nil
        guard isStatelessScrollActive else { return }
        isStatelessScrollActive = false
        switch scrollAxisLock {
        case .horizontal:
            horizontalScroll.end()
        case .vertical, .undecided:
            verticalScroll.end()
        }
        scrollAxisLock = .undecided
        scrollGestureDispatchedBegan = false
        requestRender()
    }

    @objc private func handleMagnification(_ recognizer: NSMagnificationGestureRecognizer) {
        let phase: NSEvent.Phase
        switch recognizer.state {
        case .began: phase = .began
        case .changed: phase = .changed
        case .ended, .cancelled: phase = .ended
        default: return
        }
        let delta = Float(recognizer.magnification)
        recognizer.magnification = 0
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
        let keyEv = KeyEvent(
            keyCode: event.keyCode,
            characters: event.characters ?? "",
            charactersIgnoringModifiers: event.charactersIgnoringModifiers ?? "",
            modifiers: mapModifiers(event.modifierFlags),
            isRepeat: event.isARepeat
        )
        let prevEditorID = controller?.activeTextInputContext?.id
        let hadMarked = hasMarkedText()
        if controller?.handleKeyDown(keyEv) == true {
            let nextEditorID = controller?.activeTextInputContext?.id
            if hadMarked && prevEditorID != nextEditorID {
                inputContext?.discardMarkedText()
            }
            window?.makeFirstResponder(self)
            isCaretBlinkVisible = true
            caretBlinkStartTime = CACurrentMediaTime()
            if let activeID = nextEditorID {
                focusedElementID = activeID
            } else if prevEditorID != nil {
                focusedElementID = nil
            }
            syncCaretBlinkTimer()
            requestRender(immediateWake: true)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    public override func keyDown(with event: NSEvent) {
        isCaretBlinkVisible = true
        caretBlinkStartTime = CACurrentMediaTime()
        let activeTextBefore = controller?.activeTextInputContext
        // Escape during active IME composition cancels marked text FIRST before switching logical focus!
        if event.keyCode == 53 && activeTextBefore != nil && hasMarkedText() {
            interpretKeyEvents([event])
            ensureActiveEditorCaretVisible()
            requestRender()
            return
        }
        let keyEv = KeyEvent(
            keyCode: event.keyCode,
            characters: event.characters ?? "",
            charactersIgnoringModifiers: event.charactersIgnoringModifiers ?? "",
            modifiers: mapModifiers(event.modifierFlags),
            isRepeat: event.isARepeat
        )
        if controller?.handleKeyDown(keyEv) == true {
            heldKeys[event.keyCode] = keyEv
            if let activeID = controller?.activeTextInputContext?.id {
                focusedElementID = activeID
            } else if activeTextBefore != nil {
                focusedElementID = nil
            }
            syncCaretBlinkTimer()
            requestRender(immediateWake: true)
            return
        }
        let activeText = controller?.activeTextInputContext
        // Keyboard Tab / Shift+Tab focus loop across interactive controls (except multiline Tab indent)
        if event.keyCode == 48 {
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
                    return
                }
            }
        }
        // Space or Return activates the keyboard-focused button/tab/toggle when not editing text
        if activeText == nil, (event.keyCode == 36 || event.keyCode == 49),
           let fid = focusedElementID,
           let region = lastScene?.hitRegions.first(where: { $0.id == fid && $0.isEnabled }) {
            performAccessibilityPress(regionID: region.id, centerPt: CGPoint(x: region.rectPt.midX, y: region.rectPt.midY))
            return
        }
        if activeText != nil {
            interpretKeyEvents([event])
            ensureActiveEditorCaretVisible()
            requestRender()
            return
        }
        super.keyDown(with: event)
    }

    public override func keyUp(with event: NSEvent) {
        guard let pressed = heldKeys.removeValue(forKey: event.keyCode) else {
            super.keyUp(with: event)
            return
        }
        controller?.handleKeyUp(pressed)
        requestRender(immediateWake: true)
    }

    public override func flagsChanged(with event: NSEvent) {
        // AppKit sends no key-up for a key let go while ⌘ is down.
        if event.modifierFlags.contains(.command) { releaseHeldKeys() }
        super.flagsChanged(with: event)
    }

    private func releaseHeldKeys() {
        guard !heldKeys.isEmpty else { return }
        for key in heldKeys.values { controller?.handleKeyUp(key) }
        heldKeys.removeAll()
        requestRender()
    }

    private func ensureActiveEditorCaretVisible() {
        guard let ctx = controller?.activeTextInputContext else { return }
        let padX: Float = 24
        let padY: Float = ctx.multiline ? 20 : 12
        let vpW = max(24, Float(ctx.rectPt.width - ctx.trailingInsetPt) - padX)
        let vpH = max(18, Float(ctx.rectPt.height) - padY)
        controller?.mutateActiveTextEditor { editor in
            let updatedLayout = TextEditorLayout.compute(
                text: editor.text,
                atlas: compositor.atlas,
                role: ctx.layout.role,
                fontSizePt: ctx.layout.fontSizePt,
                lineHeightPt: ctx.layout.lineHeightPt,
                maxWidthPt: vpW,
                multiline: ctx.multiline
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
        let padY: CGFloat = ctx.multiline ? 10 : max(4, (ctx.rectPt.height - CGFloat(ctx.layout.lineHeightPt)) * 0.5)
        let rawX = ctx.rectPt.minX + 12 + CGFloat(p0.xPt - ed.scrollX)
        let rawY = ctx.rectPt.minY + padY + CGFloat(p0.yPt - ed.scrollY)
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
        let localPt = CGPoint(x: viewPt.x - ctx.rectPt.minX - 12 + CGFloat(ed.scrollX), y: viewPt.y - ctx.rectPt.minY - 10 + CGFloat(ed.scrollY))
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
            NSPasteboard.general.setString(ed.selectedText, forType: .string)
            return
        }
        _ = controller?.copyReadOnlySelection()
    }

    @objc public func cut(_ sender: Any?) {
        guard let ed = controller?.readActiveTextEditor(), !ed.selectedText.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ed.selectedText, forType: .string)
        controller?.mutateActiveTextEditor { $0.perform(.deleteBackward) }
        ensureActiveEditorCaretVisible()
        requestRender()
    }

    @objc public func paste(_ sender: Any?) {
        guard let raw = NSPasteboard.general.string(forType: .string), !raw.isEmpty else { return }
        let multiline = controller?.activeTextInputContext?.multiline ?? true
        let s = multiline ? raw : raw.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        controller?.mutateActiveTextEditor { $0.insertText(s) }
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
