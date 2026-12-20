import CoreGraphics
import ZeroKitCore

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

  private(set) var group = WebSpring.reshape(at: 0)
  private(set) var tray = WebSpring.reshape(at: 0)
  private(set) var first = WebSpring.reshape(at: 0)
  private(set) var to = WebSpring.reshape(at: 0)
  private(set) var last = WebSpring.reshape(at: 0)

  var current: Values {
    Values(group: group.position, tray: tray.position, first: first.position, to: to.position, last: last.position)
  }

  /// Puts every spring at `values`, with no motion. Used for the first frame.
  mutating func snap(to values: Values) {
    group = WebSpring.reshape(at: values.group)
    tray = WebSpring.reshape(at: values.tray)
    first = WebSpring.reshape(at: values.first)
    to = WebSpring.reshape(at: values.to)
    last = WebSpring.reshape(at: values.last)
  }

  /// Sets new targets; the springs carry their velocity into the move.
  mutating func retarget(to values: Values) {
    group.target = values.group
    tray.target = values.tray
    first.target = values.first
    to.target = values.to
    last.target = values.last
  }

  /// Steps every spring by `dt`. Returns `true` while any of them is still moving.
  mutating func step(dt: Float) -> Bool {
    var moving = false
    moving = group.step(dt: dt) || moving
    moving = tray.step(dt: dt) || moving
    moving = first.step(dt: dt) || moving
    moving = to.step(dt: dt) || moving
    moving = last.step(dt: dt) || moving
    return moving
  }
}
