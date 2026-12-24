import Foundation
import SubstrateMotion

/// Every transition the app reads by name, grouped as the playground's "App motion" panel shows
/// them. Each falls back to the value the web reference uses; `motion-presets.json` (written by the
/// playground's Save) overrides it, and the playground changes it live.
public enum AppMotion {
  private static let cssEase = MotionEase.cubicBezier(0.25, 0.1, 0.25, 1)
  private static let outQuart = MotionEase.cubicBezier(0.25, 1, 0.5, 1)
  private static let standard = MotionEase.cubicBezier(0.2, 0, 0, 1)

  // Period bar (`spring-width.ts`, the layout toggle).
  public static let reshape = MotionPreset("periodBar.reshape", group: "Period bar", label: "Reshape", .spring(stiffness: 305, damping: 35))
  public static let layoutToggle = MotionPreset("periodBar.layoutToggle", group: "Period bar", label: "Layout toggle", .tween(200, standard))

  public static let barLabels = MotionPreset("periodBar.labels", group: "Period bar", label: "Labels", .tween(250, .linear))
  public static let barRange = MotionPreset("periodBar.range", group: "Period bar", label: "First date", .tween(150, .linear))

  // Period select (`playground/glass-select.tsx`).
  public static let selectMorph = MotionPreset("periodSelect.morph", group: "Period select", label: "Morph", .spring(visualDuration: 0.32))
  public static let selectFollow = MotionPreset("periodSelect.follow", group: "Period select", label: "Follow", .spring(visualDuration: 0.22))
  public static let selectRowIn = MotionPreset("periodSelect.rowIn", group: "Period select", label: "Rows in", .tween(260, standard))
  public static let selectInk = MotionPreset("periodSelect.ink", group: "Period select", label: "Label ink", .tween(180, .easeOut))
  public static let selectIcon = MotionPreset("periodSelect.icon", group: "Period select", label: "Caret to check", .tween(240, standard))

  // Menus: the filter menu, a row's menu and the ⌘ Actions palette.
  public static let menuMorph = MotionPreset("menu.morph", group: "Menus", label: "Morph", .spring(visualDuration: 0.32))
  /// `menu-pill.ts` `FOLLOW` and `FADE`.
  public static let menuFollow = MotionPreset("menu.follow", group: "Menus", label: "Follow", .spring(visualDuration: 0.2))
  public static let menuPillFade = MotionPreset("menu.pillFade", group: "Menus", label: "Pill fade", .tween(150, .easeOut))
  public static let menuRowIn = MotionPreset("menu.rowIn", group: "Menus", label: "Rows in", .tween(200, standard))
  public static let menuFade = MotionPreset("menu.fade", group: "Menus", label: "Fade", .tween(120, .easeOut))
  public static let filterReshape = MotionPreset("filter.reshape", group: "Menus", label: "Chips move", .spring(visualDuration: 0.3))
  public static let filterFade = MotionPreset("filter.fade", group: "Menus", label: "Chips fade", .tween(150, .easeOut))

  // Sort headers (`doc-table.tsx`).
  public static let headerFollow = MotionPreset("header.follow", group: "Header tab", label: "Follow", .spring(visualDuration: 0.2))
  public static let headerFillIn = MotionPreset("header.fillIn", group: "Header tab", label: "Fill in", .tween(120, .easeOut))
  public static let headerFillOut = MotionPreset("header.fillOut", group: "Header tab", label: "Fill out", .tween(300, .easeOut))
  public static let headerFade = MotionPreset("header.fade", group: "Header tab", label: "Fade", .tween(150, .easeOut))
  public static let sortQuick = MotionPreset("sort.quick", group: "Sort glyph", label: "Labels", .tween(120, cssEase))
  public static let sortTurn = MotionPreset("sort.turn", group: "Sort glyph", label: "Turn", .tween(200, outQuart))
  public static let sortGlyphFade = MotionPreset("sort.glyphFade", group: "Sort glyph", label: "Glyph fade", .tween(150, cssEase))

  // Rows.
  public static let rowHoverGlide = MotionPreset("row.hoverGlide", group: "Row hover", label: "Glide", .tween(180, standard))
  public static let rowHoverFade = MotionPreset("row.hoverFade", group: "Row hover", label: "Fade", .tween(120, cssEase))
  /// Behind every small hover: rail items, the bars' buttons, Show more. And behind every press.
  public static let hoverFade = MotionPreset("hover.fade", group: "Button hover", label: "Hover", .tween(120, cssEase))
  public static let pressFade = MotionPreset("press.fade", group: "Button hover", label: "Press", .tween(90, .easeOut))
  public static let statusOut = MotionPreset("rowMorph.statusOut", group: "Row morph", label: "Status out", .tween(100, .cubicBezier(0.4, 0, 1, 1)))
  public static let statusIn = MotionPreset("rowMorph.statusIn", group: "Row morph", label: "Status in", .spring(visualDuration: 0.25, bounce: 0.2))
  public static let ringSweep = MotionPreset("rowMorph.ringSweep", group: "Row morph", label: "Ring sweep", .tween(600, .cubicBezier(0.41, -0.5, 0.61, 1.46)))
  /// Played as a sampled curve, one letter after another (`letter-morph.ts`).
  public static let letters = MotionPreset("rowMorph.letters", group: "Row morph", label: "Letters", .spring(stiffness: 301, damping: 24))
  /// Each row of a batch coming in or going out (`rowMotionConfig.enter/exit.transition`).
  public static let rowBatch = MotionPreset("table.batch", group: "Table", label: "Rows in and out", .spring(stiffness: 351, damping: 40, mass: 2.5))
  public static let sectionFold = MotionPreset("table.fold", group: "Table", label: "Fold", .spring(visualDuration: 0.35))
  public static let columnSettle = MotionPreset("table.columnSettle", group: "Table", label: "Column fit", .tween(300, outQuart))
  public static let columnSettleResize = MotionPreset("table.columnSettleResize", group: "Table", label: "Column fit (resize)", .tween(250, outQuart))

