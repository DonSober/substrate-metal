#if os(macOS)
import AppKit
import Foundation
import QuartzCore
import ZeroKitCore

/// The canvas's scrolling, from its events to the frames: which way a trackpad gesture has gone, what has come in,
/// and what the controller has been handed. The canvas gives it each event and each frame's time, and it tells the
/// controller. Nothing else changes its state.
@MainActor
final class CanvasScroll {
    /// When the last scroll event came. A pointer the page scrolls under isn't hovering for a moment after it.
    private(set) var lastScrollTime: CFTimeInterval = 0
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
    private var isStatelessScrollActive: Bool = false
    /// Vertical trackpad scrolling, resampled to the display (`ScrollResampler`): the controller
    /// hears it once per frame from the frame loop, never from the event.
    private(set) var verticalScroll = ScrollResampler()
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
    private var scrollStatelessEndWorkItem: DispatchWorkItem?

    /// A trackpad that sends no phases went quiet: the canvas ends the gesture and draws.
    var whenStatelessTimesOut: (() -> Void)?

    /// Everything handed over has been shown, and nothing more is coming.
    var isSettled: Bool { verticalScroll.isSettled && horizontalScroll.isSettled }

    /// The trackpad events since this was last asked, for the scroll trace.
    func takeEventCount() -> Int {
        defer { scrollEventsSinceFrame = 0 }
        return scrollEventsSinceFrame
    }

    /// Forgets which way the gesture in hand was going, as when the window stops being key. What has come in stays.
    func forgetGesture() {
        scrollStatelessEndWorkItem?.cancel()
        scrollStatelessEndWorkItem = nil
        isStatelessScrollActive = false
        scrollAxisLock = .undecided
        scrollAccumDX = 0
        scrollAccumDY = 0
        scrollSignedDX = 0
        scrollSignedDY = 0
    }

    /// One scroll event, precise or a wheel's notch. A trackpad's movement only goes on a timeline, for `drain`
    /// to hand over by the frame. `sidewaysZone` is the sideways scroll zone under the pointer, asked only while
    /// the gesture's axis is undecided. False when the event was held back: a gesture that may begin, or movement
    /// still too small to say which way it goes.
    func event(deltaX dx: Float, deltaY dy: Float, isPrecise: Bool, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase,
               timestamp: TimeInterval?, sidewaysZone: () -> String?, controller: ZeroKitPageController?, viewportPt: CGSize) -> Bool {
        lastScrollTime = CACurrentMediaTime()
        // The event's hardware time (the display link's clock), never later than now.
        let eventTime = min(timestamp ?? lastScrollTime, lastScrollTime)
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
            if mayBegin { return false }
        }

