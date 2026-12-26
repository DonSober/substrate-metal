#if os(macOS)
import AppKit
import Foundation
import Metal
import QuartzCore
import ZeroKitCore

// The canvas's frames: presenting in step with a live resize or a change of screen, the display link that draws
// while something moves and stops when nothing does, the caret's blink, and drawing one frame, on screen or off.
// The view, its window and its layers are in ZeroKitCanvasView.swift, and its input in ZeroKitCanvasView+Input.swift.

/// Weak proxy preventing `CADisplayLink` <-> `NSView` retain cycles.
private final class WeakDisplayLinkProxy: NSObject {
    weak var target: ZeroKitCanvasView?
    init(_ target: ZeroKitCanvasView) { self.target = target }
    @MainActor @objc func tick(_ link: CADisplayLink) { target?.handleDisplayLinkTick(link) }
}

extension ZeroKitCanvasView {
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

    @objc func handleBackingChange() {
        presentAtomically(reason: .backingChange)
        inputContext?.invalidateCharacterCoordinates()
    }

    @objc func handleScreenChange() {
        // Rebind CADisplayLink to the new display's refresh rate (e.g. 60Hz <-> 120Hz ProMotion)
        let wasPaused = loop.isLinkPaused
        stopDisplayLink()
        setupDisplayLinkIfNeeded()
        loop.isLinkPaused = wasPaused
        presentAtomically(reason: .backingChange)
        inputContext?.invalidateCharacterCoordinates()
    }

    @objc func handleOcclusionChange() {
        guard let win = window else { return }
        if !win.occlusionState.contains(.visible) {
            pauseDisplayLinkForIdle(renderFinalIdleFrame: false, countAsIdleRest: false)
            loop.endAppNapOptOut()
            compositor.enterIdleMemoryReclaim()
        } else {
            loop.optOutOfAppNap()
            requestRender()
        }
    }

    @objc func handleWillMiniaturize() {
        pauseDisplayLinkForIdle(renderFinalIdleFrame: false, countAsIdleRest: false)
        loop.endAppNapOptOut()
        compositor.enterIdleMemoryReclaim()
    }

