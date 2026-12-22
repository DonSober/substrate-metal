# ZeroKitUI

ZeroKitUI separates what a component does from how it looks, as UI SDK does. A component is plain
Swift: state, named parts, and how each part answers input. ZeroKit draws the parts and sends the
input. VoiceOver reads the same tree of parts that answers clicks and Tab.

| Layer | Where | What it holds | Imports |
| --- | --- | --- | --- |
| Kernel | `ZeroKitUI/Kernel` | Stores, changes, slots, parts, layers, input, `UIRuntime` | Foundation, CoreGraphics |
| Behaviors | `ZeroKitUI` | One interaction each, usable without a primitive | the kernel |
| Primitives | `ZeroKitUI` | Behaviors combined into a component with `definePrimitive` | the kernel, behaviors |
| Adapter | `ZeroKitUIAdapter` | `ZeroKitRenderer`: render parts, translate input, keep time | ZeroKitCore |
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

- `Control(initial:)` lets the component keep the value; `Control(value:onChange:)` means its owner does.
  Change values with `context.change`, never by writing state, so `onChange` can cancel.
- A handler returns whether it took the event. One it didn't take goes to the part around it.
- Taking a pointer's `.down` captures it until `.up` or `.cancel`. `press` covers clicks, Return,
  Space and VoiceOver at once.
- `bind` runs when a part appears, with its frame known. It returns what to undo when it leaves.

## Render it

The page controller owns a `ZeroKitRenderer` and one instance of each component.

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
- `clip` applies to a part and everything in it. Render a popup outside the clip, with a higher `z`.
- Give virtualized items their index or ID as `key`, and set `position` and `setSize`.
- `z` orders hits and VoiceOver, not drawing. Draw popups in a higher `RenderLayer` too.

Forward the canvas's calls, a line each, and return their results. The full list is at the top of
`ZeroKitRenderer+Input.swift`; `ZeroKitUIGallery/GalleryPage.swift` is a complete controller.
`componentRuntime` is the one that lets the canvas in on it:

```swift
var componentRuntime: UIRuntime? { ui.runtime }
```

Text fields use the canvas's own text input. Return an `ActiveTextInputContext` whose `id` is the
part's `ref.description` while `runtime.focused` is that part, and pass `readActiveTextEditor()` to
`ui.key(_:editing:)`, so typing, Space and Return reach the editor.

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
- What AppKit has no attribute for (invalid, busy, read-only, "3 of 40", a menu item's check mark,
  shortcuts) is custom content.
- While a modal layer is open, only its content and the layers above it (`runtime.layers.scope`) are exposed.
- A list that keeps focus and moves `activeDescendant` reports that item as focused. A text field stays
  the focus itself, and its list posts a selection change.
- Changes of value, name, expansion, selection and layout are gathered for 0.1 s, then posted. Focus is
  posted with the next frame, announcements at once.

VoiceOver presses, increments, sets values, moves focus and runs custom actions through
`UIRuntime.accessibility(_:on:)`, so handlers see them as `.accessibility` events, source `.virtual`.

## What differs from UI SDK

- `UIHost` stands in for the DOM. There's no markup, CSS, SSR, hydration or form posting.
- `attrs` is `Semantics`: typed values with no attribute names.
- Parts are rendered every frame, so `present` and `semantics` are functions of state and nothing is
  patched. What a behavior measures is the frame its part was last rendered at.
- Popups needn't be portaled for stacking, only to escape a clip.
- Time is the runtime's (`host.now`, `after`, `onFrame`), so tests step it.
- `press` fires on release for the pointer and on key down for Return and Space.

## Check it

```sh
swift run ZeroKitUIGallery                      # a window
swift run ZeroKitUIGallery --check              # input and VoiceOver through a real canvas, as JSON
swift run ZeroKitUIGallery --snapshot out.png   # one frame at 2x; --open opens the panel and dialog
```

`--check` exits 1 if anything fails.

## License

The kernel, behaviors and primitives are ported from [UI SDK](https://github.com/vercel-labs/ui) at
`8485a13`, Copyright 2026 Vercel, Inc., Apache License 2.0 (`LICENSE-UI-SDK`). Each ported file names
its source and says it was modified. The adapter, the host and the gallery are this project's own.
