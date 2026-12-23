import CoreGraphics
import ZeroKitCore

/// Measures text the way the scene draws it. `GlyphAtlas` is the real one; tests supply their own.
public protocol TextMeasuring: AnyObject {
  func width(of text: String, role: FontRole, sizePt: CGFloat, features: TextFeatures) -> CGFloat
}

extension GlyphAtlas: TextMeasuring {
  public func width(of text: String, role: FontRole, sizePt: CGFloat, features: TextFeatures) -> CGFloat {
    measureWidth(text: text, role: role, sizePt: sizePt, features: features)
  }
}

/// The web rounds each measured label up to a whole pixel (`pixel.ts` `snap`:
/// `Math.ceil(width - 0.01)`), so text never wraps or clips on a fractional width.
public func snapWidth(_ width: CGFloat) -> CGFloat { (width - 0.01).rounded(.up) }

/// The web shifts a label's left edge to a whole pixel (`pixel.ts` `snapX`).
public func snapX(_ x: CGFloat) -> CGFloat { x.rounded() }

/// The period bar's fixed metrics, from the deployed page's `styles.css`.
public enum PeriodBarMetrics {
  public static var height: CGFloat { AppTokens.Page.controlHeight.cg }
  /// Every tray holds its pills 3 pt inside its edge.
  public static let inset: CGFloat = 3
  public static var pillHeight: CGFloat { AppTokens.Page.pillHeight.cg }
  /// How far down its tray a pill sits, so it's centred at any height.
  public static var pillTop: CGFloat { (height - pillHeight) / 2 }
  /// How far that is past the inset every open list keeps: nothing at the built-in heights.
  static var pillLead: CGFloat { pillTop - inset }
  public static var groupGap: CGFloat { AppTokens.PeriodBar.groupGap.cg }
  public static var trayRadius: CGFloat { AppTokens.Page.controlRadius.cg }
  /// `.sort-trigger`, `.period-dates`: `500 13px`, `letter-spacing: 0.12px`, tabular figures.
  public static var text: TextStyle { AppTokens.Text.bar.value }

  /// The period select's row (`.glass-select-trigger`) pads its label 5 pt each side.
  public static let triggerPillPadding: CGFloat = 5
  /// `.glass-select-label` pads the text 5 pt each side; the label's width is snapped.
  public static let triggerTextPadding: CGFloat = 5
  /// `.glass-select-icon`: the caret's (and, open, the check's) 26 pt slot.
  public static let chevronWidth: CGFloat = 26
  /// `.period-date` holds its text slot 11 pt in from each side.
  public static var dateTextInset: CGFloat { AppTokens.PeriodBar.dateInset.cg }
  /// `.period-dates-to` pads "to" 6 pt on each side.
  public static var toInset: CGFloat { AppTokens.PeriodBar.toInset.cg }
  /// `.pager`: two 36 pt buttons, 3 pt apart, 3 pt inside the tray.
  public static var pagerButtonWidth: CGFloat { AppTokens.PeriodBar.pagerButton.cg }
  public static var pagerGap: CGFloat { AppTokens.PeriodBar.pagerGap.cg }
  /// `.new-invoice`: 40 × 30, 2 pt shorter than the bar.
  public static var newInvoice: CGSize { CGSize(width: AppTokens.PeriodBar.newInvoiceWidth.cg, height: height - 2) }
  public static var pagerWidth: CGFloat { inset + pagerButtonWidth + pagerGap + pagerButtonWidth + inset }
}

