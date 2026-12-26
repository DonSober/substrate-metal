# ZeroKitUI

ZeroKitUI separates what a component does from how it looks, as UI SDK does. A component is plain
Swift: state, named parts, and how each part answers input. ZeroKit draws the parts and sends the
input. VoiceOver reads the same tree of parts that answers clicks and Tab.

| Layer | Where | What it holds | Imports |
| --- | --- | --- | --- |
| Kernel | `ZeroKitUI/Kernel` | Stores, changes, slots, parts, layers, input, `UIRuntime` | Foundation, CoreGraphics |
| Behaviors | `ZeroKitUI` | One interaction each, usable without a primitive | the kernel |
| Primitives | `ZeroKitUI` | Behaviors combined into a component with `definePrimitive` | the kernel, behaviors |
| Adapter | `ZeroKitUIAdapter` | `ZeroKitRenderer`: render parts, floors for popups, translate input, keep time. `ControlKeeper`: controls by id | ZeroKitCore |
| Host | `ZeroKitMac/ZeroKitComponentAccessibility.swift` | Canvas focus, timer wakes, VoiceOver | AppKit |

A frame goes: `step` runs timers and frame callbacks; the page renders its parts, reading state to
draw them; `end` commits the tree, which binds new parts and unbinds those that left. Input goes to
the parts of the last committed tree. A state change asks for a frame through `runtime.onInvalidate`.

## Define a primitive

```swift
struct DisclosureOptions { var open = Control(initial: false) }
struct DisclosureState: Equatable { var open: Bool }

@MainActor final class DisclosureApi {
  private let context: PrimitiveContext<DisclosureOptions, DisclosureState>
  init(_ context: PrimitiveContext<DisclosureOptions, DisclosureState>) { self.context = context }
  func setOpen(_ open: Bool, reason: ChangeReason, event: InputEvent? = nil) {
    context.change(\.open, \.open, to: open, reason: reason, event: event)
  }
}

@MainActor struct DisclosureSlots {
  let trigger = Slot<DisclosureState, DisclosureApi, Void>(
    "trigger", role: { _ in .button }, focus: { _ in .tabStop },
    semantics: { part in
      Semantics { $0.label = "Details"; $0.isExpanded = part.state.open; $0.controls = part.ref("panel") }
    },
    press: { part, event in part.api.setOpen(!part.state.open, reason: .triggerPress, event: event) })
  let panel = Slot<DisclosureState, DisclosureApi, Void>("panel", role: { _ in .region }, present: { $0.state.open })
}

@MainActor let disclosure = definePrimitive(
  name: "disclosure", state: { DisclosureState(open: $0.open.start) }, sync: { $0.open.sync(&$1.open) },
  api: DisclosureApi.init, slots: DisclosureSlots())
```

- `Control(initial:)` lets the component keep the value. `Control(get:set:)` and
  `Control(value:onChange:)` mean its owner does; see below. Change values with `context.change`,
  never by writing state, so the owner can refuse.
- A command that works from the current value, like a toggle or adding to a selection, reads it with
  `context.latest(\.value)`, not `context.state.value`, so two in a row both count.
- A handler returns whether it took the event. One it didn't take goes to the part around it.
- Taking a pointer's `.down` captures it until `.up` or `.cancel`. `press` covers clicks, Return,
  Space and VoiceOver at once.
- A press focuses the closest part that takes focus. It stops looking at one with a `press`: a button
  with no focus of its own, like a field's clear button, leaves focus where it is.
- `bind` runs when a part appears, with its frame known. It returns what to undo when it leaves.

## Render it

The page controller conforms to `ZeroKitUIPage` and owns a `ZeroKitRenderer` and one instance of
each component.

