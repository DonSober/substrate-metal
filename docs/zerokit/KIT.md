# ZeroKitComponents

Ready-made controls, and the pieces they're made of. Use the highest row that fits; they mix freely on one page.

| You want | Use |
| --- | --- |
| A control the kit has | `kit.button`, `kit.select`, … |
| It to look different everywhere, or in one place | `kit.theme`, `kit.themed` |
| A control or popup it hasn't got | `kit.row`, `column` or `stack`, with a `Style` and a primitive from `kit.keeper` |
| A drawing no style can make | `kit.box`, on its own or in one of those |
| An app with a design of its own | `ControlKeeper` and `Panels`, without `Kit`, as Substrate does |

The gallery's Components and More pages show every control.

## Kit

    let kit = Kit(ui: ui)              // one per window
    kit.render(ctx) {                  // between ui.begin and ui.end, or use kit.frame
      let save = kit.button("save", "Save", variant: .primary) { store.save() }
      kit.draw(save, in: frame)
    }

- Ask for each control every frame. It's kept by its id, and let go of in the first frame that doesn't ask.
  `keepsState: true` keeps it.
- Give a value as `Control(model, \.path)`, or `Control(value:onChange:)`. Either way the newest is used.
- A control comes back as a `Box`, so rows and columns are laid out as usual.
- What a popover or dialog holds is asked for only while it's open. It may have popups of its own, which open above it.
- `kit.theme.finish = .glass` turns trays, pills and panels to glass. `kit.theme.isLight` keeps a page light or dark whatever the window is.

`kit.otpInput(id, value, label:, groups: [3, 3])` takes a code. `kit.tagInput(id, tags, label:)` takes a list of tags, and
`kit.tokenInput` takes text with tokens in it. Their looks are `theme.codeSlot` and `theme.tag`.

It moves on the shared `MotionToken`s, so tuning one (`MotionLibrary.shared.set(…, for: MotionToken.morph)`) changes every control that does that job.

Change its looks in `kit.theme`: a `Style` for most controls (`$0.field = $0.field.with { $0.radius = 4 }`), the kind of `Tray` a button
uses, the text, the motion, and `house`, which draws what menus and dialogs lie on. The defaults are in `KitTokens`. A button that has to look different is a new `Tray.Kind`
and a new `ButtonVariant`, not numbers at the call.

For some of the page only, make the box inside `themed`. Its popups follow too:

    kit.themed(kit.segmented(…)) { $0.finish = .glass }

## Your own, on the kit

A control is a primitive's part, a style, and what's in it. No position is written. It comes back as a `Box`, so it goes wherever
the kit's do:

    extension Kit {
      func star(_ id: String, isOn: Control<Bool>) -> KitBox {
        row(.star, keeper.toggle(id, isOn.checked, label: "Star").part(\.root), isOn: isOn.start) {
          icon("star")
          label("Star")
        }
      }
    }

- `row`, `column` and `stack` (one over another, each `anchored`) take a [`Style`](STYLE.md#style), and `if` and `for` inside.
- Given a part, an element takes its input, and the style's states are the part's. Without one it takes the state of the
  element it's in, so a mark in a checkbox lights up as the checkbox does.
- `label`, `icon` and `paragraph` take the ink and text of what they're in. `spacer()` takes the room that's left.
- `grid(style, columns: 3) { … }` puts its children in equal columns, across and then down.
- `disclosure(id, label:) { trigger, isOpen in … } details: { … }` unrolls the details under the summary. Give `trigger` to the part that opens it.
- `progress(id, plays:, over:)` goes from 0 to 1 while something plays, and asks for frames only until it's done. Read it in a `box`.
- **Tab goes in the order things are drawn**, so put a sidebar before its page.
- For what a style can't draw, put a `box` among the others. `kit.around` has the state of the element it's in, as in the kit's switch.
- An element costs about what a kit button does: 3 µs in a release build, twice its bare shapes. `ZeroKitUIGallery --check`
  fails if that grows. For thousands of rows, draw only those on screen.

In a `box`:

- Draw with `write`, `drawButton`, `drawRing`, `drawHouse`, `color` and `theme`, so it changes with the theme.
- `eased(id, to:, preset)` is a value that moves, kept by its id.
- `attached(trigger) { … }` draws something after a box. In it, `popup(…)` gives any primitive that opens a house to put a box in, and `list(…)` one with rows. They lie above whatever is open.
- `kit.box(tray, controls:)` is a `Tray` among the boxes.

The gallery's More page has a control, a popup and a themed part made this way.

## Seeing what's there

Give a kit an `ElementTree` and each frame reports its elements: what each is, where, which `Style` or `ButtonStyle` it has, its part and what's in it.

    let tree = ElementTree()
    kit.tree = tree
    tree.path(at: point)     // what's under it, outermost first, floating things over the page
    tree.path(to: id)

With `StyleLibrary`, that's all an inspector needs, and no control has code for it. With no tree set, a frame costs what it did. Your own `kit.box` is a
`.drawing` unless you say more: `box(size, as: .control("Dial"), part: dial.part(\.root))`. Rows of a menu and pills of a tray aren't in it, and
neither is what's drawn without a kit.

## ControlKeeper

In `ZeroKitUIAdapter`. `Kit`, a tray's `ElementButtons` and Substrate all keep their controls in one.

    let keeper = ControlKeeper(ui)
    let layout = keeper.segmented("layout", items, Control(model, \.layout), label: "Layout")
    ui.part(layout.part(\.item, key), frame: frame) { look in … }

It returns the ZeroKitUI primitive, so render and draw its parts as `UI.md` says.

- Call `sweep()` after drawing to let go of what wasn't asked for. Without it everything is kept, so `remove` what you drop, or
  call `sweep(unusedFor:)` now and then.
- Where ids keep coming, like the rows of a list that scrolls, set `room`: past that many, those not asked for in the last
  frame go. One that keeps something of its own, like where it's scrolled to, takes `staysKept: true`.
- One id is one kind of control. Asking for another kind under it makes a new one and loses the state.
- For a primitive with no method here, call `keep`. In its `options`, reach closures and values only through `Latest`:
  one captured directly stays the first one.

## Panels

`PanelLayout` measures rows, `PanelMotion` holds what moves, `PanelScene` draws. They take sizes and lettering from a
`PanelStyle` and shapes and colours from a `PanelLook`. Substrate's are in `SubstrateCore/Scene/MenuScene.swift`.

## Check it

`ZeroKitUIGallery --check` plays input through every control. It also checks that values and actions are the newest, and that a popup inside a
popover or dialog is drawn above it and can be pressed.
