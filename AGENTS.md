# Substrate

A native macOS app drawn on Metal. `ZeroKitCore` draws, `ZeroKitMac` hosts, and `ZeroKitUI` holds the
interaction: keyboard, focus, selection, popups and VoiceOver, ported from UI SDK. A primitive has no
looks. You render its parts and draw them; for a plain start, use `ui.drawControl`, `ui.drawPanel` and
the sizes in `ui.tokens` rather than your own numbers.

`ZeroKitStyle` is how an app gives them its own looks: values you can tune and save, colours, text styles, a look for each
state, and trays of pills. Use it for any size, colour or state that belongs to a design: `docs/zerokit/STYLE.md`. It holds no
app's values. Substrate's are in `Sources/SubstrateCore/Tokens` and `Scene/TrayKind.swift`.

`ZeroKitComponents` has ready-made controls on both, and `row`, `column` and `stack` to make your own of, each looking as a named
`Style` says: `docs/zerokit/KIT.md`. An app with its
own design, like Substrate, draws on `ControlKeeper` and `Panels`, which are the behaviour and motion without the looks.
`ZeroKitMotion` is the springs and tweens, and `MotionToken` the eight ways things move. A new transition `follows` the one for its job,
and has no numbers of its own. The framework never imports Substrate: what only the app needs stays in `SubstrateCore`. Other packages `import ZeroKit`, which is all of it.

The playground, the design system's pages and the inspector are the app's tooling, in `Sources/SubstrateCore/Tooling`. Nothing
outside that folder names what's in it: `Page` and its host reach it through `PageTooling`, and it's nil in a build without it
(`SUBSTRATE_NO_TOOLING=1 swift build`).

## Check your work

    tools/setup.sh   # once per clone
    tools/check.sh

`tools/setup.sh` turns on the pre-push hook, or fails and says why. It tells you to source `tools/env.sh`,
which puts `tools/bin/git` first on PATH so the usual bypasses (`--no-verify`, changing `core.hooksPath`)
are refused. `tools/check.sh` tests those guardrails, builds, builds the app again without its tooling and again for release, runs the tests, plays
input through the gallery, inspects the app, checks the playground's views and that a held press is let go when the window
loses focus, then says what failed and how to fix it. Run it before you say something
works. A Git hook runs it before every push. Never skip the hook, turn it off, or loosen a check to get
through: fix the cause, or say what you couldn't fix.

That hook is the gate, and GitHub's run a backup that stops no merge. Don't merge, or call work done, unless
`tools/check.sh` passed here on that commit, with `main` merged in. The owner runs `tools/setup-github.sh`.

## Before you write any UI

1. Find the job in the table. If it's there, use it. Don't write your own.
2. Read the primitive's source file, which is its documentation, then its example.
3. If it's under "Not ported", say so and ask. Don't imitate it with other parts.

## Primitives

Files are in `Sources/ZeroKitUI/Primitives`, examples in `Sources/ZeroKitUIGallery`.
Make one with `<entry>.make(id:host:options:)`, once, and keep it. How to render one, wire a page to the
canvas, or define a new primitive: `docs/zerokit/UI.md`.

