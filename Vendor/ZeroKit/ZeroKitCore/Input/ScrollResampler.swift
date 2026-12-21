import Foundation

/// Turns a stream of trackpad deltas into one position per display frame, sampled at evenly spaced
/// times, so every frame moves by what the finger (or the system's momentum) moved over one frame.
///
/// Trackpad events come on the input device's clock, not the display's: applied as they arrive,
/// one frame gets two events' worth of movement and the next none, which reads as judder however
/// high the frame rate. Each delta is kept on a timeline at its event's hardware time (the same
/// clock as `CACurrentMediaTime` and the display link), and each frame takes the position at the
/// frame's vsync time less `latency`, interpolated between the events either side of that time.
/// When the newest event is older than that, the position is extrapolated along the last two
/// events, never more than `maxPrediction` or one event interval ahead, and never once the
/// stream has ended. This is the input resampling Android and Chrome use. Their fixed 5 ms look-back
/// assumes events arrive almost at once; here it is measured: the events' delivery delay (arrival
/// against hardware time, the recent worst) plus half an event interval, so the newest event is
/// never more than the prediction allows behind the sample time, and the delay stays as short as
/// the machine allows (about 6 ms on a 120 Hz trackpad).
///
/// Nothing is simulated. Once the stream ends and its last event is behind the sample time, the
/// position is the sum of every delta received; the one exception is a prediction that ran ahead
/// of a finger stopping dead (at most one event's worth), which stays where it is rather than
/// stepping back. Predictions come only from two real events, never from the point a stream's
/// first event is taken to start from.
public struct ScrollResampler: Sendable {
    /// The shortest and longest the look-back gets.
    static let minLatency = 0.003
    static let maxLatency = 0.020
    /// Delivery delays longer than this are a stall, not the machine's pace.
    static let maxLateness = 1.0 / 60
    /// The most a position is extrapolated past the newest event.
    public static let maxPrediction = 0.008
    /// Event gaps longer than this are a pause, not the device's pace.
    static let maxInterval = 1.0 / 50
    static let minInterval = 1.0 / 240

    /// Cumulative movement at the hardware times of its events, oldest first.
    private var timeline: [(t: Double, y: Double, real: Bool)] = []
    /// Every delta received, summed.
    public private(set) var received = 0.0
    /// The position handed out at the last sample.
    public private(set) var sampled = 0.0
    /// The device's event interval, smoothed.
    public private(set) var interval = 1.0 / 120
    /// How late events reach us after they happen: the recent worst, easing down.
    public private(set) var lateness = 0.002
    /// How far behind the frame's vsync time positions are sampled.
    public var latency: Double {
        min(max(lateness + interval / 2 + 0.0005, Self.minLatency), Self.maxLatency)
    }
    /// The stream has ended (finger lifted with no momentum, momentum ended, or cancelled).
    private var ended = true
    /// The sign of the newest event's delta: a sample never steps against it.
    private var direction = 0.0

    public init() {}

    /// A trackpad delta in points at the event's hardware time `t`, received at `arrival` (same
    /// clock; defaults to `t`).
    public mutating func add(_ dy: Double, at t: Double, arrival: Double? = nil) {
        ended = false
        let late = min(max(0, (arrival ?? t) - t), Self.maxLateness)
        lateness = max(late, lateness * 0.995)
        if let last = timeline.last {
            let gap = t - last.t
            if gap > 0, gap <= Self.maxInterval {
                interval += (min(max(gap, Self.minInterval), Self.maxInterval) - interval) * 0.25
            }
            if gap > 2 * interval {
                // After a pause the movement starts one interval before this event, not at the last one.
                timeline.append((max(last.t, t - interval), received, false))
            }
        } else {
            // The first event's movement happened over the interval before it.
            timeline.append((t - interval, received, false))
        }
        received += dy
        if dy != 0 { direction = dy > 0 ? 1 : -1 }
        timeline.append((max(t, timeline.last!.t), received, true))
    }

    /// No more deltas are coming: the next samples settle exactly on everything received.
    public mutating func end() {
        ended = true
    }

    /// Whether every delta has been shown and the stream has ended.
    public var isSettled: Bool { ended && sampled == received }

    /// The movement to apply for the frame whose vsync is at `frameTime` (the display link's
    /// `timestamp`; same clock as the events).
    public mutating func step(frameTime: Double) -> Double {
        let sampleTime = frameTime - latency
        var position = self.position(at: sampleTime)
        if ended, let last = timeline.last, sampleTime >= last.t {
            // Everything has been shown: land on it, then forget the timeline. A prediction that
            // went past it stays (stepping back reads as a bounce), and the sum follows it.
            if direction != 0, (sampled - received) * direction > 0 {
                received = sampled
            }
            position = received
            timeline.removeAll()
        } else if direction != 0, (position - sampled) * direction < 0 {
            // A prediction ran ahead of the finger: hold until it catches up rather than step back.
            position = sampled
        }
        // Keep the newest point at or before the sample time, and at least two to extrapolate from.
        if let keep = timeline.lastIndex(where: { $0.t <= sampleTime }), keep > 0 {
            timeline.removeFirst(min(keep, timeline.count - 2))
        }
        let delta = position - sampled
        sampled = position
        return delta
    }

    /// Drops whatever hasn't been shown (a programmatic scroll took over).
    public mutating func reset() {
        received = sampled
        timeline.removeAll()
        ended = true
        direction = 0
    }

    func position(at t: Double) -> Double {
        guard let last = timeline.last, let first = timeline.first else { return received }
        if t <= first.t { return first.y }
        if t >= last.t {
            guard !ended, timeline.count >= 2, last.real, timeline[timeline.count - 2].real else { return last.y }
            let before = timeline[timeline.count - 2]
            let span = last.t - before.t
            guard span > 0 else { return last.y }
            let ahead = min(t - last.t, Self.maxPrediction, interval)
            return last.y + (last.y - before.y) / span * ahead
        }
        let i = timeline.firstIndex(where: { $0.t >= t })!
        let a = timeline[i - 1], b = timeline[i]
        let span = b.t - a.t
        return span > 0 ? a.y + (b.y - a.y) * (t - a.t) / span : b.y
    }
}
