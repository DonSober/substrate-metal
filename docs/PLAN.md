# Substrate on Metal: game plan

> **Superseded for milestone 1 by `docs/GAME-PLAN.md`.** Where the two differ, the game plan wins.
> Differences: ZeroKit is copied into `Sources/ZeroKitCore` and `Sources/ZeroKitMac` and owned (not a package dependency; see `docs/zerokit/CHANGES.md`); fonts are Geist
> and Geist Mono (not SF); the reference is 1440 x 900 at 2x with the clock fixed to Dec 20, 2026;
> Motion's solvers are ported and tested against Motion samples; milestone 1 is the doc table slice
> (plus toolbar and search, keeping the period bar), and it passes only on the six checks in
> `docs/GAME-PLAN.md`. The period-bar work from the first slice stays.

## Goal

Rebuild Substrate (the invoices workspace) as a native macOS app drawn about 95% with Metal through
ZeroKit. AppKit stays only where Metal cannot do the job, and each such piece sits behind a small
Swift protocol so it can later be swapped for UIKit on iOS. The web app is the fidelity reference,
and its motion is the bar. Input reaches the model as actions (`select`, `drag`, `openMenu`), never
as raw clicks.

Sources:
- AppKit app being replaced (read only): `/Users/superslut/App Development/macOS/AppKit/Substrate`
- Web reference: https://table-morph-perf-substrate.dossier-prance-0w.workers.dev/
- SolidJS source: `donsober/substrate-solidjs` (the motion lives in `src/*.ts`, the look in `src/styles.css`)
- ZeroKit (MIT), copied at commit `899a888` into `Sources/ZeroKitCore` and `Sources/ZeroKitMac`.

## What Substrate is made of

Mapped against the web source (`src/`):

| Piece | Web source | What it does | Draw path |
| --- | --- | --- | --- |
| Period bar | `period-bar.tsx`, `period.ts` | Week/Month/Quarter/Year trigger, date pills, pager, New invoice | Metal (`addRect`, `addLiquidGlass`, `drawText`) |
| Reshape springs | `spring-width.ts` | Trays and pills spring to new widths, stiffness 305, damping 35 | Metal, `Spring1D` (same physics, mass 1) |
| Text morph | `text-morph.ts` (torph) | Labels morph glyph-by-glyph on the reshape spring | Metal glyph atlas (M2) |
| Heat map | `heroes/heatmap/*`, `map-motion.ts` | 2D calendar grid, scrubber, spring scroll, lasso | Metal (M3) |
| Stats row | `stats-row.tsx` | Four totals with count badges | Metal (M3) |
| Toolbar | `app.tsx`, `search-field.tsx` | Layout toggle, filter, search | Metal glass panel + ZeroKit text field (M1) |
| Doc table | `doc-table.tsx`, `doc-table-motion.ts`, `table-fit.ts` | Grouped rows, sorting, morphing rows, column fit | Metal (M4) |
| Cards | `doc-card.tsx` | Grid layout | Metal (M4) |
| Selection bar | `selection-bar.tsx` | Floats in on selection | Metal (M4) |
| Menus | `menu-pill.ts`, `period-bar.tsx` | Dropdowns that grow out from the button | Metal glass (M2) |
| Icons, avatars | `icons.tsx`, `client-avatar.tsx` | SVG icons, gradient avatars | Metal, pre-rasterised SVG paths |
| Store and data | `store.ts`, `data.ts`, `format.ts` | Seed data, mulberry32 history, formatting | Pure Swift (`Model/`) |

## How each piece maps to ZeroKit

ZeroKit supplies: the single `NSView` host (`ZeroKitCanvasView`), the `ZeroKitPageController`
protocol (step, buildScene, handleAction, pointer and key hooks), `RenderContext` drawing
(`addRect`, `addLiquidGlass`, `addSoftShadow`, `drawText`, `button`, `textEditor`), the shared blur
pyramid behind glass, the CoreText glyph atlas, the `Spring1D` spring, and the `NSTextInputClient`
bridge for IME. We write the page: the controller, the model, the layout, and the motion that
drives them.

Known ZeroKit gaps and how we handle them:
- **No intrinsic text-measuring layout.** We measure with `GlyphAtlas.measureWidth` and place
  boxes ourselves (`SubstrateCore/Geometry/PageLayout.swift`, `PeriodBarMetrics.swift`). Date pills are
  as wide as the widest sizer label plus 22 pt, as on the deployed web page.
- **No flex-wrap.** Toolbars and the period bar are fixed rows. Wrap is not needed on the target
  widths; if it becomes needed, we write it in `Layout/`.
