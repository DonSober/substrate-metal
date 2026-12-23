import CoreGraphics
import SubstrateMotion

/// The period select's motion (`playground/glass-select.tsx`).
///
/// The units keep their order and each keeps its row for good. Closed, the shell is the 32 pt
/// trigger around the selected row. Open, it holds the whole list in place and grows around that
/// row: the selected row stays on its pixel while the rows before it are uncovered above and the
/// rows after it below. The shell's top moves up as its height grows, and the row strip inside
/// counter-shifts so the anchored row never moves.
///
/// One pill: closed, it fits the label; open, it stretches across the row and follows the
/// highlight (pointer or arrow keys). One icon: a caret closed, a check open, in the selected
/// row's trailing slot. Picking another row hands the anchor to it; the old row fades and drifts
/// on the shell's own collapse spring and is clipped away as the shell runs out of room.
///
/// A pill shorter or taller than the bar's inset leaves is centred down the closed shell, `lead` past the
/// inset; the open shell starts that much lower, so the row still stays on its pixel.
///
/// Positions are in points: the shell's from the trigger's resting top, everything else from the
/// shell's top. `widen` runs 0 (closed) to 1 (open) and carries the shell's width, the pill's
/// width and the icon's x together, as one spring moves them all on the web.
struct PeriodSelectMotion {
  typealias M = PeriodSelectMetrics

  static var morph: MotionTransition { AppMotion.selectMorph.transition }
  static var follow: MotionTransition { AppMotion.selectFollow.transition }
  private static var lead: Double { Double(PeriodBarMetrics.pillLead) }

  private(set) var isOpen = false
  private(set) var selected: Int
  private(set) var highlighted: Int
  let count: Int

  private var shellY = MotionValue(0)
  private var shellHeight = MotionValue(Double(PeriodBarMetrics.height))
  private var widenValue = MotionValue(0)
  private var stripY: MotionValue
  private var pillY = MotionValue(lead)
  private var iconY = MotionValue(lead)
  /// 0 the caret, 1 the check.
  private var iconMorph = MotionValue(0)
  private var rowOpacity: [MotionValue]
  private var rowDrift: [MotionValue]
  /// 0 the resting label ink, 1 the highlighted row's.
  private var rowInk: [MotionValue]

  init(selected: Int, count: Int) {
    self.selected = selected
    highlighted = selected
    self.count = count
    stripY = MotionValue(Self.lead - Double(M.rowStep) * Double(selected))
    rowOpacity = (0..<count).map { MotionValue($0 == selected ? 1 : 0) }
    rowDrift = (0..<count).map { _ in MotionValue(0) }
    rowInk = (0..<count).map { _ in MotionValue(0) }
  }

  var shellOffsetY: CGFloat { CGFloat(shellY.value) }
  var shellHeightPt: CGFloat { CGFloat(shellHeight.value) }
  var widen: CGFloat { CGFloat(widenValue.value) }
  var stripOffsetY: CGFloat { CGFloat(stripY.value) }
  var pillOffsetY: CGFloat { CGFloat(pillY.value) }
  var iconOffsetY: CGFloat { CGFloat(iconY.value) }
  var iconProgress: CGFloat { CGFloat(iconMorph.value) }
  func opacity(_ row: Int) -> Float { Float(rowOpacity[row].value) }
  func drift(_ row: Int) -> CGFloat { CGFloat(rowDrift[row].value) }
  func ink(_ row: Int) -> Float { Float(rowInk[row].value) }

  /// Neither open nor on its way: the select is just the bar's trigger.
  var isAtRest: Bool {
    !isOpen && !shellY.isAnimating && !shellHeight.isAnimating && !widenValue.isAnimating && !stripY.isAnimating
      && !pillY.isAnimating && !iconY.isAnimating && !iconMorph.isAnimating
  }

