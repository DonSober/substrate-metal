import CoreGraphics
import ZeroKitMotion
import ZeroKitUI

/// What the kit has on the move: a value for each thing that eases, and a `PanelMotion` for each open menu. It asks for
/// frames only while one of them moves.
@MainActor final class KitMotion {
  enum Channel: UInt8, Hashable { case on, slide, focus, grow, own }

  private struct Key: Hashable {
    var id: String
    var channel: Channel
  }
  private struct Eased {
    var value: MotionValue
    var seen: Int
  }

  /// An open menu, or one that's closing.
  final class Panel {
    var motion: PanelMotion
    /// What it grew out of, and where it is.
    var origin = CGRect.zero
    var topLeft = CGPoint.zero
    /// A popover's, which has no rows to give it one.
    var size = CGSize.zero
    /// A menu's submenus that are open or closing, in the order they opened.
    var submenus: [String] = []
    fileprivate var seen = 0

    init(_ motion: PanelMotion) { self.motion = motion }
  }

  private struct Clock {
    var seconds: Double?
    var length: Double
    var plays = false
    var repeats: Bool
    var seen: Int
  }

  private let runtime: UIRuntime
  private var clocks: [String: Clock] = [:]
  private var eased: [Key: Eased] = [:]
  private var panels: [String: Panel] = [:]
  private var frame = 0
  private var wasMoving = false
  private var ticking: Cleanup?

  init(_ runtime: UIRuntime) { self.runtime = runtime }

  var reducesMotion: Bool { runtime.reducesMotion }

  /// Where a value is this frame on its way to `target`. Asked for the first time it's there already, or sets off
  /// from `start`.
  func eased(_ id: String, _ channel: Channel, to target: Double, _ preset: MotionPreset, from start: Double? = nil) -> Double {
    let key = Key(id: id, channel: channel)
    var entry = eased[key] ?? Eased(value: MotionValue(start ?? target), seen: frame)
    if entry.value.target != target {
      if runtime.reducesMotion {
        entry.value.snap(to: target)
      } else {
        entry.value.animate(to: target, with: preset.transition, holdsFirstFrame: false)
        wake()
      }
    }
    entry.seen = frame
    eased[key] = entry
    return entry.value.value
  }

  /// `seconds` is how long it has played. Nil: it's done.
  func progress(_ id: String, plays: Bool, over length: Double, repeats: Bool) -> Double {
    var clock = clocks[id] ?? Clock(length: length, repeats: repeats, seen: frame)
    if plays != clock.plays { clock.seconds = plays && !runtime.reducesMotion ? 0 : repeats || runtime.reducesMotion ? nil : clock.seconds }
    (clock.plays, clock.length, clock.repeats, clock.seen) = (plays, length, repeats, frame)
    clocks[id] = clock
    guard let seconds = clock.seconds else { return 1 }
    wake()
    return min(1, seconds / max(length, .ulpOfOne))
  }

  func replay(_ id: String) {
    guard !runtime.reducesMotion, clocks[id] != nil else { return }
    clocks[id]!.seconds = 0
    wake()
    runtime.onInvalidate()
  }

  /// Whether a value is anywhere but at rest at 0.
  func isShown(_ id: String, _ channel: Channel) -> Bool {
    eased[Key(id: id, channel: channel)].map { $0.value.isAnimating || $0.value.value != 0 } ?? false
  }

  /// The panel under an id. `make` makes it if there's none, for one that's open.
  func panel(_ id: String, _ make: (() -> PanelMotion)? = nil) -> Panel? {
    let panel = panels[id] ?? make.map { Panel($0()) }
    panel?.seen = frame
    panels[id] = panel
    return panel
  }

  func update(_ panel: Panel, open: Bool, rows: [PanelRow], highlighted: String?, layout: @autoclosure () -> PanelLayout) {
    let before = (panel.motion.isOpen, panel.motion.highlighted, panel.motion.layout)
    panel.motion.update(open: open, items: rows, highlighted: highlighted, layout: layout(), reduceMotion: runtime.reducesMotion)
    if before != (panel.motion.isOpen, panel.motion.highlighted, panel.motion.layout) { wake() }
  }

  /// Forgets what the frame didn't read.
  func sweep() {
    if eased.contains(where: { $0.value.seen != frame }) { eased = eased.filter { $0.value.seen == frame } }
    if clocks.contains(where: { $0.value.seen != frame }) { clocks = clocks.filter { $0.value.seen == frame } }
    if panels.contains(where: { $0.value.seen != frame }) { panels = panels.filter { $0.value.seen == frame } }
    frame += 1
  }

  private func wake() {
    guard ticking == nil else { return }
    wasMoving = true
    ticking = runtime.onFrame { [weak self] seconds in self?.advance(by: seconds) ?? false }
  }

  /// Goes on for one frame after the last thing stops, so where it stopped is drawn.
  private func advance(by seconds: Double) -> Bool {
    let ms = seconds * 1000
    var isMoving = false
    for key in Array(eased.keys) where eased[key]!.value.isAnimating { isMoving = eased[key]!.value.advance(dtMs: ms) || isMoving }
    for (id, clock) in clocks {
      guard let before = clock.seconds else { continue }
      let now = before + seconds
      clocks[id]!.seconds = now < clock.length ? now : clock.repeats && clock.plays ? now.truncatingRemainder(dividingBy: clock.length) : nil
      isMoving = true
    }
    for panel in panels.values { isMoving = panel.motion.advance(dtMs: ms) || isMoving }
    let goesOn = isMoving || wasMoving
    wasMoving = isMoving
    if !goesOn { ticking = nil }
    return goesOn
  }
}
