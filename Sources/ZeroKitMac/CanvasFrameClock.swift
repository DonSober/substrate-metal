#if os(macOS)
import Foundation
import QuartzCore

/// The canvas's frame timing: how far motion steps each frame, when a frame was last presented in step with a
/// resize, whether one is owed or being drawn, when the loop may rest, and the frame rate it reports. The canvas says
/// what happened and asks what is due. Nothing else changes its state.
@MainActor
final class CanvasFrameClock {
    /// The display link's `targetTimestamp` at the last frame it stepped, or 0 after a wake or an
    /// out-of-band step: motion advances from one frame's display time to the next.
    private var lastTargetTimestamp: CFTimeInterval = 0
    private var lastPhysicsStepTime: CFTimeInterval = 0
    private var lastActivityTime: CFTimeInterval = CACurrentMediaTime()
    private var lastSyncResizeSizePx: (Int, Int) = (0, 0)
    private var lastSyncResizeTime: CFTimeInterval = 0
    private var lastVideoDrawTime: CFTimeInterval = 0
    private var recentFrameTimestamps: [CFTimeInterval] = []
    private let startTime: CFTimeInterval = CACurrentMediaTime()
    /// What the last trace line said was drawn, to give the step since.
    private var traceDrawn = 0.0
    private var hasFailedToDraw = false
    /// Counts the times the layer was set to go back to presenting freely, so that only the last one does it.
    private var presentRestore: UInt64 = 0

    /// `ZEROKIT_SCROLL_TRACE=1`: one line per frame on stderr while scrolling (the canvas's `traceFrame`).
    let tracesScroll = ProcessInfo.processInfo.environment["ZEROKIT_SCROLL_TRACE"] == "1"
    /// Something changed that no frame has shown yet.
    private(set) var isFrameOwed = true
    /// A frame is being built and encoded right now. Another can't start inside it.
    private(set) var isDrawing = false
    /// Frames drawn in the last second, or 0 at rest.
    private(set) var liveFPS: Double = 0
    /// The time between the last 90 frames, in milliseconds.
    private(set) var frameIntervalHistoryMs: [Double] = []

    // MARK: A frame owed, and one being drawn

    func oweFrame() { isFrameOwed = true }
    func clearOwedFrame() { isFrameOwed = false }
    func startDrawing() { isDrawing = true }
    func finishDrawing() { isDrawing = false }

    /// A frame couldn't be drawn at all. True the first time since one was, so the reason is written once and not
    /// at every try.
    func failedToDraw() -> Bool {
        defer { hasFailedToDraw = true }
        return !hasFailedToDraw
    }
    /// A frame was drawn and submitted.
    func drew() { hasFailedToDraw = false }

    // MARK: How far to step

    /// The display link was made: its first frame steps from its own timestamp.
    func linkStarted() { lastTargetTimestamp = 0 }

    /// The display link woke from rest at `now`.
    func woke(at now: CFTimeInterval) {
        lastTargetTimestamp = 0
        lastPhysicsStepTime = now
    }

    /// The step for a display link frame due at `target`: from the frame before's display time, not from when the
    /// callback ran, whose jitter would move springs and eases unevenly. Between 1/240 and 1/20 of a second.
    func step(target: CFTimeInterval, timestamp: CFTimeInterval) -> Float {
        let rawDt = lastTargetTimestamp > 0 ? target - lastTargetTimestamp : target - timestamp
        lastTargetTimestamp = target
        return Float(max(1.0 / 240.0, min(1.0 / 20.0, rawDt)))
    }

    /// The display link stepped the controller at `now`.
    func stepped(at now: CFTimeInterval) { lastPhysicsStepTime = now }

    /// The step for a frame drawn outside the display link at `now`, as a live resize draws them: since the last
    /// step of either kind. The display link's next frame then steps from its own timestamp.
    func stepOutOfBand(at now: CFTimeInterval) -> Float {
        let rawDt = lastPhysicsStepTime > 0 ? (now - lastPhysicsStepTime) : (1.0 / 120.0)
        lastPhysicsStepTime = now
        lastTargetTimestamp = 0
        return Float(max(1.0 / 240.0, min(1.0 / 20.0, rawDt)))
    }

    // MARK: Frames presented in step with a resize

    /// A frame of this size was presented with its transaction at `now`.
    func presentedInStep(pxW: Int, pxH: Int, at now: CFTimeInterval) {
        lastSyncResizeSizePx = (pxW, pxH)
        lastSyncResizeTime = now
    }

    /// Whether one of this size was presented that way less than `seconds` before `now`: another would repeat it.
    func wasPresentedInStep(pxW: Int, pxH: Int, within seconds: CFTimeInterval, of now: CFTimeInterval) -> Bool {
        lastSyncResizeSizePx == (pxW, pxH) && (now - lastSyncResizeTime) < seconds
    }

    /// A frame was presented with its transaction outside a live resize, so the layer goes back to presenting
    /// freely on the run loop's next turn. Returns what to ask `isLatestPresentRestore` with then: a later frame of
    /// the kind, or a resize from code, takes its place.
    func startPresentRestore() -> UInt64 {
        presentRestore &+= 1
        return presentRestore
    }
    /// A resize from code began: the layer stays as it is.
    func cancelPresentRestore() { presentRestore &+= 1 }
    func isLatestPresentRestore(_ id: UInt64) -> Bool { presentRestore == id }

    // MARK: Rest

    /// Something asked for a frame or moved at `now`.
    func active(at now: CFTimeInterval) { lastActivityTime = now }

    /// Nothing has asked for a frame for 1.2 s: the display link can stop.
    func hasRested(by now: CFTimeInterval) -> Bool { (now - lastActivityTime) >= 1.2 }

    /// With only a video playing, frames are drawn at its 30 a second. True when the next is due, which takes it.
    func takeVideoFrame(at now: CFTimeInterval) -> Bool {
        if (now - lastVideoDrawTime) < (1.0 / 32.0) { return false }
        lastVideoDrawTime = now
        return true
    }

    // MARK: What the canvas reports

    /// Seconds since the canvas was made, for shaders.
    func time(at now: CFTimeInterval) -> Float { Float(now - startTime) }

    /// A frame was shown at `now`: counts it in the rate and keeps the time since the one before.
    func recordFrame(at now: CFTimeInterval) {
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
    }

    /// The last frame before rest was shown: the rate reads 0.
    func showNoRate() { liveFPS = 0 }

    /// The loop is at rest: no rate, and the next frame starts a new count.
    func forgetRate() {
        liveFPS = 0
        recentFrameTimestamps.removeAll(keepingCapacity: true)
    }

    /// How far the scroll trace's drawn position moved since its last line.
    func traceStep(to drawnNow: Double) -> Double {
        defer { traceDrawn = drawnNow }
        return drawnNow - traceDrawn
    }
}
#endif
