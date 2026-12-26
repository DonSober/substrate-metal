import CoreGraphics

/// The panel's scroll: where it is, and the room held open under it when its content gets shorter.
struct PanelScroll {
  /// Trackpad 1:1, wheel eased, programmatic on a spring; drawn at whole device pixels (`ScrollPosition`).
  private var position = ScrollPosition()
  /// `scroll-floor.tsx`: when the content gets shorter the view stays where it is rather than
  /// jumping up; scrolling back up gives the room up, and it never comes back.
  private var heldMax: CGFloat = 0

  /// Elastic edges on the panel (`ScrollPosition.bounces`). On by default; the web sets
  /// `overscroll-behavior: none`.
  var bounces: Bool {
    get { position.bounces }
    set { position.bounces = newValue }
  }

  /// Extra friction on the system's momentum, per second (`MomentumFriction`): a flick coasts
  /// about a third less far than macOS alone would carry it.
  var momentumFriction = 1.5

  var isMoving: Bool { position.isMoving }

  /// Moves it by itself for `dtMs`. Returns whether it moved.
  mutating func step(dtMs: Double) -> Bool { position.step(dtMs: dtMs) }

  /// A wheel notch, which eases in over the next frames.
  mutating func wheel(_ dy: CGFloat) { position.wheel(Double(dy)) }

  /// A trackpad delta, from the finger or from its momentum, which moves it at once.
  mutating func gesture(_ dy: CGFloat, momentum: Bool) { position.gesture(Double(dy), phase: momentum ? .momentum : .finger) }

  /// The trackpad gesture ended: past an edge, it springs back.
  mutating func release() { position.release() }

  /// Goes to `y`, on a spring when `animated` (a gesture interrupts it).
  mutating func scroll(to y: CGFloat, animated: Bool) { position.scroll(to: Double(y), animated: animated) }

  /// Gives the position its range, which is the content's or what's held if that's more, and the length its rubber band
  /// stretches against.
  mutating func bound(contentMax: CGFloat, panelHeight: CGFloat) {
    position.dimension = Double(panelHeight)
    position.clamp(to: 0...Double(max(contentMax, heldMax)))
  }

  /// Keeps the offset inside what the content allows. Returns the offset to draw at, rounded to device pixels so text
  /// (which snaps to pixels) and boxes move together.
  mutating func settle(contentMax: CGFloat, panelHeight: CGFloat, scale: CGFloat) -> CGFloat {
    bound(contentMax: contentMax, panelHeight: panelHeight)
    // Where it rests, not where an overscroll has it: stretching past the bottom isn't the
    // content getting shorter.
    let value = CGFloat(position.resting)
    heldMax = value > contentMax ? value : 0
    return CGFloat(position.presented(scale: Double(scale)))
  }

  /// Holds the position against content that just got shorter.
  mutating func hold() { heldMax = max(heldMax, CGFloat(position.resting)) }
}