  // Selection bar (`selection-bar.tsx`).
  public static let selectionEnter = MotionPreset("selectionBar.enter", group: "Selection bar", label: "Enter", .spring(visualDuration: 0.25))
  public static let selectionExit = MotionPreset("selectionBar.exit", group: "Selection bar", label: "Exit", .tween(150, .easeIn))
  public static let selectionFade = MotionPreset("selectionBar.fade", group: "Selection bar", label: "Fade", .tween(150, .easeOut))

  // Heat map (`heatmap.css`). Apple's springs, given by response and bounce.
  private static let mapOut = MotionEase.cubicBezier(0.23, 1, 0.32, 1)
  private static func response(_ seconds: Double, bounce: Double) -> MotionSpec {
    .spring(stiffness: pow(2 * .pi / seconds, 2), damping: 4 * .pi * (1 - bounce) / seconds)
  }
  public static let tilePop = MotionPreset("heatmap.pop", group: "Heat map", label: "Tile pop", response(0.216, bounce: 0.3))
  public static let tileRest = MotionPreset("heatmap.rest", group: "Heat map", label: "Tile back", .tween(160, mapOut))
  public static let tipLift = MotionPreset("heatmap.lift", group: "Heat map", label: "Tooltip lift", response(0.204, bounce: 0.2))
  public static let tipIn = MotionPreset("heatmap.tipIn", group: "Heat map", label: "Tooltip in", .tween(140, mapOut))
  public static let tipOut = MotionPreset("heatmap.tipOut", group: "Heat map", label: "Tooltip out", .tween(110, .cubicBezier(0.55, 0, 1, 0.45)))
  public static let tipGlide = MotionPreset("heatmap.tipGlide", group: "Heat map", label: "Tooltip glide", .tween(180, mapOut))
  public static let brushGrip = MotionPreset("timeline.grip", group: "Heat map", label: "Brush held", response(0.204, bounce: 0.2))

  // Scrolling.
  public static let scrollTo = MotionPreset("scroll.spring", group: "Scroll", label: "Scroll to", .spring(visualDuration: 0.4))
  public static let scrollBounceBack = MotionPreset("scroll.bounceBack", group: "Scroll", label: "Bounce back", .spring(visualDuration: 0.45))

  /// In the playground's order.
  public static let all: [MotionPreset] = [
    reshape, layoutToggle, barLabels, barRange, selectMorph, selectFollow, selectRowIn, selectInk, selectIcon,
    menuMorph, menuFollow, menuPillFade, menuRowIn, menuFade, filterReshape, filterFade, headerFollow, headerFillIn, headerFillOut, headerFade, sortQuick, sortTurn, sortGlyphFade,
    rowHoverGlide, rowHoverFade, hoverFade, pressFade, statusOut, statusIn, ringSweep, letters, rowBatch, sectionFold, columnSettle, columnSettleResize,
    selectionEnter, selectionExit, selectionFade,
    tilePop, tileRest, tipLift, tipIn, tipOut, tipGlide, brushGrip, scrollTo, scrollBounceBack,
  ]

  /// What a transition does, whichever component it's for. Ones with the same job should feel alike.
  public enum Job: String, CaseIterable, Sendable {
    case follow = "Follow", morph = "Morph", enter = "Enter", exit = "Exit", fade = "Fade", settle = "Settle"
  }

  public static func job(of name: String) -> Job? {
    let jobs: [(Job, [MotionPreset])] = [
      (.follow, [selectFollow, menuFollow, headerFollow, rowHoverGlide, tipGlide]),
      (.morph, [reshape, layoutToggle, selectMorph, menuMorph, selectIcon, statusIn, letters, sortTurn, ringSweep, filterReshape, barLabels, barRange, selectInk, sortQuick]),
      (.enter, [selectRowIn, menuRowIn, selectionEnter, tipIn, headerFillIn, tilePop, tipLift, brushGrip]),
      (.exit, [selectionExit, tipOut, headerFillOut, statusOut, tileRest]),
      (.fade, [menuPillFade, menuFade, filterFade, headerFade, sortGlyphFade, rowHoverFade, hoverFade, pressFade, selectionFade]),
      (.settle, [rowBatch, sectionFold, columnSettle, columnSettleResize, scrollTo, scrollBounceBack]),
    ]
    return jobs.first { $0.1.contains { $0.name == name } }?.0
  }
}