        if isPrecise {
            if statelessPrecise {
                if !isStatelessScrollActive {
                    scrollAxisLock = .undecided
                    scrollAccumDX = 0
                    scrollAccumDY = 0
                    scrollSignedDX = 0
                    scrollSignedDY = 0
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
                let sideways = sidewaysZone()
                if scrollAccumDX + scrollAccumDY >= 4.0 || sideways == nil {
                    if let zoneID = sideways, scrollAccumDX > scrollAccumDY * 1.15 {
                        scrollAxisLock = .horizontal(zoneID: zoneID)
                    } else {
                        scrollAxisLock = .vertical
                    }
                    justLocked = true
                } else if !gestureEnded && !momentumEnded {
                    return false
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
                            controller?.handleHorizontalScroll(zoneID: zone, deltaX: 0, isPrecise: true, began: false, ended: true, isMomentum: false, cancelled: true, viewportPt: viewportPt)
                        }
                        horizontalScrollOpen = false
                        scrollAxisLock = .undecided
                    } else {
                        if abs(effDX) > 0.05 {
                            if horizontalScrollZone != zoneID || (!horizontalScrollOpen && horizontalScroll.isSettled) {
                                horizontalScroll.reset()
                            }
                            horizontalScrollZone = zoneID
                            horizontalScroll.add(Double(effDX), at: eventTime, arrival: lastScrollTime)
                        }
                        if gestureEnded {
                            horizontalScroll.end()
                        }
                    }
                } else {
                    if abs(effDX) > 0.05 && !cancelled {
                        controller?.handleHorizontalScroll(zoneID: zoneID, deltaX: effDX, isPrecise: true, began: false, ended: false, isMomentum: true, cancelled: false, viewportPt: viewportPt)
                    }
                    if momentumEnded || abs(effDX) < 0.05 {
                        controller?.handleHorizontalScroll(zoneID: zoneID, deltaX: 0, isPrecise: true, began: false, ended: true, isMomentum: true, cancelled: cancelled, viewportPt: viewportPt)
                    }
                    if momentumEnded {
                        scrollAxisLock = .undecided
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
                }
                // Lifted, momentum done, or cancelled: no more prediction, settle on what came in.
                // Momentum that follows a lift reopens the stream.
                if gestureEnded || momentumEnded || cancelled {
                    verticalScroll.end()
                }
                if momentumEnded || cancelled {
                    scrollAxisLock = .undecided
                }
            }
        } else {
            // A wheel notch: the controller eases toward it (`isPrecise: false`).
            controller?.handleVerticalScroll(deltaY: dy, isPrecise: false, began: false, ended: false, isMomentum: false,
                                             viewportPt: viewportPt)
        }
        return true
    }

    private func scheduleStatelessScrollEnd() {
        scrollStatelessEndWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isStatelessScrollActive else { return }
            self.whenStatelessTimesOut?()
        }
        scrollStatelessEndWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: item)
    }

    /// Ends a gesture that sends no phases. False when there was none.
    func finishStateless() -> Bool {
        scrollStatelessEndWorkItem?.cancel()
        scrollStatelessEndWorkItem = nil
        guard isStatelessScrollActive else { return false }
        isStatelessScrollActive = false
        switch scrollAxisLock {
        case .horizontal:
            horizontalScroll.end()
        case .vertical, .undecided:
            verticalScroll.end()
        }
        scrollAxisLock = .undecided
        return true
    }

    /// What one `drain` handed the controller.
    struct Handed {
        /// The vertical movement.
        var vertical = 0.0
        /// Something moved, either way.
        var moved = false
        /// A sideways swipe was told it ended.
        var sidewaysEnded = false
    }

    /// Hands the controller what has been scrolled as of `frameTime`, vertical and then sideways.
    func drain(frameTime: CFTimeInterval, controller: ZeroKitPageController?, viewportPt: CGSize) -> Handed {
        var handed = Handed()
        drainVerticalScroll(frameTime: frameTime, controller: controller, viewportPt: viewportPt, &handed)
        drainHorizontalScroll(frameTime: frameTime, controller: controller, viewportPt: viewportPt, &handed)
        return handed
    }

    /// Hands the controller this frame's share of the vertical trackpad scroll, then the scroll's
    /// end once all of it has been shown.
    private func drainVerticalScroll(frameTime: CFTimeInterval, controller: ZeroKitPageController?, viewportPt: CGSize, _ handed: inout Handed) {
        let wasSettled = verticalScroll.isSettled
        let delta = verticalScroll.step(frameTime: frameTime)
        if delta != 0 {
            let began = !verticalScrollOpen
            verticalScrollOpen = true
            controller?.handleVerticalScroll(deltaY: Float(delta), isPrecise: true, began: began, ended: false,
                                             isMomentum: verticalStreamIsMomentum, viewportPt: viewportPt)
            handed.moved = true
        }
        if verticalScroll.isSettled && verticalScrollOpen && (!wasSettled || delta == 0) {
            verticalScrollOpen = false
            controller?.handleVerticalScroll(deltaY: 0, isPrecise: true, began: false, ended: true,
                                             isMomentum: verticalStreamIsMomentum, viewportPt: viewportPt)
        }
        handed.vertical = delta
    }

    /// Hands the controller this frame's share of a sideways swipe, then its end once all of it
    /// has been shown.
    private func drainHorizontalScroll(frameTime: CFTimeInterval, controller: ZeroKitPageController?, viewportPt: CGSize, _ handed: inout Handed) {
        guard let zone = horizontalScrollZone else { return }
        let wasSettled = horizontalScroll.isSettled
        let delta = horizontalScroll.step(frameTime: frameTime)
        if delta != 0 {
            let began = !horizontalScrollOpen
            horizontalScrollOpen = true
            controller?.handleHorizontalScroll(zoneID: zone, deltaX: Float(delta), isPrecise: true, began: began,
                                               ended: false, isMomentum: false, cancelled: false, viewportPt: viewportPt)
            handed.moved = true
        }
        if horizontalScroll.isSettled && horizontalScrollOpen && (!wasSettled || delta == 0) {
            horizontalScrollOpen = false
            controller?.handleHorizontalScroll(zoneID: zone, deltaX: 0, isPrecise: true, began: false, ended: true,
                                               isMomentum: false, cancelled: false, viewportPt: viewportPt)
            handed.sidewaysEnded = true
        }
    }
}
#endif
