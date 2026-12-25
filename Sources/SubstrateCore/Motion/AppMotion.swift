import Foundation
import ZeroKitMotion

/// Every transition the app reads by name, grouped as the playground's Motion view shows them. Each follows a
/// `MotionToken`, by its job. The few with a value of their own have it in `motion-presets.json`, which the
/// playground's Save writes; what isn't there follows.
public enum AppMotion {
  // Period bar (`spring-width.ts`, the layout toggle).
  public static let reshape = MotionPreset("periodBar.reshape", group: "Period bar", label: "Reshape", follows: MotionToken.morph)
  public static let layoutToggle = MotionPreset("periodBar.layoutToggle", group: "Period bar", label: "Layout toggle", follows: MotionToken.follow)

  public static let barLabels = MotionPreset("periodBar.labels", group: "Period bar", label: "Labels", follows: MotionToken.fade)
  public static let barRange = MotionPreset("periodBar.range", group: "Period bar", label: "First date", follows: MotionToken.fade)

  // Period select (`playground/glass-select.tsx`).
  public static let selectMorph = MotionPreset("periodSelect.morph", group: "Period select", label: "Morph", follows: MotionToken.morph)
  public static let selectFollow = MotionPreset("periodSelect.follow", group: "Period select", label: "Follow", follows: MotionToken.follow)
  public static let selectRowIn = MotionPreset("periodSelect.rowIn", group: "Period select", label: "Rows in", follows: MotionToken.enter)
  public static let selectInk = MotionPreset("periodSelect.ink", group: "Period select", label: "Label ink", follows: MotionToken.fade)
  public static let selectIcon = MotionPreset("periodSelect.icon", group: "Period select", label: "Caret to check", follows: MotionToken.morph)

  // Menus: the filter menu, a row's menu and the ⌘ Actions palette.
  public static let menuMorph = MotionPreset("menu.morph", group: "Menus", label: "Morph", follows: MotionToken.morph)
  /// `menu-pill.ts` `FOLLOW` and `FADE`.
  public static let menuFollow = MotionPreset("menu.follow", group: "Menus", label: "Follow", follows: MotionToken.follow)
  public static let menuPillFade = MotionPreset("menu.pillFade", group: "Menus", label: "Pill fade", follows: MotionToken.fade)
  public static let menuRowIn = MotionPreset("menu.rowIn", group: "Menus", label: "Rows in", follows: MotionToken.enter)
  public static let menuFade = MotionPreset("menu.fade", group: "Menus", label: "Fade", follows: MotionToken.fade)
  public static let filterReshape = MotionPreset("filter.reshape", group: "Menus", label: "Chips move", follows: MotionToken.morph)
  public static let filterFade = MotionPreset("filter.fade", group: "Menus", label: "Chips fade", follows: MotionToken.fade)

  // Sort headers (`doc-table.tsx`).
  public static let headerFollow = MotionPreset("header.follow", group: "Header tab", label: "Follow", follows: MotionToken.follow)
  public static let headerFillIn = MotionPreset("header.fillIn", group: "Header tab", label: "Fill in", follows: MotionToken.fade)
  public static let headerFillOut = MotionPreset("header.fillOut", group: "Header tab", label: "Fill out", follows: MotionToken.fade)
  public static let headerFade = MotionPreset("header.fade", group: "Header tab", label: "Fade", follows: MotionToken.fade)
  public static let sortQuick = MotionPreset("sort.quick", group: "Sort glyph", label: "Labels", follows: MotionToken.fade)
  public static let sortTurn = MotionPreset("sort.turn", group: "Sort glyph", label: "Turn", follows: MotionToken.morph)
  public static let sortGlyphFade = MotionPreset("sort.glyphFade", group: "Sort glyph", label: "Glyph fade", follows: MotionToken.fade)