```swift
let ui = ZeroKitRenderer()
lazy var details = disclosure.make(id: "details", host: ui.runtime, options: DisclosureOptions())

func buildScene(ctx: RenderContext, …, pointerPt: CGPoint?) {
  ui.begin(ctx, pointer: pointerPt)
  ui.part(details.part(\.trigger), frame: triggerFrame) { look in
    ctx.addRect(look.frame, radiusPt: 6, fill: look.isPressed ? pressedFill : look.isHovered ? hoverFill : fill)
    if look.showsFocus { drawRing(look.frame) }
  }
  ui.part(details.part(\.panel), frame: panelFrame) { look in … }  // skipped while closed
  ui.end()
}
```

- Nesting `part` calls nests the tree: events pass outward through it, and VoiceOver reads it.
- For a row, a column or a stack, let a `Box` work the frames out: each thing brings its size and padding, and `place` gives its
  frame. Swap one and the rest move over. A box doesn't shrink its children or wrap a row.
- Text over several lines is a `Paragraph`. Draw it with `ctx.drawParagraph`, or put it in a `Box`, which then needs a
  width before it knows its height:

```swift
let atlas = ctx.atlas
let card = Box(.column, gap: 4, align: .start, [
  Box(Paragraph(title, role: .semibold, wrap: .balance), atlas) { .title($0) },
  Box(Paragraph(help), atlas) { .help($0) },
]).padding(x: 12, y: 10).limited(maxWidth: 320).fitted(to: available)
card.place(in: CGRect(origin: origin, size: card.size)) { piece, frame in
  switch piece {
  case .title(let lines), .help(let lines):
    ctx.drawParagraph(lines, xPt: Float(frame.minX), yPt: Float(frame.minY), widthPt: frame.width, color: ink)
  }
}
```

`wrap` is `pretty` unless you say. Use `balance` for a heading, and `stable` for text being typed, whose lines above
the caret then stay put. In a row, let one text `fill`: texts that hug take the room they want in order.

- `clip` applies to a part and everything in it. It stops at a popup's floor.
- Give virtualized items their index or ID as `key`, and set `position` and `setSize`.
- `z` orders hits and VoiceOver, not drawing, on the floor it's on. For what lies over the page, use `ui.popup`.

`ZeroKitUIPage` forwards every input the parts take, so a page writes none of those. The parts take no
pinch, key release or submit, so the page writes those three:

```swift
@MainActor final class SettingsPage: ZeroKitUIPage {
  let ui = ZeroKitRenderer()
  func buildScene(ctx: RenderContext, …) { ui.begin(ctx, pointer: pointerPt); …; ui.end() }
  func handlePinch(magnificationDelta: Float, phase: NSEvent.Phase, timestamp: Double) {}  // Nothing here zooms.
  func handleKeyUp(_ event: KeyEvent) {}  // The parts act when a key goes down.
  func handleTextInputSubmit() {}  // Return is a key to the parts.
}
```

Write one of the others only to do something besides, and call `ui` in it as
`ZeroKitUIPage.swift` does, or that input never reaches the parts. A page that's more the app's than
ZeroKitUI's, like Substrate's, conforms to `ZeroKitPageController` and forwards by hand. The full list
of calls is at the top of `ZeroKitRenderer+Input.swift`, and `componentRuntime` is the one that lets
the canvas in on the parts.

Input has no default in `ZeroKitPageController`: the pointer down, dragged and up, hover, scroll both ways,
`cancelActiveGestures`, pinch, key down and up, and the text editor's four. A page that leaves one out doesn't
compile. Where a page has nothing to do for one, write the empty body and say why. The compiler can't see that a
method calls `ui`, and `componentRuntime` and `contextMenu` still have defaults, so a test reads the page for those.
The other hooks (cursor, video, quick look, read-only copy and so on) keep their defaults: leave out what the page doesn't use.

### Default look

A primitive has none, so draw what you like. To start from a plain one, call these inside `part`:

```swift
ui.part(save.part(\.root), frame: frame) { look in
  ui.drawControl(look)  // surface, hover, press and focus ring; `isOn: true` for one that stays chosen
  ctx.drawText("Save", …, sizePt: ui.tokens.textSize, color: ctx.palette.textPrimary)
}
```

