# ZeroKitComponents

Ready-made controls, in three layers. Use the highest one that fits.

| Layer | What it gives | Use it when |
| --- | --- | --- |
| `Kit` | A control, drawn | The kit's looks, or a `Theme` of them, will do |
| `ControlKeeper` | Its behaviour, undrawn | The app has a design of its own, as Substrate does |
| `Panels` | Rows in a panel that grows out of a button | You draw a menu or list yourself |

The gallery's Components and More pages show every control.

## Kit

    let kit = Kit(ui: ui)              // one per window
    kit.render(ctx, viewport: size) {  // between ui.begin and ui.end, or use kit.frame
      let save = kit.button("save", "Save", variant: .primary) { store.save() }
      kit.draw(save, in: frame)
    }

- Ask for each control every frame. It's kept by its id, and let go of in the first frame that doesn't ask.
  `keepsState: true` keeps it.
- Give a value as `Control(model, \.path)`, or `Control(value:onChange:)`. Either way the newest is used.
- A control comes back as a `Box`, so rows and columns are laid out as usual.
- What a popover or dialog holds is asked for only while it's open. It may have popups of its own, which open above it.
- `kit.finish = .glass` turns trays, pills and panels to glass.

Change its looks in `kit.theme`: the kind of `Tray` a button uses, the sizes, the text, the motion, and `house`, which draws what
menus and dialogs lie on. The defaults are in `KitTokens`. A button that has to look different is a new `Tray.Kind`
and a new `ButtonVariant`, not numbers at the call.

## ControlKeeper

    let keeper = ControlKeeper(ui)
    let layout = keeper.segmented("layout", items, Control(model, \.layout), label: "Layout")
    ui.part(layout.part(\.item, key), frame: frame) { look in … }

It returns the ZeroKitUI primitive, so render and draw its parts as `UI.md` says.

- Call `sweep()` after drawing to let go of what wasn't asked for. Without it everything is kept, so `remove` what you drop.
- One id is one kind of control. Asking for another kind under it makes a new one and loses the state.
- For a primitive with no method here, call `keep`. In its `options`, reach closures and values only through `Latest`:
  one captured directly stays the first one.

## Panels

`PanelLayout` measures rows, `PanelMotion` holds what moves, `PanelScene` draws. They take sizes and lettering from a
`PanelStyle` and shapes and colours from a `PanelLook`. Substrate's are in `SubstrateCore/Scene/MenuScene.swift`.

## Check it

`ZeroKitUIGallery --check` plays input through every control. It also checks that values and actions are the newest, and that a popup inside a
popover or dialog is drawn above it and can be pressed.
