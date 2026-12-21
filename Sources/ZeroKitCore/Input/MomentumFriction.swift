import Foundation

/// Extra friction on the system's scroll momentum, so a flick coasts less far and stops sooner.
///
/// macOS sends momentum as a stream of deltas whose speed falls off roughly as `e^(−t/τ)`. Scaling
/// each delta by `e^(−k·t)`, `t` from when the momentum began, gives `e^(−t(1/τ + k))`: the same
/// curve with more friction. It starts at full speed, so there is no jolt where the finger lifts,
/// and the glide shrinks by `1 / (1 + k·τ)` (with τ around 0.3 s, `k = 1.5` takes a bit over 30%
/// off). The system still decides how fast the flick was. Once the damped deltas fall below a
/// visible amount the rest of the stream is dropped, so frames stop when the movement does.
public struct MomentumFriction: Sendable {
    /// Extra friction per second (0 leaves the system's momentum as it is).
    public var friction: Double
    /// Damped movement below this, in points, after the first few frames, ends the momentum.
    public static let stopBelow = 0.05
    private var start: Double?
    /// The damped stream has run out: drop the rest of this momentum.
    public private(set) var isSpent = false

    public init(friction: Double = 0) {
        self.friction = max(0, friction)
    }

    /// Momentum began at `t` (the event's hardware time).
    public mutating func begin(at t: Double) {
        start = t
        isSpent = false
    }

    /// A finger is down again: whatever momentum there was is over.
    public mutating func reset() {
        start = nil
        isSpent = false
    }

    /// The movement to apply for a momentum delta `dy` at `t`, or nil once the stream is spent.
    public mutating func damp(_ dy: Double, at t: Double) -> Double? {
        guard !isSpent else { return nil }
        guard friction > 0 else { return dy }
        if start == nil { start = t }
        let elapsed = max(0, t - start!)
        let damped = dy * exp(-friction * elapsed)
        if elapsed > 0.05, abs(damped) < Self.stopBelow {
            isSpent = true
            return nil
        }
        return damped
    }
}
