# Playground: game plan

The component browser (Clients in the rail) shows each component on its own, drawn by the app's own
code, with its design values and transitions tunable. Reference: the SolidJS playground
(`~/App Development/Solid/Substrate/playground`), whose stories are the list below.

## The inspector

The circle in the window's corner changes anything on screen, where it is. It opens into a bar of sections (Layout, Shape,
Color, Text, States, Motion, Changes), and each opens a panel over the bar. Drag it to any corner. Its code is `Sources/SubstrateCore/Inspector`.

- While Pick is lit, a press on the page picks what's there and doesn't reach the app. ⌘ picks the innermost thing. Escape ends
  picking, then lets go, then closes the panel, then the bar.
- **A kit's element needs no code to be picked.** The panel comes from its `Style`, if that has a name, and the page
  from `PanelPage.elements`. A style's changes show on everything in it, and are saved in `Resources/styles.json`.
- **A screen drawn by hand** says where its pieces are in `Page.regions`, each with the story that's its home. Its panel is that story's
  `tokens`, `paints`, `styles`, `states`, `swaps` and `motions`. A new piece is a line there.
- Hold H over a control, or over an icon in the bar, for what it does. Every row in `InspectorForm` takes its `help`.
- Undo, Save and Changes are the browser's own (`TuningHistory`, `Change`): one list, wherever a value was changed.
- It's in the window only, and not over the browser. `--inspector` adds it to a snapshot or `--agent-inspect`.

## Adding a story

1. Write a `ComponentStory` in `Sources/SubstrateCore/Stories/`. It declares its `controls`,
   `tokens`, `motions` and `swaps`; its panel and stage come from them (`StoryPanel.swift`), and
   `ComponentBrowser` handles undo, zoom, help and which folders are open. A page that lays itself
   out, as the system views do, is a `LaidOutStory`: it draws its own stage, lists its
   panel's `sections` and takes their events in `handle`. To go on a view's canvas a story also gives
   `contentBounds`, the part of its stage it draws in. A story with `motions` also writes `demo()`, the
   timed steps that make it play each one, which Motion runs.
2. Draw it with the app's own scene. If the drawing is private to a bigger scene, pull it out (as
   `RowParts` was) rather than copying it.
3. Turn its constants into `AppTokens`, each with its help line, and list its `paints` and `styles`.
   A size is in exactly one story's `tokens`: the component that owns it. A story with components
   inside it lists their stories in `parts`, which its panel shows as links under Made of. Renders of the app before and after
   must be pixel-identical (`tools/glass-baseline.py`).
   What every tray and pill shares, their heights too, is Tray and Pill's (`docs/TRAY.md`).
4. Give each control in it a `StateStyle` (States, below), and list the ones it's home to in `states`.
5. List it in `ComponentBrowser.init`, and any other scene it shows in its info's `covers`. If it plays
   transitions, add it to `ComponentBrowser.playerOrder` too: when several play one, Motion takes the first there.

A component that isn't in the app yet starts here, as a Prototype, and moves into the app once its
look is settled. Ask which reference to follow (SolidJS or AppKit) before building one.

## States

