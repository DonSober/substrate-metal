# What the Design System pages took

Ten Pencil pages rebuilt on ZeroKit, and a page for each of ten primitives, in `Sources/SubstrateCore/Tooling/DesignSystem`. This lists
where the framework fell short: what was added to it, what is still drawn by hand, and what was worked round.

About 130 of the 850 lines are hand drawing (`DesignPictures.swift`). The rest is content, named styles, and rows and columns of them.

## Added to ZeroKit

| The pages needed | Now |
| --- | --- |
| A dark page in a light app | `kit.theme.isLight` |
| Cells in columns | `kit.grid` |
| A row that opens to show more | `kit.disclosure` |
| Something that plays while it's pointed at | `kit.progress`, `kit.replay` |
| A text field with several lines | `kit.textField(lines:)` |
| A field that filters a list | `kit.combobox` |
| Text that wraps to a scroll area's width | `kit.scrollArea(width:)` does it |
| Tabs down the side | `keeper.tabs(axis: .vertical)` |
| The line height in a design | `kit.paragraph(lineHeight:)` |
| A colour as a design tool gives it | `Paint(0x19191b)` |
| A focus ring on rows that touch | `$0.ringIsInside` |

## Still drawn by hand

Each is a `kit.box`. The first two are worth adding if another page wants them.

1. **Gradient fills.** `Style.fill` is one flat colour, so the sheen is two rectangles in a clip.
2. **Movement.** A `Style` moves between states, but can't play a pattern (rise, pop, glide). Each one is drawn from `kit.progress`.
3. **Lines and curves.** There's no element for a path, so the timing curves are polylines.
4. **The agent's nine dots.** Only this design has them. A `box` is the right place.

## Worked round

1. **Icons.** Each needs an SVG in the app, an `Icon` prefix and, turned round, a second name. An icon set you register by folder, and
   `turned` on `kit.icon`, would remove most of it.
2. **Links.** There's no `link` primitive, so they are buttons, and VoiceOver says "button".
3. **Rows that only play on hover.** A style's hover needs a part, so the row had to be a button. That did give the keyboard a way to play it.
4. **Half-point rings and inner shadows.** They are 1-point borders in a fainter colour.
5. **One corner or one side of a border.** The corner pictures are a larger bordered shape, cut off by a clip.
6. **Fonts.** The design is in Inter and SF Mono. `FontRole` has only the bundled families, so the pages are in Geist, which is narrower,
   and a few lines break elsewhere.
7. **Tab order follows drawing order.** Drawing the page before the sidebar sent Tab out of the panel. Nothing warns of it.
8. **The app's own `Paint` hid ZeroKit's.** It's gone: stories list the `ColorRole`s they're drawn in.

## Added since

- **One type for a page.** `Page`, `PageController` and `InputMap` each asked which page was open. Now a page is a `PanelPage`
  (`Sources/SubstrateCore/PanelPage.swift`): a class with a `draw`, and a line in `Page.make`, or in `Tooling.page(for:)` for one that's tooling, as these are.
- **Tag Input and OTP Input** are ported, as `tokenInput` and `otpInput`, so both pages show a working one.