`ui.drawPanel(frame)` is what popups, menus and toasts sit on, and `ui.drawFocusRing` a ring
alone. They draw text for nobody: render yours, with a label, as below. Sizes are in `ui.tokens`
(`LookTokens`), so change one there, not at each call. `LookTokens.standard` is the set as it starts,
and what the plain tray and the kit start from. Colors are `ctx.palette`'s, which follows
light, dark and the accessibility settings.

VoiceOver can't see text you draw. A part with a label in its options has its name. One named by what it shows,
like a popup's `title` or a field's `label` and `description`, needs telling, beside the drawing:

```swift
ui.part(confirm.part(\.title), frame: frame) { _ in
  ui.says("Delete this invoice?")  // the dialog is named by it too
  ctx.drawText("Delete this invoice?", …)
}
```

The kit's `label` and `paragraph` say theirs.

### Motion

A part's drawing has its states as booleans, and as values from 0 to 1 that ease between them:

| Value | Follows | Takes |
| --- | --- | --- |
| `look.hover`, `look.press` | `isHovered`, `isPressed` | `ui.motion` |
| `look.focus` | `showsFocus` | `ui.motion` |
| `look.presence` | a popup or toast appearing and leaving | the `enter` and `exit` in its options |

```swift
let popup = popover.make(id: "filters", host: ui.runtime, options: .init(animation: .init(enter: 0.15, exit: 0.1)))

ui.popup(popup.part(\.content), frame: place.frame) { look in
  ctx.withOpacity(look.presence) { … }  // and everything in it
}
```

`look.state` has them together, with whether the part is on, disabled, busy or invalid (`PartState`). It's what
the part is doing, never a look. `value` works out any number from it, so every control agrees on which state wins:

```swift
let shade = look.state.value(rest: 0) { phase in  // nil: this phase leaves it alone
  switch phase {
  case .on, .hover: 0.05
  case .pressed: 0.1
  default: nil
  }
}
```

Being on or disabled changes where it starts; hover, then press, then focus move it from there. A disabled part answers
to none of the three.

- `ui.state(of: PartRef(id, "root"))` gives it before the part is rendered, for what several share, like glass.
- `ui.hold(.hover, on: ref)` keeps a part looking hovered whatever the pointer does, and `ui.hold(nil, on: ref)` lets
  go. It's for playgrounds and snapshots; the part still takes input.
- `ui.animation` gives hover, press and focus an animation of the page's own in place of `ui.motion`'s, and `ui.pace` a
  speed for each part.
- Only a value that's read is animated, and frames stop once it has arrived.
- Popups and toasts come and go at once unless their options give a duration. An exit duration is also
  what keeps one rendered while it leaves.
- With Reduce Motion on, every value snaps.
- The values change what you draw, never where a part takes input. `withOpacity` doesn't fade glass.
- Accordion, collapsible, tabs and radio group panels have no `presence` yet: it's always 1.

### Values the page owns

```swift
let sound = switchControl.make(id: "sound", host: ui.runtime, options: SwitchOptions(
  Control(get: { [unowned self] in settings.sound }, set: { [unowned self] on, _ in settings.sound = on })))
```

With `get` and `set` there's nothing to keep in step: the component reads the value as it renders and
before it answers input. A render reads it once, so change it before you draw the control, not between
two of its parts. `set` refuses by not storing it. `Control(value:onChange:)` holds the value
as it was, so pass new options (`setOptions`) when it changes. Either way, commands made before the
owner answers, up to the next step, build on each other.

A field's label, title or option takes its name from the text inside it, so render that text as a
part with a label, not only as pixels.

The canvas doesn't pass modifiers with scrolling, so `ZeroKitUIPage` gives `ui.scroll` the ones in
`NSEvent.modifierFlags` (`scrollModifiers`), which a part needs to zoom. Sideways scrolling reaches the page only over a horizontal
scroll zone, and `runtime` has no pinch: forward `handlePinch` to the behavior, such as `Viewport`.

