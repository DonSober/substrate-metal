import Foundation

/// The transitions named in `docs/GAME-PLAN.md`, in Motion's terms. Durations are seconds in the
/// plan and milliseconds in `MotionTransition.tween`.
public enum MotionPresets {
  private static let outQuart = motionCubicBezier(0.25, 1, 0.5, 1)
  private static let layoutEase = motionCubicBezier(0.2, 0, 0, 1)
  private static let easeIn = motionCubicBezier(0.42, 0, 1, 1)

  /// Period reshape and text morph: spring 305 / 35 / 1.
  public static let reshape = MotionTransition.spring(stiffness: 305, damping: 35, mass: 1)
  /// Show more / less: spring 351 / 40 / 2.5.
  public static let showMore = MotionTransition.spring(stiffness: 351, damping: 40, mass: 2.5)
  /// Stagger between batches of 5 rows, linear.
  public static let showMoreStagger = 0.2
  /// Rows hidden by Show less sit at this scale.
  public static let hiddenRowScale = 0.96

  /// Column refit: 0.3 s (0.25 s on resize), bezier 0.25, 1, 0.5, 1.
  public static let columnRefit = MotionTransition.tween(durationMs: 300, ease: outQuart)
  public static let columnRefitResize = MotionTransition.tween(durationMs: 250, ease: outQuart)

  /// Header tab: spring 0.2 s, no bounce; fill 0.12 s in, 0.3 s out; fade 0.15 s.
  public static let headerTab = MotionTransition.springDuration(visual: 0.2, bounce: 0)
  public static let headerTabFillIn = MotionTransition.tween(durationMs: 120, ease: { $0 })
  public static let headerTabFillOut = MotionTransition.tween(durationMs: 300, ease: { $0 })
  public static let headerTabFade = MotionTransition.tween(durationMs: 150, ease: { $0 })

  /// Sort glyph: 200 ms bezier 0.25, 1, 0.5, 1; fades 150 ms; 2 px blur; 0.5 scale. Dust 1,000 ms.
  public static let sortGlyph = MotionTransition.tween(durationMs: 200, ease: outQuart)
  public static let sortGlyphFadeMs = 150.0
  public static let sortGlyphBlurPx = 2.0
  public static let sortGlyphScale = 0.5
  public static let dustMs = 1000.0

  /// Layout toggle: 200 ms bezier 0.2, 0, 0, 1.
  public static let layoutToggle = MotionTransition.tween(durationMs: 200, ease: layoutEase)

  /// Selection bar: in from 12 px low at 0.96, spring 0.25 s no bounce; out 150 ms ease-in.
  public static let selectionBarIn = MotionTransition.springDuration(visual: 0.25, bounce: 0)
  public static let selectionBarOut = MotionTransition.tween(durationMs: 150, ease: easeIn)
  public static let selectionBarOffsetPx = 12.0
  public static let selectionBarScale = 0.96

  /// Menus: open 250 ms from 0.97, close 150 ms to 0.99, hover pill spring 0.2 s.
  public static let menuOpenMs = 250.0
  public static let menuOpenScale = 0.97
  public static let menuCloseMs = 150.0
  public static let menuCloseScale = 0.99
  public static let menuHoverPill = MotionTransition.springDuration(visual: 0.2, bounce: 0)

  /// Small hovers: 120 to 160 ms.
  public static let hoverMs = 120.0...160.0
}