/// The period select's metrics (`playground/glass-select.tsx`). Closed it is the bar's trigger
/// group; open, the same shell grows around the selected row to hold every unit.
public enum PeriodSelectMetrics {
  public static var rowHeight: CGFloat { PeriodBarMetrics.pillHeight }
  public static var rowGap: CGFloat { AppTokens.PeriodSelect.rowGap.cg }
  /// One row and the gap after it.
  public static var rowStep: CGFloat { rowHeight + rowGap }
  /// Open, the shell (and the highlight pill across it) is this wide.
  public static var openWidth: CGFloat { AppTokens.PeriodSelect.openWidth.cg }
  /// Open, the check sits this far inside the row's right end.
  public static var rowPaddingRight: CGFloat { AppTokens.PeriodSelect.checkInset.cg }
  /// How far rows drift toward the selected one as they fade in, and back as they leave.
  public static var rowDrift: CGFloat { AppTokens.PeriodSelect.rowDrift.cg }
  /// The caret's and the check's three points in their 8 × 9 box, so one tweens into the other.
  public static let caret: [CGPoint] = [CGPoint(x: 0.75, y: 3), CGPoint(x: 4, y: 6.25), CGPoint(x: 7.25, y: 3)]
  public static let check: [CGPoint] = [CGPoint(x: 0.75, y: 4.25), CGPoint(x: 3, y: 6.75), CGPoint(x: 7.25, y: 1.25)]
  public static let iconBox = CGSize(width: 8, height: 9)
  public static let iconStroke: Float = 1.5

  /// The open shell's height for `count` rows.
  public static func openHeight(_ count: Int) -> CGFloat {
    2 * PeriodBarMetrics.inset + rowHeight * CGFloat(count) + rowGap * CGFloat(max(0, count - 1))
  }
}

/// The animated widths in the period bar for one period.
public struct PeriodBarWidths: Equatable, Sendable {
  public enum Part: CaseIterable, Sendable {
    /// The whole trigger group (`.sort-trigger`): the trigger pill and its chevron.
    case trigger
    /// The date tray (`.period-dates`).
    case tray
    /// The first date pill; 0 when the period shows one date.
    case first
    /// The "to" between the pills; 0 when the period shows one date.
    case to
    /// The date pill pinned to the tray's right edge.
    case last
  }

  public var trigger: CGFloat
  public var tray: CGFloat
  public var first: CGFloat
  public var to: CGFloat
  public var last: CGFloat

  public init(trigger: CGFloat, tray: CGFloat, first: CGFloat, to: CGFloat, last: CGFloat) {
    self.trigger = trigger
    self.tray = tray
    self.first = first
    self.to = to
    self.last = last
  }

  public subscript(part: Part) -> CGFloat {
    get {
      switch part {
      case .trigger: trigger
      case .tray: tray
      case .first: first
      case .to: to
      case .last: last
      }
    }
    set {
      switch part {
      case .trigger: trigger = newValue
      case .tray: tray = newValue
      case .first: first = newValue
      case .to: to = newValue
      case .last: last = newValue
      }
    }
  }

  /// The trigger pill inside the group: the group less its chevron and insets.
  public var triggerPill: CGFloat {
    max(0, trigger - 2 * PeriodBarMetrics.inset - PeriodBarMetrics.chevronWidth)
  }

  /// The widths the bar settles at for `labels`.
  public static func resting(for labels: PeriodLabels, kind: PeriodKind, measurer: TextMeasuring) -> PeriodBarWidths {
    typealias M = PeriodBarMetrics
    func measure(_ text: String) -> CGFloat {
      M.text.width(text, measurer)
    }
    // Both date pills share one slot width: the widest label the unit can show, snapped.
    let datePill = snapWidth(PeriodCalendar.sizerLabels(for: kind).map(measure).max() ?? 0) + 2 * M.dateTextInset

    // The select's label: the text's `offsetWidth` (rounded to the nearest pixel) and its padding.
    let label = measure(labels.trigger).rounded() + 2 * M.triggerTextPadding
    let trigger = M.inset + label + 2 * M.triggerPillPadding + M.chevronWidth + M.inset
    let last = datePill
    guard labels.first != nil else {
      return PeriodBarWidths(trigger: trigger, tray: M.inset + last + M.inset, first: 0, to: 0, last: last)
    }
    let first = datePill
    let to = snapWidth(measure("to")) + 2 * M.toInset
    return PeriodBarWidths(trigger: trigger, tray: M.inset + first + to + last + M.inset, first: first, to: to, last: last)
  }
}