  /// Points the select at the state. `shift` moves the open shell down from where it would grow
  /// to (positive: down), for when the room above the trigger can't hold the rows before it.
  mutating func update(open: Bool, selected newSelected: Int, highlighted newHighlighted: Int, shift: CGFloat,
                       reduceMotion: Bool) {
    let toggled = open != isOpen
    let closingFromOpen = isOpen && !open
    let selectedChanged = newSelected != selected
    let highlightChanged = newHighlighted != highlighted
    guard toggled || selectedChanged || highlightChanged else { return }
    isOpen = open
    selected = newSelected
    highlighted = newHighlighted
    let step = Double(M.rowStep), lead = Self.lead
    let still = MotionTransition.instant

    // The shell's window and the row strip.
    if toggled || selectedChanged {
      let shape = reduceMotion ? still : Self.morph
      shellY.animate(to: open ? lead - step * Double(selected) + Double(shift) : 0, with: shape, holdsFirstFrame: false)
      shellHeight.animate(to: Double(open ? M.openHeight(count) : PeriodBarMetrics.height), with: shape,
                          holdsFirstFrame: false)
      widenValue.animate(to: open ? 1 : 0, with: shape, holdsFirstFrame: false)
      // A closed-to-closed change of unit snaps the strip; its new row is the one the shell frames.
      let glide = open || closingFromOpen
      stripY.animate(to: open ? 0 : lead - step * Double(selected), with: glide ? shape : still, holdsFirstFrame: false)
      iconY.animate(to: open ? step * Double(selected) : lead, with: shape, holdsFirstFrame: false)
      if toggled {
        iconMorph.animate(to: open ? 1 : 0, spec: reduceMotion ? .instant : AppMotion.selectIcon.spec,
                          holdsFirstFrame: false)
        playRows(open: open, reduceMotion: reduceMotion)
      } else {
        // Closed, the unit changed (a shortcut key): the new trigger row wakes, the old one leaves.
        for row in 0..<count where row != selected {
          rowOpacity[row].animate(to: 0, with: shape, holdsFirstFrame: false)
        }
      }
      if selectedChanged {
        rowOpacity[selected].animate(to: 1, with: shape, holdsFirstFrame: false)
        rowDrift[selected].animate(to: 0, with: shape, holdsFirstFrame: false)
      }
    }

    // The pill glides with the shell when it opens or closes, and follows the highlight quicker.
    let pillTransition = reduceMotion ? still : toggled ? Self.morph : Self.follow
    pillY.animate(to: open ? step * Double(highlighted) : lead, with: pillTransition, holdsFirstFrame: false)
    let inkSpec = reduceMotion ? MotionSpec.instant : AppMotion.selectInk.spec
    for row in 0..<count {
      rowInk[row].animate(to: open && row == highlighted ? 1 : 0, spec: inkSpec, holdsFirstFrame: false)
    }
  }

  /// The rows' metrics changed (a tuned token): puts everything where it now rests, without motion.
  mutating func relayout(shift: CGFloat) {
    let step = Double(M.rowStep), row = step * Double(selected), lead = Self.lead
    shellY.snap(to: isOpen ? lead - row + Double(shift) : 0)
    shellHeight.snap(to: Double(isOpen ? M.openHeight(count) : PeriodBarMetrics.height))
    stripY.snap(to: isOpen ? 0 : lead - row)
    iconY.snap(to: isOpen ? row : lead)
    pillY.snap(to: isOpen ? step * Double(highlighted) : lead)
  }

  /// Opening, the rows fade in after the trigger in order of distance, rising out of it from above
  /// and dropping out of it below. Closing, they fade and drift back on the collapse spring, so the
  /// fade and the shrinking window share one clock.
  private mutating func playRows(open: Bool, reduceMotion: Bool) {
    for row in 0..<count where row != selected {
      let distance = Double(abs(row - selected))
      let drift = Double(row < selected ? M.rowDrift : -M.rowDrift)
      if open {
        rowOpacity[row].snap(to: 0)
        if reduceMotion {
          rowOpacity[row].animate(to: 1, spec: .tween(120, .easeOut), holdsFirstFrame: false)
          rowDrift[row].snap(to: 0)
        } else {
          let spec = AppMotion.selectRowIn.spec.delayed(by: AppTokens.PeriodSelect.delay.value
                                                                + distance * AppTokens.PeriodSelect.stagger.value)
          rowOpacity[row].animate(to: 1, spec: spec, holdsFirstFrame: false)
          rowDrift[row].snap(to: drift)
          rowDrift[row].animate(to: 0, spec: spec, holdsFirstFrame: false)
        }
      } else if reduceMotion {
        rowOpacity[row].snap(to: 0)
      } else {
        rowOpacity[row].animate(to: 0, with: Self.morph, holdsFirstFrame: false)
        rowDrift[row].animate(to: drift, with: Self.morph, holdsFirstFrame: false)
      }
    }
  }

  /// Returns whether anything still moves.
  mutating func advance(dtMs: Double) -> Bool {
    var moving = shellY.advance(dtMs: dtMs)
    moving = shellHeight.advance(dtMs: dtMs) || moving
    moving = widenValue.advance(dtMs: dtMs) || moving
    moving = stripY.advance(dtMs: dtMs) || moving
    moving = pillY.advance(dtMs: dtMs) || moving
    moving = iconY.advance(dtMs: dtMs) || moving
    moving = iconMorph.advance(dtMs: dtMs) || moving
    for row in 0..<count {
      moving = rowOpacity[row].advance(dtMs: dtMs) || moving
      moving = rowDrift[row].advance(dtMs: dtMs) || moving
      moving = rowInk[row].advance(dtMs: dtMs) || moving
    }
    return moving
  }
}