  // Rows.
  public static let rowHoverGlide = MotionPreset("row.hoverGlide", group: "Row hover", label: "Glide", follows: MotionToken.follow)
  public static let rowHoverFade = MotionPreset("row.hoverFade", group: "Row hover", label: "Fade", follows: MotionToken.fade)
  /// Behind every small hover: rail items, the bars' buttons, Show more. And behind every press.
  public static let hoverFade = MotionPreset("hover.fade", group: "Button hover", label: "Hover", follows: MotionToken.fade)
  public static let pressFade = MotionPreset("press.fade", group: "Button hover", label: "Press", follows: MotionToken.press)
  public static let statusOut = MotionPreset("rowMorph.statusOut", group: "Row morph", label: "Status out", follows: MotionToken.exit)
  public static let statusIn = MotionPreset("rowMorph.statusIn", group: "Row morph", label: "Status in", follows: MotionToken.pop)
  public static let ringSweep = MotionPreset("rowMorph.ringSweep", group: "Row morph", label: "Ring sweep", follows: MotionToken.morph)
  /// Played as a sampled curve, one letter after another (`letter-morph.ts`).
  public static let letters = MotionPreset("rowMorph.letters", group: "Row morph", label: "Letters", follows: MotionToken.morph)
  /// Each row of a batch coming in or going out (`rowMotionConfig.enter/exit.transition`).
  public static let rowBatch = MotionPreset("table.batch", group: "Table", label: "Rows in and out", follows: MotionToken.settle)
  public static let sectionFold = MotionPreset("table.fold", group: "Table", label: "Fold", follows: MotionToken.settle)
  public static let columnSettle = MotionPreset("table.columnSettle", group: "Table", label: "Column fit", follows: MotionToken.settle)
  public static let columnSettleResize = MotionPreset("table.columnSettleResize", group: "Table", label: "Column fit (resize)", follows: MotionToken.settle)

  // Selection bar (`selection-bar.tsx`).
  public static let selectionEnter = MotionPreset("selectionBar.enter", group: "Selection bar", label: "Enter", follows: MotionToken.enter)
  public static let selectionExit = MotionPreset("selectionBar.exit", group: "Selection bar", label: "Exit", follows: MotionToken.exit)
  public static let selectionFade = MotionPreset("selectionBar.fade", group: "Selection bar", label: "Fade", follows: MotionToken.fade)

  // Heat map (`heatmap.css`).
  public static let tilePop = MotionPreset("heatmap.pop", group: "Heat map", label: "Tile pop", follows: MotionToken.pop)
  public static let tileRest = MotionPreset("heatmap.rest", group: "Heat map", label: "Tile back", follows: MotionToken.exit)
  public static let tipLift = MotionPreset("heatmap.lift", group: "Heat map", label: "Tooltip lift", follows: MotionToken.pop)
  public static let tipIn = MotionPreset("heatmap.tipIn", group: "Heat map", label: "Tooltip in", follows: MotionToken.enter)
  public static let tipOut = MotionPreset("heatmap.tipOut", group: "Heat map", label: "Tooltip out", follows: MotionToken.exit)
  public static let tipGlide = MotionPreset("heatmap.tipGlide", group: "Heat map", label: "Tooltip glide", follows: MotionToken.follow)
  public static let brushGrip = MotionPreset("timeline.grip", group: "Heat map", label: "Brush held", follows: MotionToken.pop)

  // Scrolling.
  public static let scrollTo = MotionPreset("scroll.spring", group: "Scroll", label: "Scroll to", follows: MotionToken.settle)
  public static let scrollBounceBack = MotionPreset("scroll.bounceBack", group: "Scroll", label: "Bounce back", follows: MotionToken.settle)

  /// All there is to tune and save: the tokens, then what follows them.
  public static let all = MotionToken.all + transitions

  /// In the playground's order.
  public static let transitions: [MotionPreset] = [
    reshape, layoutToggle, barLabels, barRange, selectMorph, selectFollow, selectRowIn, selectInk, selectIcon,
    menuMorph, menuFollow, menuPillFade, menuRowIn, menuFade, filterReshape, filterFade, headerFollow, headerFillIn, headerFillOut, headerFade, sortQuick, sortTurn, sortGlyphFade,
    rowHoverGlide, rowHoverFade, hoverFade, pressFade, statusOut, statusIn, ringSweep, letters, rowBatch, sectionFold, columnSettle, columnSettleResize,
    selectionEnter, selectionExit, selectionFade,
    tilePop, tileRest, tipLift, tipIn, tipOut, tipGlide, brushGrip, scrollTo, scrollBounceBack,
  ]
}