A control looks different at rest, under the pointer, pressed, with the keyboard on it, when it's on, and when it's
dimmed. ZeroKitUI says which of those it is (`PartState`: facts, eased, with no looks). The app says what each looks
like (`StateStyle`, in `ZeroKitStyle/StateStyles.swift`; the app's own are in `Tokens/AppStates.swift`).

- A style has values at Rest, and for each state only the ones that state changes: White, Shade and Edge laid over it,
  Ink, Color, Size and Opacity. One that isn't set follows the state before it, so tuning Rest carries through. Pressed
  comes on top of Hover. `PartState.value` holds these rules; a scene never works out its own.
- A scene asks for the look and draws it: `AppTokens.States.rowMenu.look(controls, id)`, then `Chrome.wash` and
  `Chrome.icon`. It's cheap enough to ask every frame.
- The values are ordinary tokens (`docRow.menu.hover.ink`). One that isn't set isn't saved, and one the app is built with
  that you reset is saved as `null`.
- **The States folder** in a component's panel picks a control, then a state, which holds it there on the canvas and
  puts its sliders below. Live lets go. A dim slider says where its value comes from ("From Rest"); moving it sets it
  here, and the arrow beside a set one stops setting it. The finder, Changes and undo know these values too, and undo goes
  back to the state the change was made in.
- To add one: a `StateStyle` in `AppTokens.States` and its `all`, then the owning story's `states` and `stateSources`, and
  `prepare(for:)` if the control has to be brought into view. Ink at rest is an `InkUse`, picked in the Ink folder, or a
  number of its own.
- Hover and press fade on `hover.fade` and `press.fade`; focus is there at once. With Reduce Motion on they all are.
- Some keep motion of their own: the row's hover, which glides from row to row, a menu's highlight, the column headers,
  and the heat map and timeline. The first three take only their values from here, and the last two have their own tokens.
- Glass doesn't change with the state: the buttons in a tray are one piece of liquid glass. A preset for each state would come here.

## System views

A view shows one family of values on a live canvas (`Canvas/`), with toggles above it that bring pieces
on (`Stories/System/`). There are five: Color, Material, Shape and space, Type and Motion.

- **The panel shows what's focused, never what's toggled on.** With nothing picked it shows the view's own
  values. ⌘-click a piece for that piece's; ⌘-click the bare canvas or Esc goes back. Flipping a toggle
  leaves the panel as it was (`tools/check-playground.py` checks this).
- A shared value is edited only in its home view. A component's panel links there (Tune in Material, and its
  Color and Text folders), bringing the component along; Back returns. A component lists all the glass it
  draws in `swaps`; its panel leaves out what its parts draw (`ownGlass`), and `StoryOwnershipTests` holds
  each panel's count.
- Type edits the text styles. Its specimen has one line for each different weight, size and tracking. Tune
  together, on by default, moves every style that matches the picked one; nothing about the group is saved.
