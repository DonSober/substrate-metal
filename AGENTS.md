# Substrate

A native macOS app drawn on Metal. `ZeroKitCore` draws, `ZeroKitMac` hosts, and `ZeroKitUI` holds the
interaction: keyboard, focus, selection, popups and VoiceOver, ported from UI SDK. A primitive has no
looks. You render its parts and draw them.

## Check your work

    tools/check.sh

It builds, runs the tests, plays input through the gallery and inspects the app, then says what failed and
how to fix it. Run it before you say something works. A Git hook runs it before every push. Never skip the
hook, turn it off, or loosen a check to get through: fix the cause, or say what you couldn't fix.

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
| Run an action, or wait for one | `button` | Controls/Button | none yet |
| Turn a setting on or off | `switchControl` | Controls/Switch | ControlsPage |
| Keep one button pressed | `toggle` | Controls/Toggle | none yet |
| Keep some of a group pressed | `ToggleGroup.primitive` | Navigation/ToggleGroup | NavigationPage |
| Tick one box | `checkbox` | Controls/Checkbox | none yet |
| Tick several, with a parent box | `checkboxGroup` | Controls/CheckboxGroup | ControlsPage |
| Choose one of a few, all visible | `RadioGroup.primitive` | Navigation/RadioGroup | NavigationPage |
| The same as a compact row | `SegmentedControl.primitive` | Navigation/SegmentedControl | NavigationPage |
| Choose from a visible list | `listbox` | Lists/ListboxPrimitive | ListsPage |
| Browse a hierarchy | `tree` | Lists/TreePrimitive | ListsPage |
| Enter text | `input` | Controls/InputPrimitive | ControlsPage |
| Enter a number | `numberInput` | Controls/NumberInput | ControlsPage |
| Pick a number or range by dragging | `slider` | Controls/Slider | ControlsPage |
| Pick a score | `rating` | Controls/Rating | ControlsPage |
| Label a control, with help and errors | `field` | Controls/Field | ControlsPage |
| Show how far a task has come | `progress` | Controls/Gauge | ControlsPage |
| Show a reading between bounds | `meter` | Controls/Gauge | ControlsPage |
| Switch between panels | `Tabs.primitive` | Navigation/Tabs | GalleryPage |
| Show and hide one section | `collapsible` | Controls/Collapsible | ControlsPage |
| Show and hide several | `Accordion.primitive` | Navigation/Accordion | NavigationPage |
| Go through steps in order | `stepper` | Controls/Stepper | none yet |
| Page through results | `pagination` | Controls/Pagination | none yet |
| Group controls under one Tab stop | `Toolbar.primitive` | Navigation/Toolbar | NavigationPage |
| Resize panels | `resizable` | Manipulation/Resizable | CanvasPage |
| Confirm before an action | `alertDialog` | Popups/Dialog | `docs/ui/dialog.md` |
| Do a focused task over the page | `dialog` | Popups/Dialog | `docs/ui/dialog.md` |
| Edit something beside its trigger | `popover` | Popups/Popover | none yet |
| Name a control or add a hint | `tooltip` | Popups/Tooltip | none yet |
| Preview a link | `hoverCard` | Popups/HoverCard | none yet |
| Notify | `toastRegion`, with `Toaster` | Popups/ToastRegion | none yet |

The gallery's own `modal` only stands in for `dialog`. Don't copy it.

**Not ported:** menu, menubar, select, combobox, autocomplete, command, drawer, scroll area, calendar,
date input, date picker, color picker, file, password and one-time-code inputs, token input, trigger menu,
navigation menu, carousel, image cropper, avatar, label, separator, timeline, waterfall.

For drag to reorder, undo, shortcuts, typeahead, virtual rows or canvas zoom, use a behavior from
`Sources/ZeroKitUI/Behaviors` before writing your own.

## Rules no check catches

- Key list parts by ID, never by index.
- Give a control a name that says what it does. The gallery's check only sees that it has one.
- Draw a popup in a higher `RenderLayer` as well. Its `z` is checked, but orders only input.
- Call `ui.sync()` before changing a component from outside a frame or an input call, like when a request
  finishes. Without it, timers the change starts are wrong.

## Drawing

Shapes, text, glass, shaders, motion and scrolling: the `zerokit` skill in `.claude/skills/zerokit`.
`docs/PLAN.md` is an old plan. Where it and the code differ, the code is right.
