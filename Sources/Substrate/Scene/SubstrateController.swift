import AppKit
import Foundation
import ZeroKitCore
import ZeroKitMac

/// The page: model, motion and input. Drawing is split across `PeriodBarScene` and `ToolbarScene`.
/// Input arrives as `Action`s (through `handleAction` for hit regions, `handleKeyDown` for keys);
/// nothing here reads raw clicks.
@MainActor
final class SubstrateController: ZeroKitPageController {
  // MARK: Model

  var anchor: Date
  var kind: PeriodKind = .week
  var search = TextEditorState(text: "")
  var searchFocused = false
  /// Set by `buildScene` each frame, so text input can find the field's geometry.
  var searchLayout: TextEditorLayout?

  // MARK: Motion

  /// Each animated width, springing to its target on the web's reshape spring.
  var springs = PeriodSprings()
  /// The label crossfade: the old labels fade out as the new ones fade in (text morph lands in M2).
  var labelMorph: Float = 1
  var previousLabels: PeriodLabels
  /// 0 while both date pills show, 1 for a month or year: the first pill and "to" fade out.
  var singleFade: Float = 0

  weak var canvasView: ZeroKitCanvasView?
  var hoveredID: String?
  private var measured = false

  init(today: Date) {
    anchor = today
    previousLabels = PeriodModel.labels(of: .week, containing: today)
    springs.snap(to: targets)
  }

  // MARK: Derived targets

  var labels: PeriodLabels { PeriodModel.labels(of: kind, containing: anchor) }

  /// Target widths for the current period, in points, before any spring has run.
  var targets: PeriodSprings.Values {
    PeriodSprings.Values.compute(labels: labels, kind: kind) { text in
      GlyphMeasurer.shared.width(of: text, role: .medium, size: 13)
    }
  }

  // MARK: Action

  func apply(_ action: Action) {
    switch action {
    case .choosePeriod(let next):
      changePeriod(to: next)
    case .cyclePeriod:
      changePeriod(to: kind == .week ? .month : .week)
    case .stepPeriod(let delta):
      previousLabels = labels
      anchor = PeriodModel.stepped(kind, from: anchor, by: delta)
      beginReshape()
    case .focusSearch:
      searchFocused = true
      search.setSelection(utf16Range: search.utf16Length..<search.utf16Length)
    case .blurSearch:
      searchFocused = false
    case .clearSearch:
      search.setText("")
    }
    canvasView?.requestRender()
  }

  private func changePeriod(to next: PeriodKind) {
    guard next != kind else { return }
    previousLabels = labels
    kind = next
    beginReshape()
  }

  /// Starts the reshape: the labels crossfade and every width springs to the new period's width.
  private func beginReshape() {
    labelMorph = 0
    springs.retarget(to: targets)
  }

  // MARK: ZeroKitPageController

  func step(dt: Float, viewportPt: CGSize, now: CFTimeInterval) -> Bool {
    let moving = springs.step(dt: dt)
    if labelMorph < 1 {
      labelMorph = min(1, labelMorph + dt / 0.25)
    }
    var fading = false
    let fadeTarget: Float = kind == .month ? 1 : 0
    if singleFade != fadeTarget {
      let rate = dt / 0.15
      singleFade = singleFade < fadeTarget ? min(fadeTarget, singleFade + rate) : max(fadeTarget, singleFade - rate)
      fading = true
    }
    return moving || fading || labelMorph < 1 || searchFocused
  }

  func buildScene(
    ctx: RenderContext,
    viewportPt: CGSize,
    scale: Float,
    isLightMode: Bool,
    hoveredID: String?,
    focusedID: String?,
    pointerPt: CGPoint?
  ) {
    self.hoveredID = hoveredID
    if !measured {
      measured = true
      GlyphMeasurer.shared.atlas = ctx.atlas
      springs.snap(to: targets)
    }
    ctx.addRect(CGRect(origin: .zero, size: viewportPt), fill: Theme.canvas, layer: .baseChrome)
    drawPeriodBar(ctx)
    drawToolbar(ctx)
  }

  func handleAction(id: String, pointPt: CGPoint, modifiers: KeyModifiers, clickCount: Int) {
    if let action = HitID.action(for: id) {
      apply(action)
    }
  }

  func handlePointerDown(pointPt: CGPoint, clickCount: Int, modifiers: KeyModifiers) -> Bool {
    if Layout.searchRect.contains(pointPt) {
      apply(.focusSearch)
      return true
    }
    if searchFocused {
      apply(.blurSearch)
    }
    return false
  }

  func handleKeyDown(_ event: KeyEvent) -> Bool {
    if searchFocused {
      if event.keyCode == 53 { // Escape leaves the field
        apply(.blurSearch)
        return true
      }
      return false // ZeroKit's text input handles the typing
    }
    let letter = event.charactersIgnoringModifiers.lowercased()
    switch letter {
    case "w": apply(.choosePeriod(.week)); return true
    case "m": apply(.choosePeriod(.month)); return true
    case "[": apply(.stepPeriod(-1)); return true
    case "]": apply(.stepPeriod(1)); return true
    case "/": apply(.focusSearch); return true
    default: return false
    }
  }

  var activeTextInputContext: ActiveTextInputContext? {
    guard searchFocused, let layout = searchLayout else { return nil }
    return ActiveTextInputContext(id: HitID.search, rectPt: Layout.searchRect, layout: layout, multiline: false)
  }

  func readActiveTextEditor() -> TextEditorState? {
    searchFocused ? search : nil
  }

  func mutateActiveTextEditor(_ mutate: (inout TextEditorState) -> Void) {
    mutate(&search)
    canvasView?.requestRender()
  }

  var isModalOverlayOpen: Bool { false }
}

/// Lazily built measurer on the glyph atlas. Set up by `buildScene` on its first call, so the
/// controller can measure text before the first frame without owning a Compositor itself.
@MainActor
final class GlyphMeasurer {
  static let shared = GlyphMeasurer()
  var atlas: GlyphAtlas?

  func width(of text: String, role: FontRole, size: CGFloat) -> CGFloat {
    guard let atlas else { return CGFloat(text.count) * size * 0.56 }
    return atlas.measureWidth(text: text, role: role, sizePt: size)
  }
}
