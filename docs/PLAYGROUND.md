# The playground

The design system, one thing at a time (third in the rail). A sidebar of categories, a grid of what's in one, and a page
for each thing with nothing else on it. The inspector's bar is the only panel. Its code is `Sources/SubstrateCore/Tooling/Playground`.

The playground, the design system's pages and the inspector are the app's tooling, and all of it is in `Sources/SubstrateCore/Tooling`.
`Page` and its host know it only as a `PageTooling` (`Sources/SubstrateCore/PageTooling.swift`), which `Tooling/Tooling.swift` is.
`SUBSTRATE_NO_TOOLING=1 swift build --scratch-path .build/no-tooling` builds the app without the folder: the rail then has no
Design System, Clients shows the invoices, and there's no inspector. `tools/check.sh` builds it that way too, so code outside the
folder that names what's in it stops the push.

| Category | What's in it | Found in |
| --- | --- | --- |
| Colors | The palette, and every named colour by the group it's in | `AppTokens.Palette`, `ColorRole.groups` |
| Type | Text styles, and what paragraphs wrap by | `AppTokens.Text`, `KitTokens.texts`, `AppTokens.Wrapping` |
| Sizes | What components share, and what no component owns | `AppTokens.Size`, `AppTokens.sizes` |
| Glass | The presets | `GlassPresetLibrary` |
| Motion | The eight tokens, what follows each, and how far and how late things go | `MotionToken`, `AppMotion`, `AppTokens.Motion` |
| Icons | Every SVG | `CatalogIcon.all` |
| Primitives | ZeroKit's ready-made controls | `Primitive.all` |
| Components | The app's own | `StoryShelf` |

- **`Catalog` finds what there is**, so a new colour, text style, transition, preset or story needs no line there.
- **A space or a corner is its component's own**, and is on that component's page. Which section it's in comes from its unit and the end
  of its name (`Inspector.section(of:)`): call a corner `…Radius`.
- **A token is shown by itself, and in something that uses it.** In use picks which, and Open goes to it. What uses it comes from the
  stories' `tokens`, `colors`, `styles` and `motions`.
- **Glass** is judged by what it does to what's behind it, so it's over a backdrop you can change (Behind). Drag it. Show puts it on
  a component that wears it, which Option drags.
- **Motion** plays on plain shapes and on a component when it's opened or changed, with Space, or with Play. Playback speed is in its panel.
- What the inspector has for each kind of thing is in `Inspector+Item.swift`. `tools/check-playground.py` opens one of each kind and checks
  every section has something in it.
- ← and → go to the one before and after, and Escape goes back. Undo goes to where the change was made.
- A blue dot is on what isn't saved.
- Save writes `Sources/SubstrateCore/Resources` in the source tree the running build is in. The app finds that folder as it starts
  (`PresetFile.folder`). A build whose products are outside its tree, like one run from Xcode, saves to the tree it was compiled
  from. If that tree is gone, the build is on the values it was built with, and Save refuses and says why.
- To check a change without touching the saved files, run with `SUBSTRATE_PRESETS=<folder>`: they're read from and saved there.
  The folder has to exist, or the app stops as it starts and names it. A file missing from it is read from the build's own copy.

## The inspector

The circle in the window's corner changes anything on screen, where it is, and whatever is open in the playground. It opens into a bar of sections (Layout, Shape,
Color, Text, States, Motion, Changes), and each opens a panel over the bar. Drag it to any corner. Its code is `Sources/SubstrateCore/Tooling/Inspector`.

- While Pick is lit, a press on the page picks what's there and doesn't reach the app. ⌘ picks the innermost thing. Escape ends
  picking, then lets go, then closes the panel, then the bar.
- **A kit's element needs no code to be picked.** The panel comes from its `Style`, if that has a name, and the page
  from `PanelPage.elements`. A style's changes show on everything in it, and are saved in `Resources/styles.json`.
- **A screen drawn by hand** says where its pieces are in `Page.regions`, each with the story that's its home. Its panel is that story's
  `tokens`, `colors`, `styles`, `states`, `swaps` and `motions`. A new piece is a line there.