- Paragraph, among the primitives, sets a text beside the same text wrapped plainly. It's the home of what the wrapping
  weighs (`AppTokens.Wrapping`, which hands its values to ZeroKit's `RagSettings`), for every paragraph in the app.
- Shape and space lists every size in points: Radii, Heights and widths, Gaps and insets (`ShapeKind` sorts them
  by name). A component's sizes stay in its own panel too, the same value in both. The view's own `tokens`
  are the sizes no component owns: the page panel's radius,
  the hairline's and the focus ring's widths (`AppTokens.Page`), the gap between tables and the one under the selection bar. Put a size that several components share there. Read them each time
  they're drawn (`PeriodBarMetrics`, `Theme.hairlineWidth`), and centre a pill with `PeriodBarMetrics.pillTop`,
  not the 3 pt inset. Picking a size opens the menu, or turns on the toggle, that shows it;
  one that no toggle shows (a filter chip's, the row menu's offset, the heat map's tooltip, the rail) brings its
  component on alone. Spacing guides draw the tables' and the bar's gaps, and dragging one tunes it, one step
  to undo. Nested corners marks a radius that no longer follows the one around it. Tune together moves the
  sizes of the same kind that are exactly as big.
- Color edits the 17 colours and the 24 strengths of ink and white. Which strength a text or icon takes is an `InkUse`
  (`AppTokens.Inks`): a component lists its own in `swaps.inks`, draws with `use.color`, and only the name is
  saved, under `uses` in `component-tokens.json`. That's its ink at rest; what hover and the rest change it to is in
  the component's States.
- A preset's tint (`tintColor`) and each shadow (`color`) can name one of the colours, looked up as the glass
  is drawn. Color tries a colour on glass without touching the app until Use in House, Floating or Pill.
- A control that would change nothing is left out (`MaterialKnob.changes`): the dark appearance's, and an
  effect's while the effect is at zero.
- A toggle's own settings open from the arrow beside it and aren't saved. Keys 1 to 6 flip a toggle, held
  they flip it while held, and Option-click shows one alone.
- A setup is a named set of toggles, positions and backdrop (`CanvasSetup`), picked from the menu at the end
  of the toggles. Duplicate keeps the canvas as it is now as one of your own, which Delete removes; the
  ones a view comes with stay. They're written to `playground-setups.json` at once, by view id, so they're in
  neither Changes nor undo. A backdrop's image and a toggle's own settings aren't kept.
- Motion edits the transitions (`AppMotion`) and patterns of your own. The real component that uses the
  picked one plays it (In place), with toggles for its Curve, plain shapes (Lanes), a second transition
  (Compare), a list (Stagger) and Reduce motion.
- Everything moves on one of eight tokens (`MotionToken`), and the panel lists the transitions under the one each follows, or by
  component. Tuning a token moves all that follow it. A picked transition says Follow or Its own: one with its own value is an
  exception, saved in `motion-presets.json`, and Compare plays it beside its token. A new transition `follows` a token
  and has no numbers in code. ⌘-click the component to list only what it plays. `StoryOwnershipTests` checks that each
  has a token and a component with a `demo()` for it.
- How far, how small and how much later things move are sizes, tuned in the component that moves: Travel and
  Away size in SelectionBar, Hidden row size and Folded size in DocTable, Swap size in StatusIcon, Row delay and
  Stagger in PeriodSelect, Letter stagger and spread in DocRow (headings use them too). Play them from the same
  panel: Next invoice in DocRow, Play swap in StatusIcon.
- The finder (⌘K) lists values under the components, by home: "hairline" opens Color with it picked and something
  that uses it on the canvas; a size opens its component with its slider focused. A story lists what it's home to
  in `values`, and a view opens one in `open(value:)` (`Dial/ValueFind.swift`). Views build theirs from
  `AppTokens` and `AppMotion`, and a component's come from its `tokens`, so a new value needs nothing more.
  Shape and space lists the sizes components share; a component's own are found in the component. Which ink a
  text or an icon takes is listed under its component, and opens with its choices
  showing. Which preset a piece of glass takes isn't listed.
- Six toggles and eight pieces at most, and every `GlassSurface` is on Material's canvas
  (`StoryOwnershipTests`).

## Order

**1. Foundation and first stories. Done (December 21, 2026).** Declared panels, playback speed, links
to the Motion story, an Invoices backdrop for glass. Stories: SelectionBar, SearchField, PeriodSelect,
Icons, StatusIcon, PaidRing, ClientAvatar, Checkbox (joining DocRow, Motion, Liquid Glass).

**2. The rest of what the app already draws. Done (December 21, 2026).** Stories: LayoutToggle,
PeriodBar, SectionHeader (letter morph), TableHeader (tab, sort glyphs, dust), TimelineScrubber,
Heatmap with its tooltip, DocTable (show more, sort, select, fold) and Morphing table. Stories can now
hold a press, take swipes and scrolls, ask for a cursor, and have buttons. A table's motion is one
value, `TableMotion`, which the page keeps per slot and the table stories (`StoryTable`) share.
Presets added for motion that was fixed: letters, rows in and out, the bar's labels, the heat map's
hover and tooltip.

**3. Tuning tools. Done (December 21, 2026).**
- Colours (`ColorToken`: lightness, chroma, hue and sometimes opacity) and ink strengths, edited in the
  Color view; text styles (`TextToken`: weight, size, tracking) in the Type view. Both are
  made of ordinary tokens, so they save to `component-tokens.json` like the rest. Read them through
  `Theme`, `HeatColors` and the metrics each time they're drawn: a `static let` made from one goes stale.
- Undo and Redo (⌘Z, ⇧⌘Z) for every saved value: tokens, transitions and glass. One step per press, drag
  or typed value. Undoing shows the story the change was made in.
- A dot marks what isn't saved: stories in the sidebar, and values, transitions and presets in the panels.
- Click a slider's number to type one. Return or a click elsewhere takes it, Tab goes on to the next,
  Escape leaves it. Values stay in the slider's range but can fall between its steps.
- Hold S to see the saved values. A press goes back to the tuned ones.

**One Save.** The button under the sidebar's list opens Changes: everything that differs from the files, from any
view, with its name, saved value and new one (`Tokens/Changes.swift`). Revert goes back to what's saved and
Built-in value to what the app ships with. Save writes only the files that changed, and Copy puts the list on
the clipboard. Saved values that differ from the built-in ones are listed in a folder below. Stories have no
Save or Reset of their own.

**Glass presets (December 22, 2026).** A preset is a named glass style: material, up to two drop shadows and
the merge distance. House, Floating and Pill are built in; Duplicate makes your own. Every piece of glass the
app draws is a `GlassSurface`, drawn in the preset assigned to it.
- Material, in the sidebar's System section, is where presets are tuned.
- Which preset a surface uses is picked in its component's Glass folder. In Changes, each preset's value and
  each assignment is a line of its own.
- To add a surface: add a `GlassSurface` case with its default, draw it with `Chrome.glass` or
  `Chrome.glassFaces`, and list it in its story's `swaps`.

What a canvas shows (a story's Content, a view's toggles, backdrop and positions) isn't a saved value, so undo
leaves it alone.

**The Motion view (December 23, 2026).** It replaces the Motion story, and plays each transition on the
component that uses it. Added the Scroll table story, a long table that scrolls as the page does, for the two
scroll transitions. In a story, a press outside an open menu or the period list now closes it and still lands,
so the panel stays usable.

To check a change without touching the saved files, run with `SUBSTRATE_PRESETS=<folder>`: the four JSON
files are read from and saved to that folder.

**4. New components. Done (December 21, 2026).** Stories: FilterMenu, FilterChip, RowMenu and ⌘ Actions,
all connected in the app. StatsRow, DocCard and DocPage were dropped, so the grid layout stays empty.
- One panel, `PanelMotion` drawn by `PanelScene`, laid out by `PanelLayout` (all in `ZeroKitComponents/Panels`, in the looks `MenuScene` gives them): a glass house of rows that grows
  out of what opened it, with one pill following the highlight. `Menus` holds the page's three and the
  filter bar; each story keeps its own. What's open and highlighted is `PageState`'s, and the rows come from
  `MenuItems`.
- The filter menu keeps its button as the first row, as the period select does. Statuses picked become chips.
- The ⌘ Actions palette (⌘K) grows out of the selection bar. With nothing selected it lists only the page's commands.
- `DocAction.built` holds the invoice actions that work: Send, Record payment, Send reminder, Download, Copy number,
  Duplicate, Void and Delete. `Invoices` makes the changes (in memory, nothing is sent) and undoes them (⌘Z, ⇧⌘Z).
  Edit and Copy link are listed and dimmed: there is no editor, and no page for a link to open.
- The Veil token lays canvas colour behind the rows, so text under the glass doesn't compete with them.

**5. Shell. Done (December 21, 2026), but for dark mode, which waits for a dark theme.**
- ⌘K (or a click) searches the list from the field above it, by name, tier and `covers`. Arrow keys and Return
  open a component, Escape puts the whole list back. It finds values too (below). It is a field, not a floating palette, because a story's own
  glass and text would draw over one.
- "Not in the playground yet", at the list's end, names each `struct …Scene` in `Scene/` that no story is named
  after or lists in its `StoryInfo.covers`. It is read from the source, so it only shows on a Mac that has it.
- The Stage folder: the canvas at 360, 520 or 680 pt or full width, Reduce Motion and Reduce Transparency.
  They hold for every component, start from the Mac's settings and aren't saved. Material has Reduce
  transparency as a toggle. Read motion through `StoryEnvironment.reduceMotion` for a story to follow it.
- Found at 360 pt: the period bar has no layout for that width, so New invoice covers the pager.
