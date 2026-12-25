# ZeroKitComponents

Ready-made controls, and the pieces they're made of. Use the highest row that fits; they mix freely on one page.

| You want | Use |
| --- | --- |
| A control the kit has | `kit.button`, `kit.select`, … |
| It to look different everywhere, or in one place | `kit.theme`, `kit.themed` |
| A control or popup it hasn't got | `kit.box`, with a primitive from `kit.keeper` |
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
- `kit.theme.finish = .glass` turns trays, pills and panels to glass.

Change its looks in `kit.theme`: the kind of `Tray` a button uses, the sizes, the text, the motion, and `house`, which draws what
menus and dialogs lie on. The defaults are in `KitTokens`. A button that has to look different is a new `Tray.Kind`
and a new `ButtonVariant`, not numbers at the call.

For some of the page only, make the box inside `themed`. Its popups follow too:

    kit.themed(kit.segmented(…)) { $0.finish = .glass }

## Your own, on the kit

A control is a primitive, a size and a drawing. It comes back as a `Box`, so it goes wherever the kit's do:

    extension Kit {
      func star(_ id: String, isOn: Control<Bool>) -> KitBox {
        let star = keeper.toggle(id, isOn.checked, label: "Star")
        return box(CGSize(width: 26, height: 26)) { [self] ctx, frame in
          ui.part(star.part(\.root), frame: frame) { look in … }
        }
      }
    }

- Draw with `write`, `drawButton`, `drawWell`, `drawRing`, `drawHouse`, `color` and `theme`, so it changes with the theme.
- `eased(id, to:, preset)` is a value that moves, kept by its id.
- `popup(…)` gives any primitive that opens a house to put a box in, and `list(…)` one with rows. Call them right after you
  draw the trigger. They lie above whatever is open.
- `kit.box(tray, controls:)` is a `Tray` among the boxes.

The gallery's More page has a control, a popup and a themed part made this way.

## ControlKeeper

In `ZeroKitUIAdapter`. `Kit`, a tray's `ElementButtons` and Substrate all keep their controls in one.

    let keeper = ControlKeeper(ui)
    let layout = keeper.segmented("layout", items, Control(model, \.layout), label: "Layout")
    ui.part(layout.part(\.item, key), frame: frame) { look in … }

It returns the ZeroKitUI primitive, so render and draw its parts as `UI.md` says.

- Call `sweep()` after drawing to let go of what wasn't asked for. Without it everything is kept, so `remove` what you drop, or
  call `sweep(unusedFor:)` now and then.
- One id is one kind of control. Asking for another kind under it makes a new one and loses the state.
- For a primitive with no method here, call `keep`. In its `options`, reach closures and values only through `Latest`:
  one captured directly stays the first one.

## Panels

`PanelLayout` measures rows, `PanelMotion` holds what moves, `PanelScene` draws. They take sizes and lettering from a
`PanelStyle` and shapes and colours from a `PanelLook`. Substrate's are in `SubstrateCore/Scene/MenuScene.swift`.

## Check it

`ZeroKitUIGallery --check` plays input through every control. It also checks that values and actions are the newest, and that a popup inside a
popover or dialog is drawn above it and can be pressed.
