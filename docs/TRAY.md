# Trays and elements

How a row of controls is made, and what making them this way cost. The code is `Tray.swift` and `TrayKind.swift` in
`Sources/ZeroKitStyle` ([STYLE.md](zerokit/STYLE.md)), on `Box` in `ZeroKitUIAdapter/Box.swift`. Substrate's own kinds are in `Scene/TrayKind.swift`. Tune it in the playground under Tray and Pill.

## The rules

1. **An element brings its own space.** A pill has its padding, "to" has its own, a caret has its square. The tray only
   keeps them 3 pt from its edge, and fits whatever it's given.
2. **A box is one of three sizes**: as big as its content, a fixed size, or whatever room is left.
3. **Each level owns its values**: tokens, then elements, then the tray, then a control. A control that needs a different
   pill needs a new kind of pill, as the filter chip is, not its own padding. A tray that has to differ is a `Tray.Kind`, and Substrate has three:

   | Kind | Used by | Tray | Pills | From its ends | Between pills |
   | --- | --- | --- | --- | --- | --- |
   | `standard` | The page's bars, the search field | 32 | 26 | 3 | 3 |
   | `floating` | The selection bar | 46 | 30 | 8 | 8 |
   | `dark` | New invoice | 30 | 26 | 2 | 3 |

4. **ZeroKitUI says what an element is doing; the element decides how that looks.** `Box` hands out frames, and a
   primitive's parts take them.
5. **Work positions out by hand** where there are thousands (the table), or where a shape turns into another (the open
   period list, the menus, the heat map).

```swift
Tray([.group([
  .pill(.chevronLeft, id: HitID.periodPrevious, label: "Previous week"),
  .pill(.chevronRight, id: HitID.periodNext, label: "Next week"),
])]).draw(ctx, in: frame, appearance.buttons.finish, controls: controls)
```

Substrate's shorthands (`Scene/TrayKind.swift`) are for `standard`. In any other tray, say so to its elements too (`.pill(.agent, in: .floating)`): they're measured before
they're in it.

A `label` makes an element a button. A tray with one button is all that button. A control with parts of its own (the layout toggle, the period select) leaves it out,
and gives the frames `draw` returns to its primitive.

## What it cost

Notes from moving the period select, dates, pager, layout toggle and filter onto trays, then the selection bar, New
invoice and the search field.

### Given up

- **One look for every tray and pill.** Glass, hover and press can't be tuned for the pager alone any more. Doing that
  means a new kind of pill.
- **Sizes of their own**: New invoice's width, the search field's padding and icon gap, and the widths of the selection bar's
  buttons. They follow from what's in them now. The selection bar's Actions button has a padding instead.
- **Glass of their own** for the search field and the selection bar's buttons. They're drawn in the trays' and the pills'.
- **Holding a state on the real control.** Hover or Pressed, held in the playground, shows on the Tray and Pill page. It no
  longer shows on the pager's or the layout toggle's own page.

### Looks different

- Layout toggle pills are 36 wide, from 44. The filter button is 42, from 44. Dates have 10 pt each side, from 11.
- Text is rounded to the nearest pixel, so "to" is 1 pt narrower than in the design (which rounds "Week" down and "to" up).
- The search field's text starts 3 pt further left and its icon 1 pt, as in the design. Its shape and edge haven't changed.
- The selection bar is 1 pt narrower: Actions is 87 wide, from 88, since it fits its text. The design shows 88.
- With `--buttons web`, the search field is a web tray like those beside it. It used to be glass there too.
- Clear all lost a stray 1 pt after it.
- Hovering the period select darkens its label; it used to lighten its pill. Pressing it now shrinks the label.
- The + after the chips darkens fully on hover, as every quiet icon does; it used to stop at 80%.

### Conflicts

- **Opening shapes don't fit.** The period list and the menus still place themselves by hand and only start from the tray's
  frames. Opened from a hover, "Week" lightens very slightly for under a tenth of a second while one look hands over to the other.
- **A date doesn't fit its own text**, as it does in the design. It's as wide as the widest the unit can show, so stepping
  through weeks doesn't move the pager.
- **A tray has no states.** The whole search field darkens its edge, not an element in it, so the field lays that over the
  tray itself.
- **An element has to be told its tray's kind.** Leave out `in: .floating` and it's measured for the
  page's, which stops a debug build.
- **A pill's look isn't its kind's.** The selection bar's buttons brighten on hover and the page's pills darken their icon, so
  the two still have a `StateStyle` each.
- **A style that didn't mention ink had none**, so its icon vanished on a pill. It's full now, as size and opacity are.
- **Frames are found by id.** An id that isn't in the tray stops a debug build; a release gives an empty frame.

### Bloat

- The controls and their tokens lost about 120 lines; `Box` and `Tray` added about 300. Moving the
  selection bar, New invoice and search field added nothing on top: about 300 lines in, 300 out. A new control costs little now,
  but the total is still about 180 lines up.
- A `Box` column and its start and end alignment have no use in the app yet.

### Speed

- No change measured: the same draw calls, and frame times within the noise between runs.
- Boxes are made again every frame. That's nothing for a few dozen, and wrong for a long list: rule 5.

### Limits

- **A tray doesn't animate by itself.** An element swapped in appears at once. To move, a width needs a spring that the
  control keeps (`PeriodBarWidths`, `FilterBarMotion`).
- `Box` breaks text into lines and keeps to a smallest and largest size, but it doesn't move the end of a row to a second line,
  shrink anything, or go right to left. What doesn't fit runs over.
- A sliding pill (`Tray(slide:)`) needs every element in the tray to be a place it can stop.
- A tray that scales as it comes and goes has to scale its own frames (`SelectionBarScene`). ZeroKit's `withScale` can't scale
  glass that lies on glass.

### Not moved

- **Dates** don't answer the pointer, since pressing one does nothing yet.