| The person needs to | Entry | File | Example |
| --- | --- | --- | --- |
| Run an action, or wait for one | `button` | Controls/Button | ActionsPage |
| Turn a setting on or off | `switchControl` | Controls/Switch | ControlsPage |
| Keep one button pressed | `toggle` | Controls/Toggle | ActionsPage |
| Keep some of a group pressed | `ToggleGroup.primitive` | Navigation/ToggleGroup | NavigationPage |
| Tick one box | `checkbox` | Controls/Checkbox | ActionsPage |
| Tick several, with a parent box | `checkboxGroup` | Controls/CheckboxGroup | ControlsPage |
| Choose one of a few, all visible | `RadioGroup.primitive` | Navigation/RadioGroup | NavigationPage |
| The same as a compact row | `SegmentedControl.primitive` | Navigation/SegmentedControl | NavigationPage |
| Choose from a visible list | `listbox` | Lists/ListboxPrimitive | ListsPage |
| Browse a hierarchy | `tree` | Lists/TreePrimitive | ListsPage |
| Enter text | `input` | Controls/InputPrimitive | ControlsPage |
| Enter a one-time code | `otpInput` | Controls/OTPInput | FieldsPage |
| Enter tags, or text with people or files in it | `tokenInput` | Controls/TokenInput | FieldsPage |
| Enter a number | `numberInput` | Controls/NumberInput | ControlsPage |
| Pick a number or range by dragging | `slider` | Controls/Slider | ControlsPage |
| Pick a score | `rating` | Controls/Rating | ControlsPage |
| Label a control, with help and errors | `field` | Controls/Field | ControlsPage |
| Label a status or count | `badge` | Controls/Badge | MoreComponentsPage |
| Show how far a task has come | `progress` | Controls/Gauge | ControlsPage |
| Show a reading between bounds | `meter` | Controls/Gauge | ControlsPage |
| Switch between panels | `Tabs.primitive` | Navigation/Tabs | GalleryPage |
| Show and hide one section | `collapsible` | Controls/Collapsible | ControlsPage |
| Show and hide several | `Accordion.primitive` | Navigation/Accordion | NavigationPage |
| Go through steps in order | `stepper` | Controls/Stepper | ActionsPage |
| Page through results | `pagination` | Controls/Pagination | ActionsPage |
| Group controls under one Tab stop | `Toolbar.primitive` | Navigation/Toolbar | NavigationPage |
| Scroll a region, or follow a log | `scrollArea` | Controls/ScrollArea | ActionsPage |
| Resize panels | `resizable` | Manipulation/Resizable | CanvasPage |
| Open a menu from a button | `menu` | Menus/Menu | MenusPage |
| Open a menu on right click | `contextMenu` | Menus/ContextMenu | MenusPage |
| Put menus in a menu bar | `menubar` | Menus/Menubar | MenusPage |
| Choose one from a menu | `select` | Pickers/Select | MenusPage |
| Type to filter and choose | `combobox` | Pickers/Combobox | MenusPage |
| Type anything, with suggestions | `autocomplete` | Pickers/Autocomplete | PickersPage |
| Choose a date or a range, in view | `calendar` | Controls/Calendar | PickersPage |
| Choose a date from a button | `datePicker` | Pickers/DatePicker | PickersPage |
| Search and run a command | `command` | Pickers/Command | MenusPage |
| Confirm before an action | `alertDialog` | Popups/Dialog | PopupsPage, `docs/ui/dialog.md` |
| Do a focused task over the page | `dialog` | Popups/Dialog | MenusPage, PopupsPage, `docs/ui/dialog.md` |
| Edit something beside its trigger | `popover` | Popups/Popover | PopupsPage |
| Slide a sheet in from an edge | `drawer` | Popups/Drawer | PickersPage |
| Show a person's picture, or a stand-in | `avatar` | Controls/Avatar | PickersPage |
| Divide content | `separator` | Controls/Separator | PickersPage |
| Name a control or add a hint | `tooltip` | Popups/Tooltip | PopupsPage |
| Preview a link | `hoverCard` | Popups/HoverCard | PopupsPage |
| Notify | `toastRegion`, with `Toaster` | Popups/ToastRegion | PopupsPage |

The gallery's own `modal` only stands in for `dialog`. Don't copy it.

**Not ported:** date input (typing a date), color picker, file and password inputs, trigger menu,
navigation menu, carousel, image cropper, label, timeline, waterfall.

For drag to reorder, undo, shortcuts, typeahead, virtual rows or canvas zoom, use a behavior from
`Sources/ZeroKitUI/Behaviors` before writing your own.

## Rules no check catches

- Key list parts by ID, never by index.
- Give a control a name that says what it does. The gallery's check only sees that it has one.
- Text drawn in a part with no label of its own, like a title or a field's label, isn't read. Say it with `ui.says`.
- Draw what lies over the page with `ui.popup` or `ui.floor`, never with a high `z` or `RenderLayer`.
- Call `ui.sync()` before changing a component from outside a frame or an input call, like when a request
  finishes. Without it, timers the change starts are wrong.

## Drawing

A row of controls is a `Tray` of elements that each bring their own spacing: `docs/TRAY.md`. Don't give a control padding of its own.

Text over more than one line is a `Paragraph`, and a `Box` sizes itself to one. Don't break lines yourself.

Shapes, text, glass, shaders, motion and scrolling: the `zerokit` skill in `.claude/skills/zerokit`.
`docs/PLAN.md` is an old plan. Where it and the code differ, the code is right.

## Product map

`.diffkit/` describes this product as areas: `map.json` is the overview and
each file in `areas/` covers one area and lists the folders that belong to it.
When a change adds, moves, renames or removes a feature, screen, module or
folder, update the matching area file in the same pull request. The
`product-map` skill has the steps, the format and a checker
(`npx skills add stylessh/diffkit --skill product-map`).
