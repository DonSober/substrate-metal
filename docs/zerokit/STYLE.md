# ZeroKitStyle

How an app gives its controls their looks. ZeroKitUI says what a control is doing, ZeroKitCore draws shapes, and this sits
between them. It has no app's values in it: each app declares its own.

| You need | Use | CSS has |
| --- | --- | --- |
| A size you can tune and save | `Token` | a custom property |
| A colour, in OKLCH | `ColorToken` | a custom property |
| A weight and size, with `.strong` and `.tabular` | `TextToken`, or a plain `TextStyle` | `font` |
| Every colour value there is, a few hues at set strengths | `Palette` of `Swatch`es | `--black-60` |
| What a colour is for, by name | `ColorRole`, which takes one of the palette's | `color: var(--data-text-primary)` |
| An element's looks and layout under one name, hover and the rest included | `Style` | a class |
| Hover, press, focus, on and dimmed as values you tune and save | `StateStyle` | |
| A row of controls | `Tray` of `Box<Element>` | a flex container |
| A new sort of tray and pill | `Tray.Kind` | |
| One shape or label, drawn by hand | `Surface` | |

## Style

Name a look once, and use it on any element (see [KIT.md](KIT.md) for elements):

```swift
extension Style {
  static let chip = Style("chip") {
    $0.padding(x: 10, y: 0)
    $0.gap = 6
    $0.height = 26
    $0.radius = .round
    $0.fill = .surface
    $0.border = .border
    $0.hover { $0.fill = .subtle }
    $0.pressed { $0.scale = 0.96 }
    $0.on { $0.fill = .accent; $0.ink = .white }
    $0.when([.on, .hover]) { $0.fill = Paint(Design.accentDark) }
  }
  static let bigChip = chip.with("bigChip") { $0.height = 34 }
}
```

- A state sets only what it changes, and fades in and out by itself. They go over each other in the order on, hover, pressed, focused,
  invalid, disabled, away, then `when` of several. `away` is how something that opens looks before it's there and as it leaves.
- A size is a number or `Size(token)`. A colour is a `Paint`: one of the palette's by name, `Paint(token)`, `Paint(0x19191b)`, or your own. Each is read as it's drawn.
- `ringIsInside` draws the focus ring inside the edge. Use it for rows that touch, where the next one would cover a ring outside.
- `tune(states)` lays a `StateStyle` over it, for states you tune in a panel.
- **Make one once, as a `static let`, and name it after itself.** Made in a frame, it's allocated in every frame. Without a name it can't
  be changed while the app runs. A test fails if the two differ. A function that makes styles takes the name and `line: Int = #line` and passes them on.
- It isn't CSS. There are no selectors: an element looks as the style you give it, and only `ink` and `text` pass down.
- From another module, read `style.layout` or `settled`, not `draft`, which copies all of it.

### Changing one while the app runs

`StyleLibrary.shared` knows every named style that's been used, and changes any of them. The next frame shows it, once something asks for one:

```swift
let library = StyleLibrary.shared, chip = library.style(named: "Design.chip")!     // the file's name, then its own
for property in StyleProperty.allCases { chip.value(property, in: .hover) }          // nil: hover leaves it as it was
library.set(.size(Size(Design.height)), .height, of: chip)                           // a token
library.set(.paint(Paint(0x7dcf9f)), .fill, in: .hover, of: chip)                    // a value of its own
library.set(.unset, .border, of: chip)                                               // none, though the code has one
library.reset(chip)
```

- A style made `with` a change follows the one it's made from: give `chip` other corners and `bigChip` has them too.
- `changes` is all of it, and `restore` puts an earlier one back, for undo. `encoded` and `load` are the file, which holds only what's been
  changed. `load` gives back what it couldn't use, like a token that's gone.
- `saved` is what the file has, and `save(to:)` writes it, so `changes != saved` says there's something to save. `style.written(property)` is what the
  code says, whatever has been changed. `StyleValue`s compare as they'd be saved.
- A saved change goes by the style's name. Rename the style or its file, and what was saved for it stays in the file and does nothing:
  rename it there too. `load` can't say which those are, since a style is known only once it's been used. Substrate's tests check its
  file against the sources.
- `glass`, `background` and `wash` are code, so they aren't properties. `tunedStates` has tokens of its own.

## A whole example

In `Package.swift`, depend on this repository and its `ZeroKit` product. This is everything the app writes but its window:

