import CoreGraphics
import SubstrateMotion

/// Everything on the page that moves, each value on the transition `docs/GAME-PLAN.md` names.
/// A change sets new targets; values keep their speed, so a second change mid-flight carries on
/// from where the first left off, as Motion does.
struct PageMotion {
  /// Period bar widths on the reshape spring (305 / 35 / 1, `spring-width.ts`).
  private var widths: [PeriodBarWidths.Part: MotionValue]
  /// 0 → 1 as the previous labels fade out and the new ones in. A linear stand-in for the glyph
  /// morph, which lands in M2.
  private var labelMix = MotionValue(1)
  /// The first pill and "to" fade out when a period shows one date.
  private var rangeOpacity: MotionValue
  /// The layout toggle's indicator, in item positions (0 = first item).
  private var layoutIndicator: MotionValue

  /// The labels fading out while `labelProgress` < 1.
  private(set) var previousLabels: PeriodLabels

  static let labelMixMs = 250.0
  static let rangeFadeMs = 150.0

  init(labels: PeriodLabels, widths resting: PeriodBarWidths, layout: LayoutMode) {
    previousLabels = labels
    widths = Dictionary(uniqueKeysWithValues: PeriodBarWidths.Part.allCases.map { ($0, MotionValue(Double(resting[$0]))) })
    rangeOpacity = MotionValue(labels.first == nil ? 0 : 1)
    layoutIndicator = MotionValue(Double(layout.rawValue))
  }

  // MARK: Reading

  var periodBarWidths: PeriodBarWidths {
    var result = PeriodBarWidths(trigger: 0, tray: 0, first: 0, to: 0, last: 0)
    for (part, value) in widths { result[part] = CGFloat(value.value) }
    return result
  }

  var labelProgress: Float { Float(labelMix.value) }
  var rangeAlpha: Float { Float(rangeOpacity.value) }
  var layoutIndicatorPosition: CGFloat { CGFloat(layoutIndicator.value) }

  // MARK: Starting

  /// The period changed from `old` to a period that rests at `resting`.
  mutating func reshape(from old: PeriodLabels, to new: PeriodLabels, resting: PeriodBarWidths) {
    previousLabels = old
    labelMix.snap(to: 0)
    labelMix.animate(to: 1, with: .tween(durationMs: Self.labelMixMs, ease: { $0 }))
    rangeOpacity.animate(to: new.first == nil ? 0 : 1, with: .tween(durationMs: Self.rangeFadeMs, ease: { $0 }))
    for part in PeriodBarWidths.Part.allCases {
      // Motion's `animate` (`spring-width.ts`): anchored at the change, so no held first frame.
      widths[part]?.animate(to: Double(resting[part]), with: MotionPresets.reshape, holdsFirstFrame: false)
    }
  }

  /// Text was re-measured (first frame, or fonts changed): jump to the new widths without motion.
  mutating func snapWidths(to resting: PeriodBarWidths) {
    for part in PeriodBarWidths.Part.allCases { widths[part]?.snap(to: Double(resting[part])) }
  }

  mutating func moveLayoutIndicator(to layout: LayoutMode) {
    layoutIndicator.animate(to: Double(layout.rawValue), with: MotionPresets.layoutToggle)
  }

  // MARK: Stepping

  /// Advances every value by `dtMs`. Returns `true` while anything is still moving.
  mutating func advance(dtMs: Double) -> Bool {
    var moving = false
    for part in PeriodBarWidths.Part.allCases {
      moving = widths[part]?.advance(dtMs: dtMs) == true || moving
    }
    moving = labelMix.advance(dtMs: dtMs) || moving
    moving = rangeOpacity.advance(dtMs: dtMs) || moving
    moving = layoutIndicator.advance(dtMs: dtMs) || moving
    return moving
  }
}