- Hold H over a control, or over an icon in the bar, for what it does. Every row in `InspectorForm` takes its `help`.
- Undo, Save and Changes are the page's (`TuningHistory`, `Change`): one list, wherever a value was changed.
- On a screen, a component's panel has Open in the playground. It's in the window only. `--inspector` adds it to a snapshot or `--agent-inspect`.

## Adding a story

1. Write a `ComponentStory` in `Sources/SubstrateCore/Tooling/Stories/`. It declares its `controls`, which are its Content section, and its
   `tokens`, `colors`, `styles`, `states`, `swaps` and `motions`. The playground and the inspector do the rest. One with `motions` also
   writes `demo()`, the timed steps that make it play each.
2. Draw it with the app's own scene. If the drawing is private to a bigger scene, pull it out (as `RowParts` was) rather than copying it.
3. Turn its constants into `AppTokens`, each with its help line. A size is in one story's `tokens`, the component that owns it, unless
   it's one of `AppTokens.shared`, which every story that uses it lists.
   A story with components inside it lists them in `parts`. What every tray and pill shares is Tray and Pill's (`docs/TRAY.md`).
4. Give each control in it a `StateStyle` (States, below), and list the ones it's home to in `states`.
5. List it in `StoryShelf.all`. When several play one transition, the first there is the one it's seen in.

Ask which reference to follow (SolidJS or AppKit) before building a component that isn't in the app yet.

## Adding a primitive

A control of `ZeroKitComponents` is a line in `Primitive.all`: how it's made, and which of the kit's values it's made of.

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
- **The States section** picks a control, then a state, which holds it there on the stage and
  puts its sliders below. Live lets go. A dim slider says where its value comes from ("From Rest"); moving it sets it
  here, and the arrow beside a set one stops setting it. Changes and undo know these values too.
- To add one: a `StateStyle` in `AppTokens.States` and its `all`, then the owning story's `states` and `stateSources`, and
  `prepare(for:)` if the control has to be brought into view. Ink at rest is a `ColorRole`, picked in the Color section, or a
  number of its own. A state can take a role or a token too, and follows it until it's given a number.
- Hover and press fade on `hover.fade` and `press.fade`; focus is there at once. With Reduce Motion on they all are.
- Some keep motion of their own: the row's hover, which glides from row to row, a menu's highlight, the column headers,
  and the heat map and timeline. The first three take only their values from here, and the last two have their own tokens.
- Glass doesn't change with the state: the buttons in a tray are one piece of liquid glass. A preset for each state would come here.

## Values

- Read a color, text style or size each time it's drawn (`Theme`, the metrics). A `static let` made from one goes stale.
- **Colours have two layers** (`Tokens/Colors.swift`). The palette names values: black and white at set strengths, the page, and the hues.
  A `ColorRole` names a use, and takes one of them. Draw in roles only: `Theme.color(.data.text.primary)` is `color.data.text.primary`,
  here and in the design file. Which value a role takes can be changed, and is saved under `uses` in `component-tokens.json`.
- A role's name is its group, what's coloured, its meaning if it has one, its rank, and its state. The ranks are at the top of the file.
  Pick one by what it competes with, not by how dark it is. Add one only for something none of these is for.
- **Text is four sizes**: `caption`, `label`, `body` and `title`, each with `.strong` and `.tabular`. None has letter spacing.
- **Shared sizes** are `AppTokens.Size` and `AppTokens.Motion`. Something becomes shared once two components mean the same thing by it.
- Every piece of glass the app draws is a `GlassSurface`, in the preset assigned to it. To add one: a case with its default, draw it with
  `Chrome.glass` or `Chrome.glassFaces`, and list it in its story's `swaps`. A preset's tint and shadows can name one of the colors.
- Everything moves on one of eight tokens (`MotionToken`). A transition says Follow or Its own, and one with its own timing is an exception,
  saved in `motion-presets.json`. A new one `follows` a token and has no numbers in code.
- How far, how small and how much later things move is `AppTokens.Motion`, unless a component has its own.
- What the paragraphs' wrapping weighs is `AppTokens.Wrapping`, which hands its values to ZeroKit's `RagSettings`.
- `StoryOwnershipTests` checks each value has a page, each state can be held, each transition has a component that plays it, each icon is
  listed and each surface can be seen.