### Popups

`ui.popup` is `ui.part` on a floor of its own, over the page. Call it anywhere, like right after what opens it:

```swift
if let place = filters.api.position(for: size, arrow: arrowSize) {
  ui.popup(filters.part(\.content), frame: place.frame) { look in … }  // skipped while closed
}
```

- Ask for the position on every frame, after the trigger is rendered, so the popup moves with it. It's
  nil for a dialog, which you place yourself over its `backdrop`.
- `place.arrowOffset` is where an arrow starts along the edge that faces the trigger, `place.side`.
- Floors stack in the order they opened, to any depth, for drawing, input and VoiceOver alike. So don't pick a `z` or a
  `RenderLayer` for a popup: both start again from the bottom on each floor. No clip or zoom around the call reaches it.
- For several parts on one floor, like a dialog and its backdrop, or a popup still shrinking away without its parts, use
  `ui.floor(id) { … }`. Don't call it while there's nothing to show, or it holds a place in the stack.
- On a floor, `ctx.raised { … }` draws over what's there so far, like text on a house of glass.
- Render a toast region with `isTopmost: true`, so nothing opened later covers it. Render it on every frame, even without toasts, or their time stands still.

### Scrolling

ZeroKit has no native scroller, so `scrollArea` keeps the offset. Tell it each frame where the
viewport is and how big the content is, and render the content at the frame it returns:

```swift
let origin = log.api.layout(in: box, content: size)
ui.part(log.part(\.root), frame: box) { _ in
  ui.part(log.part(\.viewport), frame: box, clip: box) { _ in
    ui.part(log.part(\.content), frame: origin) { _ in … }  // place everything from `origin`
  }
  let key = ScrollAreaState.key(.vertical), track = log.api.track(.vertical, in: box, thickness: 10)
  ui.part(log.part(\.scrollbar, key), frame: track) { look in
    ctx.withOpacity(look.presence) {
      ui.part(log.part(\.thumb, key), frame: log.api.thumb(.vertical, in: track)) { … }
    }
  }
}
```

- It scrolls for the wheel, the trackpad and the keys, and brings what takes keyboard focus into view.
- Draw scrollbars and anything else over the content inside `ctx.raised { … }`, or the content's text
  covers them.
- `stickToEnd` follows content that grows until the reader scrolls up. Render `scrollToEnd` to offer
  the way back.
- There's no rubber band at the edges, and it renders all you give it: for long lists, render only the
  rows in view, with `Virtualizer`.

### Menus and pickers

What they hold is data, and the api says what to draw of it now. A menu and its submenus are one
instance, whose parts are keyed by submenu, `""` being the menu itself:

```swift
for key in actions.api.mounted {
  let entries = actions.api.entries(in: key)
  guard let place = actions.api.position(of: key, for: size(of: entries), inset: topInset) else { continue }
  ui.popup(actions.part(\.content, key), frame: place.frame) { look in … }  // an `item` part for each entry
}
```

- `inset` is the space above the first item, so a submenu's lines up with the item it opens from.
- An item is highlighted, checked, pending or failed: `isHighlighted`, `isChecked`, `isPending`,
  `failure`. Don't use `look.isHovered`: the highlight also follows the keys.
- A closing menu stays in `mounted` until its exit time is up. Call `animationFinished(in:)` if your
  animation ends sooner.
- Items' shortcuts run once the menu has a `ShortcutRegistry`. In `handleKeyDown`, offer it the
  keys no part took: `if let press = KeyPress(event), shortcuts.key(press) { return true }`.

A picker (`select`, `combobox`, `command`) has `api.entries` left after filtering. Draw a label from
`api.segments(for:)` to mark what matched, and `PickerKey.selectAll` and `.create` as options too when
`api.listbox.visibleKeys` has them. Render its `list` part only beside something else, like a search
field; otherwise its `content` is the list. Its field is a text editor, as below: select's shows
`api.query`, the others' `api.text`, and all send edits to `api.setText`.

