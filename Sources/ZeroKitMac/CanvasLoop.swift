#if os(macOS)
import AppKit
import QuartzCore

/// What keeps the canvas's frames coming and what lets it rest: the display link, the caret's blink, whether the
/// canvas is at rest, the wait before a resting canvas gives memory back, and the App Nap opt-out. The canvas says
/// what happened and asks what is so. Nothing else changes its state, and all of it ends when the canvas goes.
@MainActor
final class CanvasLoop {
    private var link: CADisplayLink?
    /// What the link calls. It holds the canvas weakly, so the link doesn't keep the canvas alive.
    private var linkTarget: AnyObject?
    private var caretTimer: Timer?
    private var caretStart: CFTimeInterval = CACurrentMediaTime()
    private var reclaim: DispatchWorkItem?
    private var appNapToken: NSObjectProtocol?

    /// The caret is in the shown half of its blink.
    private(set) var isCaretVisible = true
    /// Nothing moves and nothing is owed: the display link is paused and no frames are drawn.
    private(set) var isIdleSuspended = false
    private(set) var idleSuspensionCount = 0

    deinit {
        link?.invalidate()
        caretTimer?.invalidate()
        reclaim?.cancel()
        if let appNapToken { ProcessInfo.processInfo.endActivity(appNapToken) }
    }

    // MARK: The display link

    var hasLink: Bool { link != nil }

    /// Paused, or not made yet. Setting it does nothing without a link.
    var isLinkPaused: Bool {
        get { link?.isPaused ?? true }
        set { link?.isPaused = newValue }
    }

    func started(_ link: CADisplayLink, target: AnyObject) {
        self.link = link
        linkTarget = target
    }

    /// Runs the link again, at up to 120 frames a second.
    func wakeLink() {
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link?.isPaused = false
    }

    /// Ends the link, the caret's blink and the wait to give memory back: the canvas is hidden or left its window.
    func stop() {
        link?.invalidate()
        link = nil
        linkTarget = nil
        stopCaretBlink()
        cancelReclaim()
    }

    // MARK: Rest

    /// The canvas is at rest. `counted` is false when the rest isn't one to report.
    func rest(counted: Bool = true) {
        isIdleSuspended = true
        if counted { idleSuspensionCount += 1 }
    }

    /// Something asked for a frame.
    func endRest() { isIdleSuspended = false }

    /// Runs `body` once the canvas has rested for `seconds`, in place of any earlier wait. `cancelReclaim` stops it.
    func reclaim(after seconds: Double, _ body: @escaping () -> Void) {
        reclaim?.cancel()
        let item = DispatchWorkItem(block: body)
        reclaim = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    func cancelReclaim() {
        reclaim?.cancel()
        reclaim = nil
    }

    /// Opts out of App Nap's timer throttling, which stutters the first scroll after a rest. The system can still
    /// sleep when idle.
    func optOutOfAppNap() {
        guard appNapToken == nil else { return }
        appNapToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: "ZeroKit 120Hz interactive Metal UI"
        )
    }

    func endAppNapOptOut() {
        if let token = appNapToken {
            ProcessInfo.processInfo.endActivity(token)
            appNapToken = nil
        }
    }

    // MARK: The caret's blink

    var isCaretBlinking: Bool { caretTimer != nil }

    func blinkCaret(with timer: Timer) { caretTimer = timer }

    func stopCaretBlink() {
        caretTimer?.invalidate()
        caretTimer = nil
    }

    /// Shows the caret. True when it was hidden, so there is something new to draw.
    @discardableResult
    func showCaret() -> Bool {
        guard !isCaretVisible else { return false }
        isCaretVisible = true
        return true
    }

    func toggleCaret() { isCaretVisible.toggle() }

    /// Focus or a press came at `now`: the caret shows, and the time until its blink settles starts over.
    func restartCaret(at now: CFTimeInterval) {
        isCaretVisible = true
        caretStart = now
    }

    /// Seconds since the caret's blink last started over.
    func caretAge(at now: CFTimeInterval) -> CFTimeInterval { now - caretStart }
}
#endif