    func currentBackingScale() -> Float {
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
        guard bounds.width > 1, bounds.height > 1, !clock.isDrawing else { return false }
        loop.cancelReclaim()
        let geom = syncLayerGeometry()
        let now = CACurrentMediaTime()
        // Deduplicate back-to-back windowAttach / setFrameSize / updateLayer synchronous presents for the exact same size
        if (reason == .liveResize || reason == .windowAttach) && clock.wasPresentedInStep(pxW: geom.pxW, pxH: geom.pxH, within: 0.032, of: now) {
            return false
        }
        // Keep 120 Hz animations (e.g. Reflow Auto-Drift, Orbit, Springs) running smoothly during live window resize!
        let stepDt: Float
        if reason == .liveResize {
            stepDt = clock.stepOutOfBand(at: now)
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
            clock.presentedInStep(pxW: geom.pxW, pxH: geom.pxH, at: now)
            if reason == .liveResize {
                synchronousResizeFrames += 1
                inputContext?.invalidateCharacterCoordinates()
            }
        }
        CATransaction.commit()
        // Keep presentsWithTransaction continuously latched during manual OR programmatic live resize
        // so CAMetalLayer never stalls toggling transaction mode every frame!
        if !effectiveLiveResize {
            let restore = clock.startPresentRestore()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.clock.isLatestPresentRestore(restore), !self.effectiveLiveResize else { return }
                self.metalLayer.presentsWithTransaction = false
                self.metalLayer.maximumDrawableCount = Self.drawableCount
            }
        }
        return submitted
    }

    // MARK: - 120Hz ProMotion CADisplayLink & True 0 Hz Idle Suspension

    public func requestRender(immediateWake: Bool = false) {
        let wasIdle = isIdleSuspended
        loop.cancelReclaim()
        clock.oweFrame()
        loop.endRest()
        clock.active(at: CACurrentMediaTime())
        loop.optOutOfAppNap()
        setupDisplayLinkIfNeeded()
        if loop.hasLink, loop.isLinkPaused {
            clock.woke(at: CACurrentMediaTime())
            compositor.timingRing.resetPresentedBaseline()
            loop.wakeLink()
        }
        // Immediate wake from 0 Hz idle on user input: submit immediately instead of waiting up to 1 full vsync!
        if immediateWake && wasIdle && window != nil && !clock.isDrawing && !effectiveLiveResize {
            let geom = syncLayerGeometry()
            clock.clearOwedFrame()
            _ = renderSingleFrame(dt: 1.0 / 120.0, scale: geom.scale, presentsWithTransaction: false)
        }
    }

    func setupDisplayLinkIfNeeded() {
        guard !loop.hasLink, window != nil else { return }
        let proxy = WeakDisplayLinkProxy(self)
        let dl = self.displayLink(target: proxy, selector: #selector(WeakDisplayLinkProxy.tick(_:)))
        dl.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        dl.add(to: .main, forMode: .common)
        loop.started(dl, target: proxy)
        clock.linkStarted()
    }

    func stopDisplayLink() { loop.stop() }

    /// Lightweight 0.56s (~1.8Hz) caret blink timer matching macOS NSTextView cadence.
    /// Automatically pauses whenever no text field is focused, text is selected, window resigns key,
    /// OR after `caretBlinkSettleSeconds` (10.6s) of editing inactivity so the caret settles solid-visible
    /// and Metal sees 0 passes/s — allowing Apple's GPU driver to release its ~193 MB idle driver heap!
    func syncCaretBlinkTimer() {
        let shouldBlink: Bool = {
            guard window?.isKeyWindow == true,
                  window?.occlusionState.contains(.visible) == true,
                  controller?.activeTextInputContext != nil,
                  let ed = controller?.readActiveTextEditor(),
                  ed.selectionUTF16.isEmpty,
                  !ed.hasMarkedText else { return false }
            let sinceEdit = Date().timeIntervalSinceReferenceDate - ed.lastEditWallTime
            let sinceFocus = loop.caretAge(at: CACurrentMediaTime())
            if min(sinceEdit, sinceFocus) >= caretBlinkSettleSeconds {
                return false
            }
            return true
        }()
        if !shouldBlink {
            loop.stopCaretBlink()
            loop.showCaret()
            return
        }
        guard !loop.isCaretBlinking else { return }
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
                let sinceFocus = self.loop.caretAge(at: CACurrentMediaTime())
                if min(elapsed, sinceFocus) >= self.caretBlinkSettleSeconds {
                    // Settle solid-visible and stop waking Metal so GPU driver releases ~193 MB idle heap
                    self.loop.stopCaretBlink()
                    if self.loop.showCaret() { self.requestRender() }
                    return
                }
                if elapsed < 0.50 {
                    if self.loop.showCaret() { self.requestRender() }
                    return
                }
                self.loop.toggleCaret()
                self.requestRender()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        loop.blinkCaret(with: timer)
    }

    /// Unconditionally encodes and presents one live frame right now (respecting `metalLayer.presentsWithTransaction`
    /// without blocking the main thread on `waitUntilScheduled` during normal non-resize presentation).
    @discardableResult
    public func renderNowSynchronously(settleIdle: Bool = false) -> Bool {
        guard window != nil, !clock.isDrawing else { return false }
        loop.cancelReclaim()
        clock.clearOwedFrame()
        clock.active(at: CACurrentMediaTime())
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
            if !loop.isLinkPaused { loop.isLinkPaused = true }
            if !isIdleSuspended { loop.rest() }
            clock.forgetRate()
            reclaimWhenRested()
        }
        return ok
    }

    public func settleIdleIfInactive(renderFinalIdleFrame: Bool = true) {
        if !loop.isLinkPaused {
            pauseDisplayLinkForIdle(renderFinalIdleFrame: renderFinalIdleFrame)
        } else if !isIdleSuspended {
            loop.rest()
            clock.forgetRate()
            if renderFinalIdleFrame, window != nil {
                let geom = syncLayerGeometry()
                renderSingleFrame(dt: 1.0 / 120.0, scale: geom.scale, presentsWithTransaction: false, isFinalIdleFrame: true)
            }
        }
    }

    private func pauseDisplayLinkForIdle(renderFinalIdleFrame: Bool = true, countAsIdleRest: Bool = true) {
        guard !loop.isLinkPaused else { return }
        loop.isLinkPaused = true
        loop.rest(counted: countAsIdleRest)
        clock.forgetRate()
        // Encode one final quiescent frame so on-screen telemetry visibly reflects "Idle · 0 Hz"
        // before the display link stays completely asleep.
        if renderFinalIdleFrame, window != nil {
            let geom = syncLayerGeometry()
            renderSingleFrame(dt: 1.0 / 120.0, scale: geom.scale, presentsWithTransaction: false, isFinalIdleFrame: true)
        }
        reclaimWhenRested()
    }

    /// Gives the GPU's and the atlas's idle memory back, and App Nap its say, once the canvas has rested 1.5 s:
    /// by then the frames in flight have drained. A frame asked for meanwhile cancels it.
    private func reclaimWhenRested() {
        loop.reclaim(after: 1.5) { [weak self] in
            guard let self, self.isIdleSuspended else { return }
            self.loop.endAppNapOptOut()
            self.compositor.enterIdleMemoryReclaim()
        }
    }

    @objc fileprivate func handleDisplayLinkTick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        // Motion is stepped from one frame's display time to the next, not by when this callback
        // happened to run: callback jitter would otherwise move springs and eases unevenly.
        let dt = clock.step(target: link.targetTimestamp, timestamp: link.timestamp)

        // Allow vblank-synced programmatic window resize sweeps to present cleanly once per vblank
        // (zero unaligned Timer drift, zero re-entrancy, zero double-render).
        if controller?.prepareVBlankWindowFrame(now: now) == true {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            clock.clearOwedFrame()
            return
        }

        let geom = syncLayerGeometry()

        // Deduplication guard against live-resize & programmatic synchronous presents
        if clock.wasPresentedInStep(pxW: geom.pxW, pxH: geom.pxH, within: 0.016, of: now) {
            return
        }

        clock.stepped(at: now)
        let scrollEvents = scroll.takeEventCount()
        let scrollDelta = drainScroll(frameTime: link.timestamp)
        let scrolling = !scroll.isSettled
        let tStep0 = CACurrentMediaTime()
        let ctrlAnimating = controller?.step(dt: dt, viewportPt: bounds.size, now: now) ?? false
        lastStepMs = (CACurrentMediaTime() - tStep0) * 1000.0
        let hasVideo = controller?.hasActiveVideo ?? false
        let needsFrame = clock.isFrameOwed || ctrlAnimating || scrolling || (lastScene?.isAnimating ?? false)

        if !needsFrame {
            if hasVideo {
                // Native 30 Hz video idle cadence
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
                guard clock.takeVideoFrame(at: now) else { return }
                renderSingleFrame(dt: dt, scale: geom.scale, presentsWithTransaction: false)
                return
            }
            if clock.hasRested(by: now) {
                pauseDisplayLinkForIdle()
            }
            return
        }

        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        clock.clearOwedFrame()
        let tFrame0 = CACurrentMediaTime()
        renderSingleFrame(dt: dt, scale: geom.scale, presentsWithTransaction: false)
        if clock.tracesScroll && (scrolling || scrollDelta != 0 || scrollEvents > 0) {
            traceFrame(link: link, dt: Double(dt), events: scrollEvents, delta: scrollDelta, scale: Double(geom.scale),
                       frameMs: (CACurrentMediaTime() - tFrame0) * 1000)
        }
    }

    /// Hands the controller what the trackpad has scrolled as of `frameTime`, as each frame does: `processScrollEvent`
    /// only puts a movement on a timeline. A harness with no display link calls this after a gesture's events, with a
    /// time well past them, and gets all of it at once and then its end. Returns the vertical movement handed over.
    @discardableResult
    public func drainScroll(frameTime: CFTimeInterval) -> Double {
        let handed = scroll.drain(frameTime: frameTime, controller: controller, viewportPt: bounds.size)
        if handed.moved {
            clock.oweFrame()
            clock.active(at: CACurrentMediaTime())
        }
        if handed.sidewaysEnded { clock.oweFrame() }
        return handed.vertical
    }

    /// One scroll trace line: when the frame was due and shown, the time stepped, the trackpad
    /// events that came in since the last frame, the movement handed over (and on device pixels,
    /// what the eye sees), and how long the frame took on the main thread.
    private func traceFrame(link: CADisplayLink, dt: Double, events: Int, delta: Double, scale: Double, frameMs: Double) {
        let drawnNow = (scroll.verticalScroll.sampled * scale).rounded() / scale
        let drawnStep = clock.traceStep(to: drawnNow)
        let line = String(format: "scroll vsync=%.4f target=%.4f dt=%.2fms events=%d delta=%+.2f drawn=%+.1f interval=%.2fms lag=%.2fms build=%.2fms frame=%.2fms\n",
                          link.timestamp, link.targetTimestamp, dt * 1000, events, delta, drawnStep,
                          scroll.verticalScroll.interval * 1000, scroll.verticalScroll.latency * 1000, lastSceneBuildMs, frameMs)
        FileHandle.standardError.write(line.data(using: .utf8)!)
    }

    @discardableResult
    private func renderSingleFrame(dt: Float, scale: Float, presentsWithTransaction: Bool, isFinalIdleFrame: Bool = false) -> Bool {
        guard !clock.isDrawing, let ctrl = controller, bounds.width > 1, bounds.height > 1 else { return false }
        clock.startDrawing()
        defer { clock.finishDrawing() }
        let effectiveSyncPresent = presentsWithTransaction || metalLayer.presentsWithTransaction
        let now = CACurrentMediaTime()
        let tBuild0 = CACurrentMediaTime()
        compositor.atlas.beginFrame(now: now)

        renderContext.beginFrame(
            viewportPt: bounds.size,
            scale: scale,
            isLightMode: isLightMode,
            time: clock.time(at: now),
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
        guard m.wasSubmitted else {
            if m.couldNotDraw {
                // A buffer, target or pipeline the frame needs couldn't be made. Owing it would build and fail the same frame
                // at every vsync, so it waits for the next change to ask, and the reason is written once.
                if clock.failedToDraw() {
                    let size = "\(drawable.texture.width)x\(drawable.texture.height)"
                    let line = "ZeroKit: a \(size) px frame of \(scene.totalUIInstances) shapes, \(scene.totalCards) cards and \(scene.totalGlyphQuads) glyphs wasn't drawn: Metal couldn't make a buffer, target or pipeline it needs. The window keeps its last frame until the next change.\n"
                    FileHandle.standardError.write(line.data(using: .utf8)!)
                }
            } else {
                // The GPU is behind. What the frame would have shown is still owed: without this the screen keeps
                // the frame before until the next input.
                clock.oweFrame()
            }
            return false
        }
        clock.drew()
        let totalAppWorkMs = lastStepMs + lastSceneBuildMs + m.cpuEncodeMs
        ctrl.didCommitFrame(totalAppWorkMs: totalAppWorkMs, cpuEncodeMs: m.cpuEncodeMs, gpuExecMs: m.gpuTimingValid ? m.gpuExecMs : nil)
        renderedFrameCount += 1

        if isFinalIdleFrame {
            clock.showNoRate()
            return true
        }

        clock.recordFrame(at: now)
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
            time: clock.time(at: now),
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
}
#endif
