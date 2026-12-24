import CoreGraphics
import ZeroKitCore
import ZeroKitUIAdapter

/// Draws the period bar (`period-bar.tsx`) from a read-only snapshot of state and motion.
@MainActor
struct PeriodBarScene {
  let bar: CGRect
  let newInvoice: CGRect
  let period: PeriodKind
  let labels: PeriodLabels
  let previousLabels: PeriodLabels
  let widths: PeriodBarWidths
  /// 0 → 1 across the label crossfade.
  let labelProgress: Float
  /// Opacity of the first pill and "to".
  let rangeAlpha: Float
  let appearance: Appearance
  var controls: PageControls?

  private typealias M = PeriodBarMetrics

  private func dates(_ measurer: TextMeasuring) -> Tray {
    func date(_ part: PeriodBarWidths.Part, _ old: String, _ new: String) -> Box<Element> {
      Box.pill(inner: 0) { crossfade($0, from: old, to: new) }.sized(width: .fixed(widths[part]))
    }
    return Tray([
      date(.first, previousLabels.first ?? "", labels.first ?? "").with { $0.opacity = rangeAlpha },
      .word("to", measurer).sized(width: .fixed(widths[.to])).with { $0.opacity = rangeAlpha },
      date(.last, previousLabels.last, labels.last),
    ])
  }

  private var pager: Tray {
    let unit = period.title.lowercased()
    return Tray([.group([
      .pill(.chevronLeft, id: HitID.periodPrevious, label: "Previous \(unit)"),
      .pill(.chevronRight, id: HitID.periodNext, label: "Next \(unit)"),
    ])])
  }

  nonisolated static var newInvoice: Tray {
    Tray([.pill(.newInvoice, id: HitID.newInvoice, label: "New invoice", style: AppTokens.States.newInvoice, in: .dark)], kind: .dark)
  }

  func draw(in ctx: RenderContext) {
    // The unit's tray is the period select (`PeriodSelectScene`); the bar leaves its room.
    let unit = Box<Tray>(size: PeriodSelectScene.trigger(width: widths[.unit]).size)
    Box(.row, gap: M.groupGap, [unit] + [dates(ctx.atlas), pager].map { Box($0, size: $0.size) }).place(in: bar) { tray, frame in
      tray.draw(ctx, in: frame, appearance.buttons.finish, controls: controls)
    }

    Self.newInvoice.draw(ctx, in: newInvoice, appearance.buttons.finish, controls: controls)
  }

  /// The old text fades out while the new fades in.
  private func crossfade(_ pen: Pen, from old: String, to new: String) {
    guard old != new, labelProgress < 1 else { return pen.text(new) }
    pen.text(old, opacity: 1 - labelProgress)
    pen.text(new, opacity: labelProgress)
  }
}
