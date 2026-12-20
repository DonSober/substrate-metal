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
  public static let height: CGFloat = 32
  /// Every tray holds its pills 3 pt inside its edge.
  public static let inset: CGFloat = 3
  public static let pillHeight: CGFloat = 26
  public static let groupGap: CGFloat = 8
  public static let trayRadius: CGFloat = 16
  /// `.sort-trigger`, `.period-dates`: `500 13px`, `letter-spacing: 0.12px`, tabular figures.
  public static let fontSize: CGFloat = 13
  public static let fontRole: FontRole = .medium
  public static let textFeatures = TextFeatures(trackingPt: 0.12, tabularFigures: true)

  /// `.sort-trigger-value` pads its label 8 pt each side.
  public static let triggerPillPadding: CGFloat = 8
  /// `.sort-trigger-value .tab-part` pads the text 3 pt each side; the part's width is snapped.
  public static let triggerTextPadding: CGFloat = 3
  /// `.sort-trigger-chevron`.
  public static let chevronWidth: CGFloat = 26
  /// `.period-date` holds its text slot 11 pt in from each side.
  public static let dateTextInset: CGFloat = 11
  /// `.period-dates-to` pads "to" 6 pt on each side.
  public static let toInset: CGFloat = 6
  /// `.pager`: two 36 pt buttons, 3 pt apart, 3 pt inside the tray.
  public static let pagerButtonWidth: CGFloat = 36
  public static let pagerGap: CGFloat = 3
  public static var pagerWidth: CGFloat { inset + pagerButtonWidth + pagerGap + pagerButtonWidth + inset }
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
      measurer.width(of: text, role: M.fontRole, sizePt: M.fontSize, features: M.textFeatures)
    }
    // Both date pills share one slot width: the widest label the unit can show, snapped.
    let datePill = snapWidth(PeriodCalendar.sizerLabels(for: kind).map(measure).max() ?? 0) + 2 * M.dateTextInset

    let tabPart = snapWidth(measure(labels.trigger) + 2 * M.triggerTextPadding)
    let trigger = M.inset + tabPart + 2 * M.triggerPillPadding + M.chevronWidth + M.inset
    let last = datePill
    guard labels.first != nil else {
      return PeriodBarWidths(trigger: trigger, tray: M.inset + last + M.inset, first: 0, to: 0, last: last)
    }
    let first = datePill
    let to = snapWidth(measure("to")) + 2 * M.toInset
    return PeriodBarWidths(trigger: trigger, tray: M.inset + first + to + last + M.inset, first: first, to: to, last: last)
  }
}
