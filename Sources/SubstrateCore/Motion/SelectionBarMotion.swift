import CoreGraphics
import SubstrateMotion

/// The selection bar coming and going (`selection-bar.tsx`): it rises in from a little low and
/// small and transparent on a spring with no overshoot, and leaves quicker than it came. With
/// reduced motion it only fades. It stays docked (and keeps its last count) until it has gone.
///
/// As the web runs: opening, it snaps to the away pose and springs to rest, but Motion resolves
/// the spring's start from the element as it stands before the snap lands. So the very first time
/// the bar just appears (nothing has moved it from rest yet), and after it has left once it rises
/// in from where the exit left it. Measured in Chrome; the values start at rest for that reason.
struct SelectionBarMotion {
  /// `{ type: "spring", visualDuration: 0.25, bounce: 0 }`.
  static let enter = MotionTransition.springDuration(visual: 0.25, bounce: 0)
  /// `{ duration: 0.15, ease: "easeIn" }`.
  static let exit = MotionTransition.tween(durationMs: 150, ease: motionCubicBezier(0.42, 0, 1, 1))
  /// `{ duration: 0.15, ease: "easeOut" }`, with reduced motion.
  static let fade = MotionTransition.tween(durationMs: 150, ease: motionCubicBezier(0, 0, 0.58, 1))
  /// Where it comes from and goes to: `{ opacity: 0, y: 12, scale: 0.96 }`.
  static let awayY = 12.0
  static let awayScale = 0.96

  /// Shown, or still leaving.
  private(set) var isDocked = false
  /// The count it shows; held while it leaves rather than dropping to 0.
  private(set) var count = 0
  private var isLeaving = false
  private var opacityValue = MotionValue(1)
  private var yValue = MotionValue(0)
  private var scaleValue = MotionValue(1)

  var opacity: Float { Float(opacityValue.value) }
  var offsetY: CGFloat { CGFloat(yValue.value) }
  var scale: CGFloat { CGFloat(scaleValue.value) }

  mutating func update(count selected: Int, reduceMotion: Bool) {
    if selected > 0 {
      count = selected
      guard !isDocked || isLeaving else { return }
      isDocked = true
      isLeaving = false
      let transition = reduceMotion ? Self.fade : Self.enter
      opacityValue.animate(to: 1, with: transition, holdsFirstFrame: false)
      yValue.animate(to: 0, with: transition, holdsFirstFrame: false)
      scaleValue.animate(to: 1, with: transition, holdsFirstFrame: false)
    } else if isDocked && !isLeaving {
      isLeaving = true
      if reduceMotion {
        opacityValue.animate(to: 0, with: Self.fade, holdsFirstFrame: false)
      } else {
        opacityValue.animate(to: 0, with: Self.exit, holdsFirstFrame: false)
        yValue.animate(to: Self.awayY, with: Self.exit, holdsFirstFrame: false)
        scaleValue.animate(to: Self.awayScale, with: Self.exit, holdsFirstFrame: false)
      }
    }
  }

  /// Returns whether anything still moves.
  mutating func advance(dtMs: Double) -> Bool {
    var moving = opacityValue.advance(dtMs: dtMs)
    moving = yValue.advance(dtMs: dtMs) || moving
    moving = scaleValue.advance(dtMs: dtMs) || moving
    if isLeaving && !moving {
      isLeaving = false
      isDocked = false
    }
    return moving
  }
}