`ZeroKitUIGallery/MenuDrawing.swift` draws any of these.

### Text fields

Render the part with `ui.textEditor`. The canvas edits the text, the primitive keeps it, and an edit
the primitive refuses is undone:

```swift
ui.textEditor(name.part(\.control), frame: frame, text: name.api.value) { name.api.setText($0) }
```

`ZeroKitUIPage` hands the active one to the canvas and passes it to `ui.key`, so typing, Space and
Return reach it. A page without it does that itself:

```swift
var activeTextInputContext: ActiveTextInputContext? {
  ui.activeEditor.map { ActiveTextInputContext(id: $0.id, rectPt: $0.frame, layout: $0.layout, multiline: $0.isMultiline, textRectPt: $0.textRect) }
}
func readActiveTextEditor() -> TextEditorState? { ui.activeEditor?.state }
func mutateActiveTextEditor(_ mutate: (inout TextEditorState) -> Void) { ui.editText(mutate) }
func handleKeyDown(_ event: KeyEvent) -> Bool { ui.key(event, editing: readActiveTextEditor()) }
```

A click places the caret, a drag selects, two clicks take the word, three the line, and Shift-click
stretches the selection. Dragging past an edge scrolls as the pointer moves, not while it rests there.
The caret doesn't blink.

`style` sets the font, size, glass, focus border, room for a leading icon and the colors of the text,
placeholder, selection and caret. For a field of your own, turn off `drawsField` and draw it in
`background`:

```swift
ui.textEditor(name.part(\.control), frame: frame, text: name.api.value, style: TextEditorStyle {
  $0.drawsField = false
  $0.colors = TextEditorColors(text: ink, caret: accent)
}, background: { look in
  ctx.addRect(look.frame, radiusPt: 16, fill: look.isFocused ? focusedFill : fill)
}) { name.api.setText($0) }
```

### Outside a frame

Call `ui.sync()` before changing a component from outside input or a frame, such as when a request
finishes. The runtime's clock stands still while the canvas sleeps; without this, a timer the change
starts would count from the last frame.

## Beside a page's own regions

A page without `componentRuntime` behaves as before. On a page with both:

- Every part is a `HitRegion` whose ID is `ref.description`, such as `details/trigger` or
  `list/option:3`, so `hitTest`, `diagnoseClick` and `--agent-inspect` see it. A plain part inside
  one that takes input isn't registered: the outer part answers for it.
- Whichever is on top gets the pointer, by `zOrder`, then by the order drawn. A press on a page's own
  region still closes popups and takes focus from the parts, then reaches `handleAction` as always.
- Tab goes through both in the order they were drawn, except inside a modal layer.
- `canvas.focusedElementID` and `runtime.focused` always agree about parts. Setting the first moves
  the second.

The canvas still sleeps at 0 Hz. A pending timer sets one wake for when it's due.

## Accessibility

`ZeroKitComponentHost` turns the component tree into `NSAccessibility` elements when a client first
asks, and at most once per scene. An element is the same object for as long as its part stays on
screen.

- Roles map as WebKit and Chromium map WAI-ARIA's to macOS. `Role.native` is the table.
- A part with no role and no label isn't an element; its children take its place. `isHidden` leaves
  out a part and everything in it.
- The name is `labelledBy`, then `label`, then, for roles such as buttons and options, the text inside.
  Those roles don't repeat that text as children, but do keep controls inside them.
- `controls` links to the part's element or, if it isn't one, to the elements inside it.
- A part drawn with `ui.textEditor` is a text field to VoiceOver whether it has focus or not. With the
  `combobox` role it's a combo box, and without an editor that role is a pop-up button.
- Asked to show a menu, a part passes it on to those around it, up to a context menu's area.
- A tree item can be opened and closed by VoiceOver. That focuses it and sends Right or Left.
- What AppKit has no attribute for (invalid, busy, read-only, "3 of 40", a menu item's or an option's
  check mark, shortcuts) is custom content.
