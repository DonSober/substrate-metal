import SubstrateMotion

/// Values that fade between 0 and 1 toward a target, keyed by id: CSS transitions on a state
/// attribute (a row's stripe, a checkbox's opacity and its checked fill). Ids at rest at 0 are
/// dropped, so a key missing reads as 0.
public struct Fades {
  /// Read at each fade, so one that's been tuned is the next one played.
  private let transition: () -> MotionTransition
  private var values: [String: MotionValue] = [:]
  /// Each id's target, so asking again for the target it already heads to changes nothing.
  private var targets: [String: Bool] = [:]

  public init(_ transition: @escaping @autoclosure () -> MotionTransition) {
    self.transition = transition
  }

  public func progress(_ id: String) -> Float { Float(values[id]?.value ?? 0) }

  /// Fades `id` toward `on` (1) or off (0); with reduced motion it jumps.
  public mutating func set(_ id: String, on: Bool, reduceMotion: Bool) {
    let target: Double = on ? 1 : 0
    guard values[id] != nil || on, targets[id] != on else { return }
    targets[id] = on
    var value = values[id] ?? MotionValue(0)
    if reduceMotion { value.snap(to: target) } else { value.animate(to: target, with: transition()) }
    values[id] = value
  }

  /// Fades off every id not in `keep`.
  public mutating func setOff(except keep: Set<String>, reduceMotion: Bool) {
    for id in Array(values.keys) where !keep.contains(id) { set(id, on: false, reduceMotion: reduceMotion) }
  }

  /// Returns whether anything still moves.
  public mutating func advance(dtMs: Double) -> Bool {
    var moving = false
    for id in Array(values.keys) {
      guard var value = values[id] else { continue }
      moving = value.advance(dtMs: dtMs) || moving
      let atRest = !value.isAnimating && value.value == 0
      values[id] = atRest ? nil : value
      if atRest { targets[id] = nil }
    }
    return moving
  }
}
