import CoreGraphics
import ZeroKitCore
import ZeroKitUIAdapter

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
  /// How near its edge a tray, and an open list, lets what it holds.
  public static var inset: CGFloat { AppTokens.Tray.padding.cg }
  public static var pillHeight: CGFloat { AppTokens.Page.pillHeight.cg }
  /// How far down its tray a pill sits, so it's centred at any height.
  public static var pillTop: CGFloat { (height - pillHeight) / 2 }
  /// How far that is past the inset every open list keeps: nothing at the built-in heights.
  static var pillLead: CGFloat { pillTop - inset }
  public static var groupGap: CGFloat { AppTokens.PeriodBar.groupGap.cg }
  public static var trayRadius: CGFloat { AppTokens.Page.controlRadius.cg }
  /// `.sort-trigger`, `.period-dates`: `500 13px`, `letter-spacing: 0.12px`, tabular figures.
  public static var text: TextStyle { AppTokens.Text.bar.value }

  /// How wide a label is on a pill: to the nearest pixel, as the design has it, so what's beside it starts on one.
  static func width(_ label: String, _ measurer: TextMeasuring) -> CGFloat { text.width(label, measurer).rounded() }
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

/// How wide the elements of the period bar that change width are. Their trays fit round them.
public struct PeriodBarWidths: Equatable, Sendable {
  public enum Part: Int, CaseIterable, Sendable {
    /// The unit's pill.
    case unit
    /// The first date's pill and the "to" after it; 0 when the period shows one date.
    case first, to
    case last
  }

  private var widths: [CGFloat] = Part.allCases.map { _ in 0 }

  public subscript(part: Part) -> CGFloat {
    get { widths[part.rawValue] }
    set { widths[part.rawValue] = newValue }
  }

  /// The widths the bar settles at for `labels`.
  static func resting(for labels: PeriodLabels, kind: PeriodKind, measurer: TextMeasuring) -> PeriodBarWidths {
    // Both dates' pills are as wide as the widest date the unit can show, so stepping through it moves nothing.
    let widest = PeriodCalendar.sizerLabels(for: kind).map { PeriodBarMetrics.width($0, measurer) }.max() ?? 0
    let date = Box.pill(inner: widest) { _ in }.size.width
    var widths = PeriodBarWidths()
    widths[.unit] = Box.pill(labels.trigger, measurer).size.width
    widths[.last] = date
    if labels.first != nil {
      widths[.first] = date
      widths[.to] = Box.word("to", measurer).size.width
    }
    return widths
  }
}
