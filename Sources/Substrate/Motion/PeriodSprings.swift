import CoreGraphics
import SubstrateMotion

/// The period bar's widths, each on its own reshape spring (`spring-width.ts`). A change of
/// period sets new targets; the springs keep their speed, so a second change mid-flight carries on
/// from where the first left off.
struct PeriodSprings {
  /// The widths the bar settles at for one period.
  struct Values: Equatable {
    var group: Float
    var tray: Float
    var first: Float
    var to: Float
    var last: Float

    /// Web metrics: a pill is its text plus 11 pt either side; the tray holds 3 pt inside its edge;
    /// "to" has 6 pt either side; the trigger group is the trigger pill, 28 pt for the chevron, and 3 pt
    /// either side.
    static func compute(labels: PeriodLabels, kind: PeriodKind, measure: (String) -> CGFloat) -> Values {
      let pillPad: CGFloat = 22
      let trayPad: CGFloat = 3
      let triggerPill = measure(labels.trigger) + pillPad
      let group = triggerPill + trayPad + Layout.chevronArea + trayPad
      switch kind {
      case .week:
        let first = measure(labels.pills[0]) + pillPad
        let last = measure(labels.pills[1]) + pillPad
        let to = measure("to") + 12
        let tray = trayPad + first + to + last + trayPad
        return Values(group: Float(group), tray: Float(tray), first: Float(first), to: Float(to), last: Float(last))
      case .month:
        let last = measure(labels.pills[0]) + pillPad
        let tray = trayPad + last + trayPad
        return Values(group: Float(group), tray: Float(tray), first: 0, to: 0, last: Float(last))
      }
    }
  }

  private(set) var group = MotionValue(0)
  private(set) var tray = MotionValue(0)
  private(set) var first = MotionValue(0)
  private(set) var to = MotionValue(0)
  private(set) var last = MotionValue(0)

  var current: Values {
    Values(group: Float(group.value), tray: Float(tray.value), first: Float(first.value), to: Float(to.value), last: Float(last.value))
  }

  /// Puts every value at `values`, with no motion. Used for the first frame.
  mutating func snap(to values: Values) {
    group.snap(to: Double(values.group))
    tray.snap(to: Double(values.tray))
    first.snap(to: Double(values.first))
    to.snap(to: Double(values.to))
    last.snap(to: Double(values.last))
  }

  /// Starts every width toward its new target on the reshape spring (305 / 35 / 1). Each carries its
  /// current velocity into the move, as Motion does.
  mutating func retarget(to values: Values) {
    group.animate(to: Double(values.group), with: MotionPresets.reshape)
    tray.animate(to: Double(values.tray), with: MotionPresets.reshape)
    first.animate(to: Double(values.first), with: MotionPresets.reshape)
    to.animate(to: Double(values.to), with: MotionPresets.reshape)
    last.animate(to: Double(values.last), with: MotionPresets.reshape)
  }

  /// Steps every value by `dt` seconds. Returns `true` while any of them is still moving.
  mutating func step(dt: Float) -> Bool {
    let ms = Double(dt) * 1000
    var moving = false
    moving = group.advance(dtMs: ms) || moving
    moving = tray.advance(dtMs: ms) || moving
    moving = first.advance(dtMs: ms) || moving
    moving = to.advance(dtMs: ms) || moving
    moving = last.advance(dtMs: ms) || moving
    return moving
  }
}