- While a modal layer is open, only its content and the layers above it (`runtime.layers.scope`) are exposed.
- A list that keeps focus and moves `activeDescendant` reports that item as focused. A text field stays
  the focus itself, and its list posts a selection change.
- Changes of value, name, expansion, selection and layout are gathered for 0.1 s, then posted. Focus is
  posted with the next frame, announcements at once.

VoiceOver presses, increments, sets values, moves focus and runs custom actions through
`UIRuntime.accessibility(_:on:)`, so handlers see them as `.accessibility` events, source `.virtual`.

### Autocomplete

`api.value` is the text, which needn't be a suggestion. Its editor also selects what inline completion
filled in: `ui.textEditor(..., text: api.text, selection: api.completion) { api.setText($0) }`.

### Calendar and date picker

Dates are `PlainDate`s, with no time or time zone, and a value is a list: one date, or a range's two.
Render a `weekday` part per column of `api.weekdays` and a `day` part per date in `api.weeks`, keyed
by `date.description`, and draw each by `api.day(date)`. A date picker's calendar is
`picker.api.calendar`; render its parts inside the picker's `content`.

It shows one month at a time. There's no typing a date, month or year select, several dates, or limit
on a range's length.

### Drawer

A `drawer` is a dialog with `DrawerOptions.sheet`: its edge and snap points. Each frame it's mounted,
ask where the content goes and draw it there, with a backdrop dimmed by `api.progress`:

```swift
let frame = details.api.layout(size: CGSize(width: viewport.width, height: 280), in: CGRect(origin: .zero, size: viewport))
ui.floor(details.id) {
  ui.part(details.part(\.backdrop), frame: page) { … }
  ui.part(details.part(\.content), frame: frame, z: 1) { look in … }  // with a `handle` part in it
}
```

A drag on the handle or the content's empty space moves it, and a fling or a drag past its smallest
snap point dismisses it. A drag over a scroll area inside doesn't hand over to the drawer, and there's
no `modalAbove` or pushing back a drawer beneath.

### Avatar

`AvatarOptions.load` fetches and keeps the picture, and throws when it can't. The `image` part is
there once it has; drawing it is yours.

## What differs from UI SDK

- `UIHost` stands in for the DOM. There's no markup, CSS, SSR, hydration or form posting.
- `attrs` is `Semantics`: typed values with no attribute names.
- Parts are rendered every frame, so `present` and `semantics` are functions of state and nothing is
  patched. What a behavior measures is the frame its part was last rendered at.
- A floor is a portal: a popup is rendered where its trigger is, and lies over everything.
- Time is the runtime's (`host.now`, `after`, `onFrame`), so tests step it.
- `press` fires on release for the pointer and on key down for Return and Space.

## Check it

```sh
swift run ZeroKitUIGallery                      # a window
swift run ZeroKitUIGallery --check              # input and VoiceOver through a real canvas, as JSON
swift run ZeroKitUIGallery --snapshot out.png   # one frame at 2x
```

`--page controls|navigation|lists|canvas|popups|menus|actions|pickers|text` picks the page a window or snapshot shows. In a
snapshot, `--open` opens the Controls page's collapsible or the popups that can be open together, and
`--page popups --dialog` a dialog with a popover and a toast over it. On the Menus page it takes a name:
`--open menu|context|menubar|select|search|combobox|dialog`.

`--check` goes through every page, and exits 1 if anything fails.

Each page of the gallery is also an example of drawing its primitives. `--check` can't cover a finger
on a trackpad, which the display link paces, or what VoiceOver says.

## License

The kernel, behaviors and primitives are ported from [UI SDK](https://github.com/vercel-labs/ui) at
`8485a13`, Copyright 2026 Vercel, Inc., Apache License 2.0 (`LICENSE-UI-SDK`). Each ported file names
its source and says it was modified. The adapter, the host and the gallery are this project's own.
