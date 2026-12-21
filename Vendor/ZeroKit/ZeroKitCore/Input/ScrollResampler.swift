import Foundation

/// Turns scroll input into one even movement per display frame, on whole device pixels.
///
/// - Trackpad (precise) deltas arrive on the input device's clock, not the display's, so a frame
///   can get two events' worth of movement or none. Each delta is kept with its hardware timestamp
///   on a timeline of positions, and every frame shows the position at a time one event interval
///   plus the events' delivery delay back, interpolated between the events either side, so
///   successive frames move by even amounts. The delivery delay is measured (hardware time against
///   arrival), so the look-back is as short as the machine allows. Momentum events go through the
///   same timeline.
/// - Wheel (line) deltas ease out over about 150 ms, adding up when the wheel spins.
/// - The position handed out is rounded to device pixels, the exact remainder kept, so text (which
///   snaps to pixels) and boxes move together, and no distance is ever lost.
public struct ScrollResampler: Sendable {
    /// Device pixels per point.
    public var scale: Double
    /// Time constant of a wheel notch's ease-out, in seconds (it's within a pixel after ~3.5 of these).
    public static let wheelTau = 0.04
    /// The longest an event interval is taken to be: slower input is a pause, not a pace.
    static let maxInterval = 1.0 / 50
    static let minInterval = 1.0 / 240
    /// The most delivery delay allowed for: later events catch up rather than delay every frame.
    static let maxLateness = 1.0 / 60

    /// Positions (cumulative precise movement) at the times their events happened, oldest first.
    private var timeline: [(t: Double, y: Double)] = []
    /// All precise movement received.
    private var received = 0.0
    /// Precise movement shown so far.
    private var shown = 0.0
    /// The input device's pace, smoothed.
    private var interval = 1.0 / 120
    /// How late events reach us after they happen: the recent worst, easing down.
    private var lateness = 0.002
    /// Wheel movement still to come, and shown so far.
    private var wheelLeft = 0.0
    private var wheelShown = 0.0
    /// What has been handed out, on whole device pixels.
    private var dispatched = 0.0

    public init(scale: Double = 2) {
        self.scale = max(1, scale)
    }

    /// A trackpad delta in points (positive scrolls content up), at the event's hardware time `t`,
    /// received at `arrival` (same clock; defaults to `t`).
    public mutating func addPrecise(_ dy: Double, at t: Double, arrival: Double? = nil) {
        let late = min(max(0, (arrival ?? t) - t), Self.maxLateness)
        lateness = max(late, lateness * 0.998)
        if let last = timeline.last {
            let gap = t - last.t
            if gap > 0, gap <= Self.maxInterval {
                interval += (min(max(gap, Self.minInterval), Self.maxInterval) - interval) * 0.25
            }
            if gap > 2 * interval {
                // After a pause the movement starts from here, spread over one interval, rather than
                // over the whole pause.
                timeline.append((max(last.t, t - interval), received))
            }
        } else {
            timeline.append((t - interval, received))
        }
        received += dy
        timeline.append((max(t, timeline.last!.t), received))
    }

    /// A mouse-wheel delta in points: eased in over the next frames.
    public mutating func addWheel(_ dy: Double) {
        wheelLeft += dy
    }

    /// The movement to apply for the frame at `now` (same clock as the events), `dt` after the last.
    /// Always a whole number of device pixels.
    public mutating func step(now: Double, dt: Double) -> Double {
        let sampleTime = now - interval - lateness
        shown = position(at: sampleTime)
        // Forget what's no longer needed: keep one point at or before the sample time.
        if let keep = timeline.lastIndex(where: { $0.t <= sampleTime }), keep > 0 {
            timeline.removeFirst(keep)
        }
        if wheelLeft != 0 {
            let move = abs(wheelLeft) * scale < 0.5 ? wheelLeft : wheelLeft * (1 - exp(-max(0, dt) / Self.wheelTau))
            wheelLeft -= move
            wheelShown += move
        }
        let target = ((shown + wheelShown) * scale).rounded() / scale
        let delta = target - dispatched
        dispatched = target
        return delta
    }

    /// Nothing more will move: every received delta has been shown (to the nearest device pixel).
    public var isSettled: Bool {
        wheelLeft == 0 && shown == received
    }

    /// Drops whatever hasn't been shown yet (for example when a scroll is cancelled programmatically).
    public mutating func reset() {
        received = shown
        timeline.removeAll()
        wheelLeft = 0
    }

    private func position(at t: Double) -> Double {
        guard let last = timeline.last else { return received }
        if t >= last.t { return last.y }
        guard let first = timeline.first, t > first.t else { return timeline.first?.y ?? received }
        let i = timeline.firstIndex(where: { $0.t >= t })!
        let a = timeline[i - 1], b = timeline[i]
        let span = b.t - a.t
        return span > 0 ? a.y + (b.y - a.y) * (t - a.t) / span : b.y
    }
}
