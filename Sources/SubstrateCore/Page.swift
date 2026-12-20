import CoreGraphics
import Foundation
import ZeroKitCore

/// The page: state, motion and drawing, with no platform types. A host (the AppKit controller
/// today, a UIKit one later) feeds it actions and frames and draws what it builds.
@MainActor
public final class Page {
  public private(set) var state: PageState
  public private(set) var layout: PageLayout
  public let appearance: Appearance
  private var motion: PageMotion
  private var hover = HoverFades()
  private let measurer: TextMeasuring
  /// The search field's text layout from the last frame, for caret and IME geometry.
  public private(set) var searchTextLayout: TextEditorLayout?

  public init(today: Date, viewport: CGSize, measurer: TextMeasuring, appearance: Appearance = Appearance()) {
    self.appearance = appearance
    let state = PageState(today: today)
    self.state = state
    self.layout = PageLayout(viewport: viewport)
    self.measurer = measurer
    motion = PageMotion(
      labels: state.labels,
      widths: PeriodBarWidths.resting(for: state.labels, kind: state.period, measurer: measurer),
      layout: state.layout
    )
  }

  // MARK: Actions

  /// Applies `action` and starts whatever motion it calls for. Returns whether anything changed,
  /// so the host knows to draw.
  @discardableResult
  public func apply(_ action: Action) -> Bool {
    let oldLabels = state.labels
    let changes = state.apply(action)
    if changes.contains(.period) {
      let labels = state.labels
      motion.reshape(from: oldLabels, to: labels,
                     resting: PeriodBarWidths.resting(for: labels, kind: state.period, measurer: measurer))
    }
    if changes.contains(.layout) {
      motion.moveLayoutIndicator(to: state.layout)
    }
    return !changes.isEmpty
  }

  /// The pointer moved onto the hit region `id` (nil: onto none). Returns whether to draw.
  @discardableResult
  public func hover(_ id: String?) -> Bool {
    guard id != hover.hoveredID else { return false }
    hover.hover(id)
    return true
  }

  /// Text input's edits to the focused search field.
  public func editSearch(_ mutate: (inout TextEditorState) -> Void) {
    state.editSearch(mutate)
  }

  /// Re-measures text after the fonts change (for example when the system text size changes).
  public func remeasure() {
    motion.snapWidths(to: PeriodBarWidths.resting(for: state.labels, kind: state.period, measurer: measurer))
  }

  // MARK: Frames

  /// Advances motion by `dtMs`. Returns `true` while another frame is needed. A focused field
  /// does not keep frames coming: the canvas drives the caret's blink on its own timer.
  public func advance(dtMs: Double) -> Bool {
    let moving = motion.advance(dtMs: dtMs)
    return hover.advance(dtMs: dtMs) || moving
  }

  public func build(_ ctx: RenderContext, viewport: CGSize) {
    if layout.viewport != viewport { layout = PageLayout(viewport: viewport) }
    ctx.addRect(CGRect(origin: .zero, size: viewport), fill: Theme.canvas, layer: .baseChrome)
    ShellScene(layout: layout, activeNav: state.activeNav, hover: hover).draw(in: ctx)
    PeriodBarScene(
      layout: layout,
      period: state.period,
      labels: state.labels,
      previousLabels: motion.previousLabels,
      widths: motion.periodBarWidths,
      labelProgress: motion.labelProgress,
      rangeAlpha: motion.rangeAlpha,
      appearance: appearance
    ).draw(in: ctx)
    searchTextLayout = ToolbarScene(
      layout: layout,
      selectedLayout: state.layout,
      indicatorPosition: motion.layoutIndicatorPosition,
      search: state.search,
      isSearchFocused: state.isSearchFocused,
      appearance: appearance
    ).draw(in: ctx)
  }
}