```swift
import ZeroKit

/// This app's values. Each falls back to what's written here until `design.json` has one.
enum Design {
  static let height = Token("bar.height", "Bar height", 36, 24...60, help: "How tall a bar of buttons is.")
  static let padding = Token("bar.pillPadding", "Pill padding", 12, 4...24, help: "The space beside a pill's text.")
  static let gap = Token("bar.gap", "Gap", 4, 0...12, help: "The space between pills.")
  static let ink = ColorToken("color.ink", "Ink", 0.3, 0.09, 280, help: "Text, icons and lines.")
  static let all = [height, padding, gap] + ink.parts
  static let file = TokenFile(URL(fileURLWithPath: "…/design.json"))

  /// Raised: how a button looks in each state. What a state leaves out follows Rest.
  static let button = StateStyle("bar.button", "Button", ink: .value(0.8), [.shade, .ink, .size],
                                 [.hover: [.shade: 0.06, .ink: 1], .pressed: [.shade: 0.16, .size: 0.94]])
}

extension Tray.Kind {
  static let bar = Tray.Kind(
    "bar", height: Design.height.cg, padding: 4, pillHeight: Design.height.cg - 8, pillPadding: Design.padding.cg, gap: Design.gap.cg,
    text: TextStyle(.medium, 13), style: Design.button,
    ink: { _ in Design.ink.value }, wash: { _ in .init(dark: Design.ink.value) },
    tray: { drawing, frame in
      var fill = Design.ink.value
      fill.w = 0.06
      Surface.tray(drawing.ctx, frame, radius: 12, fill: fill, hairline: .init(fill), opacity: drawing.opacity, layer: drawing.layer)
    },
    pills: { drawing, pills in
      for pill in pills {
        Surface.pill(drawing.ctx, pill.frame, fill: SIMD4(1, 1, 1, 1), hairline: .init(SIMD4(0, 0, 0, 0.1), width: 0.5),
                     opacity: drawing.opacity * pill.opacity, layer: drawing.layer)
      }
    })
}

@MainActor
final class Page: ZeroKitUIPage {
  let ui = ZeroKitRenderer()
  var log: [String] = []
  lazy var buttons = ElementButtons(ui) { [unowned self] in log.append($0) }

  func buildScene(ctx: RenderContext, viewportPt: CGSize, scale: Float, isLightMode: Bool, hoveredID: String?, focusedID: String?,
                  pointerPt: CGPoint?) {
    ui.begin(ctx, pointer: pointerPt)
    ctx.addRect(CGRect(origin: .zero, size: viewportPt), fill: ctx.palette.canvasBg)
    let bar = Tray([.group([
      .pill("Week", ctx.atlas, id: "week", label: "Week", in: .bar),
      .pill("Month", ctx.atlas, id: "month", label: "Month", in: .bar),
      .pill("Year", ctx.atlas, id: "year", label: "Year", in: .bar),
      .pill(Symbol("plus", size: 12), id: "add", label: "Add", in: .bar),
    ], in: .bar)], kind: .bar)
    bar.draw(ctx, in: CGRect(origin: CGPoint(x: 24, y: 20), size: bar.size), controls: buttons)
    ui.end()
  }

  // The parts take none of these, and this page has nothing else for them.
  func handlePinch(magnificationDelta: Float, phase: NSEvent.Phase, timestamp: Double) {}
  func handleKeyUp(_ event: KeyEvent) {}
  func handleTextInputSubmit() {}
}
```

`TokenLibrary.shared` holds the values. `try load(Design.file)` once at launch, before the first frame. `set(44, for: Design.height)`
changes one, and the next frame shows it. `try save(Design.all, to: Design.file.url)` writes them. With no file yet, everything is at its fallback.

## Rules

- **Read a token when you draw.** `static let tall = Design.height.value` keeps the old number. A `Tray.Kind`'s sizes and text
  can be written plainly, as above: they're read again each time.
- **Say the kind twice**: to the tray, and to each element (`in: .bar`), which is measured before it's in one. Leaving it out
  means `.plain`, a kind in the palette's colours for before you've designed one. A debug build stops if the two differ. Once an
  app has a usual kind, give it shorthands without `in`, as Substrate does in `Scene/TrayKind.swift`.
- **An element with an id and a label is a button.** `ElementButtons` gives it press, keyboard, focus ring and VoiceOver. An
  app that keeps its controls itself conforms to `ElementControls`: two calls. With no `controls`, a tray is only a picture.
- **A state sets only what it changes.** The rest follows Rest. To hold one for a snapshot: `ui.hold(.hover, on: buttons.part("week"))`.
- **A state can follow a value by name**: `.hover: [.ink: .role(…)]`, `.pressed: [.size: .token(…)]`. Tuning the state gives it a number of its own.
- **Flat or glass** is the `Finish` you draw a tray with; its kind's closures draw both. `pills` gets all of them at once,
  because near pieces of glass lean into each other: hand them to `Surface.glassPills`. A `GlassStyle` that names a colour
  finds it with the `colors` you pass.
- **`place(in:)` gives each element's frame** by its id, for a primitive with parts of its own. An id that isn't there stops a debug build.
- Give every `Token` a name of its own, and keep a list of all of them to save. A `StateStyle`'s are its `tokens`.

Why trays are made this way, and what they can't do: [TRAY.md](../TRAY.md). Tuning Substrate's values: [PLAYGROUND.md](../PLAYGROUND.md).
