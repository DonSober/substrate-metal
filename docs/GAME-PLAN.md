# Substrate on Metal: game plan (short version)

Vendor ZeroKit into Vendor/ (commit 899a888). Milestone 1 needs changes inside ZeroKit: Geist fonts
with tracking, rounded clips, blur on small groups.

Fonts: Geist and Geist Mono, not SF.

Match the web at 1440 x 900, 2x, with the clock fixed to Dec 20, 2026.

Port Motion's spring, tween and inertia exactly, and test them against samples taken from Motion.

## Where this app differs from the web on purpose

- Tables are slots, filled from the top. When the number of groups changes (period, layout,
  search, filter, sort), the groups fill the tables top-down in order, and tables no longer needed
  fold away from the bottom up, so the uppermost table always stays. A table that gets a
  different group morphs its title, range, header and rows in place; no table is tied to one kind
  of data. A table's sort and Show more/less stay with the table (`TableSlot`). The web instead
  pins each group to a fixed table by id (`app.tsx` `SLOT_OF`), so a top or middle table can fold.
  Scenarios that change the number of groups are compared against this rule, not the web.
  The section header's texts morph letter by letter like row cells (11 pt line, the title cut
  at the new title's width as `.doc-name` is); dates that go away leave from where they were.
  A table folds after its rows reflow down to one; one that comes back opens with one row and
  the rest reflow in (fold: height, opacity, scale .98 from the top, spring .35 s, no bounce).
- The search field's focus is the web's darker inset stroke on the glass; the web draws the same
  stroke on its recessed fill (`--buttons web` covers the pill buttons, not the field yet).
- The header tab stays on its column while the columns settle after a sort. The web follows its
  column with a ResizeObserver, which only fires when a box's size changes, so when a refit only
  moves the tab's column the web leaves the tab where it was (off the column, even at rest) until
  the next pointer move. Sort frames are compared with the tab excluded.

## Scrolling (built in; nothing to do per feature)

Scrolling behaves like a standard `NSScrollView`, through one model, `ScrollPosition`:

- Trackpad deltas, finger and the system's momentum alike, apply 1:1 as they arrive. macOS
  supplies the inertia; nothing simulates its own.
- Wheel notches add to a target the offset eases toward with frame-rate-independent damping,
  `value = lerp(value, target, 1 − e^(−λ·dt))`, λ = 25/s, so fast spins accumulate smoothly.
- Programmatic scrolls (`Page.scroll(to:animated:)`) ride a spring (0.4 s, no bounce); a new one
  keeps the current velocity, and any gesture interrupts it where it is.
- The offset stays exact; what's drawn is rounded to 1/backingScale. Frames come from the display
  link at the panel's refresh (120 Hz on ProMotion), and the page steps the scroll first in
  `advance`, so each frame encodes the newest offset.
- Anything scrollable added later (an inner list, a horizontal zone) keeps its own
  `ScrollPosition` and feeds it the same way. Horizontal zones arrive through
  `handleHorizontalScroll` and must do the same when the first one ships.
- No rubber-banding, matching the web's `overscroll-behavior: none`.

## Motion numbers (Motion's terms; port Motion's solvers exactly)

- Show more / less: spring 351 / 40 / 2.5; stagger 0.2 s linear per batch of 5; rows at 0.96 scale
  when hidden; card height = summed row progress.
- Column refit: 0.3 s (0.25 s on resize), bezier 0.25, 1, 0.5, 1.
- Header tab: spring 0.2 s, no bounce; fill 0.12 s in, 0.3 s out; fade 0.15 s.
- Sort glyph: 200 ms, bezier 0.25, 1, 0.5, 1; fades 150 ms; 2 px blur; 0.5 scale. Dust 1,000 ms.
- Period reshape and morph: spring 305 / 35 / 1.
- Layout toggle: 200 ms, bezier 0.2, 0, 0, 1.
- Selection bar: in from 12 px low at 0.96, spring 0.25 s no bounce; out 150 ms ease-in.
- Menus: open 250 ms from 0.97; close 150 ms to 0.99; hover pill spring 0.2 s.
- Small hovers: 120 to 160 ms.

## Milestone 1 build order

1. Shell
2. Toolbar
3. Table layout (port table-fit.ts)
4. Pinned sections
5. Row hover
6. Selection fills and bar
7. Header tab
8. Sorting with dust
9. Show more / less (3 rows in the first group, 5 in the others)
10. Reduced motion
11. Accessibility labels, as on the web

## Milestone 1 passes when, against the web at the same commit, clock (Dec 20, 2026), 1440 x 900 at 2x

1. Every named element at rest is within 0.5 pt of the web's box.
2. Animated values stay within 0.5 pt and 0.01 opacity of the web on every 120 Hz frame.
3. Non-text areas differ by under 2 Delta-E on average; glyph boxes within 0.5 pt.
4. Scenarios:
   - Show more and less
   - Sort Amount through its cycle, with dust
   - Pointer sweep across headers
   - Sweep rows while scrolling
   - Select 3 rows, add a 4th, clear
   - Type "jun" and clear
   - Switch layout
   - Resize 1440 to 900 and back
5. A 10 s run holds 120 Hz, GPU p95 under 4 ms, idle within 1 s.
6. Tab, Space on a checkbox and Enter on a header match the web.

For the web clock: replace performance.now and requestAnimationFrame in Playwright so each step is
1/120 s.
