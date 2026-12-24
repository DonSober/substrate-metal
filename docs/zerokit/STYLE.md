# ZeroKitStyle

How an app gives its controls their looks. ZeroKitUI says what a control is doing, ZeroKitCore draws shapes, and this sits
between them. It has no app's values in it: each app declares its own.

| You need | Use | CSS has |
| --- | --- | --- |
| A size you can tune and save | `Token` | a custom property |
| A colour, in OKLCH | `ColorToken` | a custom property |
| A weight, size and letter spacing | `TextToken`, or a plain `TextStyle` | `font`, `letter-spacing` |
| How strong an ink some text takes, by name | `InkUse`, from the app's `InkSet` | `color: var(…)` |
| A look for hover, press, focus, on and dimmed | `StateStyle` | `:hover`, `:active`, … |
| A row of controls | `Tray` of `Box<Element>` | a flex container |
| A new sort of tray and pill | `Tray.Kind` | a class |
| One shape or label, drawn by hand | `Surface` | |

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
- **Flat or glass** is the `Finish` you draw a tray with; its kind's closures draw both. `pills` gets all of them at once,
  because near pieces of glass lean into each other: hand them to `Surface.glassPills`. A `GlassStyle` that names a colour
  finds it with the `colors` you pass.
- **`place(in:)` gives each element's frame** by its id, for a primitive with parts of its own. An id that isn't there stops a debug build.
- Give every `Token` a name of its own, and keep a list of all of them to save. A `StateStyle`'s are its `tokens`.

Why trays are made this way, and what they can't do: [TRAY.md](../TRAY.md). Tuning Substrate's values: [PLAYGROUND.md](../PLAYGROUND.md).