- **No RTL.** Out of scope for the first ports. Flagged in the backlog.
- **No Dynamic Type.** Out of scope. Text sizes are fixed points as on the web.

## AppKit pieces (kept behind protocols)

Metal cannot do these, so each sits behind a protocol in `Platform/`:
- `WindowHosting`: the `NSWindow`, its traffic lights and title bar band (AppKit).
- `Haptics`: Force Touch ticks (later milestone).
- `Accessibility`: VoiceOver projection. ZeroKit already has a lazy `NSAccessibility` bridge; we use it.
- `Menus`: the native menu bar and Look Up. Later milestone.

The text field is not an AppKit view. ZeroKit's `textEditor` plus the canvas's `NSTextInputClient`
handle editing and IME, so the field itself stays in Metal.

## Matching the web motion

1. Constants come from the source, not from eyeballing. Spring for reshapes: `{ stiffness: 305,
   damping: 35, mass: 1 }` (`spring-width.ts`). Pills spring their widths; trays spring theirs on
   the same spring. A pill whose text changes springs to the new text's width at once.
2. Frame stepping: `Spring1D.step(dt:)` runs on each display frame. Springs are interruptible and
   keep their velocity when the target changes, as in `spring-width.ts`.
3. Pinned pill: while the tray springs, its right-hand pill is pinned 3 pt inside its right edge
   (`styles.css`, `[data-morphing]`). Same rule here.
4. Month and year: the first pill and "to" step out (opacity 150 ms ease-out) and the single pill
   takes the tray. Same rule here.
5. Comparison: screenshots of both at 2x, at the same moments, using the same change. The web is
   driven with Playwright (Chrome channel); Substrate renders through `captureHeadlessSnapshot`
   with springs stepped by hand (`--change … --at <ms>`).
6. Reduced Motion: springs settle at once, as the web does.

## Milestones

**M0. Scaffold and plan (done in this commit).** Package pinned to ZeroKit, folder, this plan.

**M1. The hardest screen, first slice (this milestone).** The period bar at its exact web
coordinates, with reshape springs and pinned pills, one glass panel (the toolbar row), and one real
text field (search, editing and IME via ZeroKit). Keyboard and actions: W, M, arrows, Escape,
typing. Snapshot mode for before/after comparison with the web at 1440×900, 2x.
*Done when:* the period bar matches the web screenshot within a few pixels at rest, and a
week-to-month change springs the same way the web does.

**M2. Motion parity for the period bar.** Text morph (glyph-by-glyph on the reshape spring), the
period menu as a glass dropdown that grows from its trigger, menu pill follow, pager.

**M3. Stats row and heat map.** Four totals with badges, the 2D grid with spring scroll, rubber
band, hover pop and tooltip, scrubber, lasso filter.

  Heat map first pass done: grid from the current invoices (no generated payment history), log
  heat scale, sticky month labels, future hatch, hover pop and tooltip, two-finger swipes that
  follow 1:1 and coast onto a week, rubber-band ends, press to brake. Timeline scrubber done:
  quarter ticks, the hatched brush over the weeks on show, years (the shown ones darker); drag
  the brush (1:1, thrown onto a week), press the track to jump there, sideways swipes on it at a
  fifth of the map's speed. Colours are Display P3 (the canvas is P3): `DisplayColor` builds them
  from the web's OKLCH with CSS Color 4 gamut mapping, so wide colours aren't clipped to sRGB, and
  the brush multiplies over the track as on the web. Still to do: the scrubber's keyboard control, the stats row, click and
  drag to filter the list.

**M4. Doc table.** Grouped rows, sort, column fit, morphing rows, row menus, selection bar, cards.

**M5. Workspace and AppKit seams.** Sidebar, the rail, the panel shell, the `Platform/` protocols
in place, accessibility labels, Reduced Motion variants, Dark Mode decision.

## Verification loop

- `swift build` must pass with no warnings from our target.
- `Substrate --snapshot shots/m1-rest.png` and `--change month --at 300|900` for the motion frames.
- `tools/web-shot.cjs` takes the web reference at the same viewport and moments.
- A side-by-side crop is saved under `shots/` and compared in review, and any delta is logged here.

## Backlog and risks

- ZeroKit is v0.1. Pin and read its source before relying on any path. Changes go in our code, not in
  a fork, unless a gap blocks us.
- Geist is the web font. Metal has SF via ZeroKit's font roles. Fidelity for type is a known delta
  and must be measured, not assumed.
- The period menu is the most complex piece; it is M2 on purpose.
