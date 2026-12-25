import CoreGraphics
import ZeroKitCore
import ZeroKitUIAdapter

/// The selection bar at rest (`.selection-dock`, `.selection-bar*` in styles.css): "N selected",
/// then Actions, the agent and clear, in a floating tray above the panel's bottom edge and centred
/// on it. Points.
public struct SelectionBarLayout {
  public static var height: CGFloat { AppTokens.SelectionBar.height.cg }
  public static var bottomInset: CGFloat { AppTokens.SelectionBar.bottomInset.cg }
  /// While the bar is up the panel scrolls far enough for its last row to clear it: the bar's
  /// 46, 16 below it and 24 above (`.panel-frame[data-docked] > .panel`).
  public static var dockedPanelPadding: CGFloat { height + bottomInset + 24 }

  public let bar: CGRect
  let tray: Tray
  let placed: [Tray.Placed]

  public init(count text: String, panel: CGRect, measurer: TextMeasuring) {
    let style = AppTokens.States.selectionIcon
    tray = Tray([
      Self.count(text, measurer),
      .group([
        Self.actions(measurer),
        .slot(id: HitID.selectionAgent, label: "Ask the agent", style: style, isRaised: true, in: .floating) { $0.icon(.agent) },
        .slot(id: HitID.selectionClear, label: "Clear selection", style: style, isRaised: true, in: .floating) { $0.icon(.closeSmall) },
      ], in: .floating),
    ], kind: .floating)
    let size = tray.size
    bar = CGRect(x: snapX(panel.midX - size.width / 2), y: panel.maxY - Self.bottomInset - size.height, width: size.width, height: size.height)
    placed = tray.place(in: bar)
  }

  public static func countText(_ count: Int) -> String { "\(count) selected" }

  /// Where a button is, by `HitID`.
  func frame(_ id: String) -> CGRect { placed.frame(id) }

  // MARK: Elements

  private static func count(_ text: String, _ measurer: TextMeasuring) -> Box<Element> {
    let style = AppTokens.Text.label.tabular.value, padding = AppTokens.SelectionBar.countPadding.cg
    return Box(Element { $0.text(text, style, x: $0.frame.minX + padding, ink: ColorRole.overlay.text.secondary.alpha) },
               size: CGSize(width: style.width(text, measurer).rounded(), height: 0))
      .padding(x: padding).sized(height: .fixed(Tray.Kind.floating.pillHeight))
  }

  /// ⌘ is 14 pt and in the system font, as Geist has none (the web asks for Inter, which falls back to it).
  private static func actions(_ measurer: TextMeasuring) -> Box<Element> {
    let name = "Actions", style = AppTokens.Text.label.value, key = "⌘", keyStyle = TextStyle(.medium, 14), gap: CGFloat = 4
    let keyWidth = keyStyle.width(key, measurer), width = keyWidth + gap + style.width(name, measurer)
    return .pill(inner: width.rounded(), id: HitID.selectionActions, label: name, style: AppTokens.States.selectionButton, in: .floating) { pen in
      let x = pen.frame.midX - width / 2
      // Its baseline is 5 pt below the button's middle; `drawText` takes the top of a Geist line above it.
      pen.ctx.drawText(key, xPt: Float(x), yPt: Float(pen.frame.midY + 5 - keyStyle.size * TextStyle.ascent), role: keyStyle.role,
                       sizePt: keyStyle.size, color: Theme.black(pen.look.ink), opacity: pen.opacity, layer: pen.layer)
      pen.text(name, style, x: x + keyWidth + gap, ink: pen.look.ink)
    }
  }
}
