import SubstrateMotion

/// Hover washes that fade in and out, keyed by hit-region id. The web's small hovers are CSS
/// transitions on `background-color` and `color` (`.rail-item`: 120 ms, CSS `ease`).
struct HoverFades {
  /// CSS `ease`.
  static let cssEase = motionCubicBezier(0.25, 0.1, 0.25, 1)
  static let durationMs = 120.0

  private(set) var hoveredID: String?
  private var values: [String: MotionValue] = [:]

  /// 0 (rest) … 1 (hovered) for `id`.
  func progress(_ id: String) -> Float { Float(values[id]?.value ?? 0) }

  mutating func hover(_ id: String?) {
    guard id != hoveredID else { return }
    if let old = hoveredID { fade(old, to: 0) }
    if let id { fade(id, to: 1) }
    hoveredID = id
  }

  private mutating func fade(_ id: String, to target: Double) {
    var value = values[id] ?? MotionValue(0)
    value.animate(to: target, with: .tween(durationMs: Self.durationMs, ease: Self.cssEase))
    values[id] = value
  }

  /// Advances every fade; drops the ones that came to rest at 0. Returns whether any still moves.
  mutating func advance(dtMs: Double) -> Bool {
    var moving = false
    for id in Array(values.keys) {
      guard var value = values[id] else { continue }
      moving = value.advance(dtMs: dtMs) || moving
      values[id] = (!value.isAnimating && value.value == 0) ? nil : value
    }
    return moving
  }
}
