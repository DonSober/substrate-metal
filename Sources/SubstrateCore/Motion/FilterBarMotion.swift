import CoreGraphics
import SubstrateMotion
import ZeroKitCore

/// The filter button turning into a row of chips and back (`.filter-chips`): the bar's width
/// springs, chips fade in at their place and out of it, and the rest slide along to close the gap.
struct FilterBarMotion {
  typealias T = AppTokens.FilterChip
  static let addWidth: CGFloat = 26
  static let inset = PeriodBarMetrics.inset

  struct Chip {
    let status: Doc.Status
    var width: CGFloat
    fileprivate var x: MotionValue
    fileprivate var fade: MotionValue
    var isLeaving = false
    var offsetX: CGFloat { CGFloat(x.value) }
    var opacity: Float { Float(fade.value) }
  }

  private(set) var chips: [Chip] = []
  private(set) var statuses: [Doc.Status] = []
  private var widthValue = MotionValue(Double(PageLayout.filterButtonWidth))
  /// 0 the button, 1 the chips.
  private var turn = MotionValue(0)
  private var add = MotionValue(0)

  var width: CGFloat { CGFloat(widthValue.value) }
  var chipsShown: Float { Float(turn.value) }
  var addShown: Float { Float(add.value) }

  static func chipWidth(_ status: Doc.Status, _ measurer: TextMeasuring) -> CGFloat {
    snapWidth(AppTokens.Text.chip.value.width(status.filterLabel, measurer)) + 2 * T.padding.cg + T.remove.cg + 2 * T.labelInset.cg
  }

  /// Points the bar at the filters on. `still`: jump there (reduced motion, a tuned token).
  mutating func update(_ next: [Doc.Status], measurer: TextMeasuring, still: Bool) {
    guard next != statuses || still else { return }
    statuses = next
    let move = still ? MotionTransition.instant : AppMotion.filterReshape.transition
    let fade = still ? MotionTransition.instant : AppMotion.filterFade.transition
    var x = Self.inset + T.clear.cg + 1
    for status in next {
      let width = Self.chipWidth(status, measurer)
      if let i = chips.firstIndex(where: { $0.status == status }) {
        chips[i].width = width
        chips[i].isLeaving = false
        chips[i].x.animate(to: Double(x), with: move, holdsFirstFrame: false)
        chips[i].fade.animate(to: 1, with: fade, holdsFirstFrame: false)
      } else {
        var chip = Chip(status: status, width: width, x: MotionValue(Double(x)), fade: MotionValue(0))
        chip.fade.animate(to: 1, with: fade, holdsFirstFrame: false)
        chips.append(chip)
      }
      x += width + T.gap.cg
    }
    for i in chips.indices where !next.contains(chips[i].status) {
      chips[i].isLeaving = true
      chips[i].fade.animate(to: 0, with: fade, holdsFirstFrame: false)
    }
    if still { chips.removeAll(where: \.isLeaving) }
    let hasAdd = next.count < Doc.Status.filterable.count
    let target = next.isEmpty ? PageLayout.filterButtonWidth
      : x - T.gap.cg + (hasAdd ? Self.addWidth : 0) + Self.inset
    widthValue.animate(to: Double(target), with: move, holdsFirstFrame: false)
    turn.animate(to: next.isEmpty ? 0 : 1, with: fade, holdsFirstFrame: false)
    add.animate(to: !next.isEmpty && hasAdd ? 1 : 0, with: fade, holdsFirstFrame: false)
  }

  /// Returns whether anything still moves.
  mutating func advance(dtMs: Double) -> Bool {
    var moving = widthValue.advance(dtMs: dtMs)
    moving = turn.advance(dtMs: dtMs) || moving
    moving = add.advance(dtMs: dtMs) || moving
    for i in chips.indices {
      moving = chips[i].x.advance(dtMs: dtMs) || moving
      moving = chips[i].fade.advance(dtMs: dtMs) || moving
    }
    chips.removeAll { $0.isLeaving && !$0.fade.isAnimating }
    return moving
  }
}
