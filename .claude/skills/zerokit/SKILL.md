---
name: zerokit
description: Work on Substrate's Metal drawing and the ZeroKit layer under it (Sources/ZeroKitCore, Sources/ZeroKitStyle, Sources/ZeroKitMac). Use when adding or changing how something is drawn on the canvas (scenes, text, glass, shaders, motion, scroll input), when ZeroKit seems to lack a shape or effect, or when verifying a UI change with --agent-inspect or snapshots. For a control or anything a person operates (buttons, dialogs, lists, fields, tabs), start from the table in AGENTS.md: ZeroKitUI probably has it.
---

# ZeroKit in Substrate

ZeroKit is copied in and owned, like shadcn/ui for Metal: it is this app's code, not a dependency.
When it lacks something to draw with (a blend mode, a font weight, a shape, a shader path), **build it
in ZeroKit** and record it in `docs/zerokit/CHANGES.md`. Don't work around it in the app,
and don't describe a gap as "something ZeroKit can't do".

A control is another matter. Its behavior (keyboard, focus, selection, popups, VoiceOver) comes from
`Sources/ZeroKitUI`, and only its looks are drawn here. The table in `AGENTS.md` says which primitive to
use, and `docs/zerokit/UI.md` how to render one.

Before building a new UI element, ask which reference to follow: the SolidJS app
(`~/App Development/Solid/Substrate`) or the AppKit app (`~/App Development/macOS/AppKit/Substrate`).

## Where things are

Read the source; it is the documentation.

- App: `Sources/Substrate` (window, launch options, snapshots, `--agent-inspect`), `Sources/SubstrateCore`
  (page, scenes, layout, motion, theme), `Sources/ZeroKitMotion` (springs, tweens).
- The playground, and how to add a component (`Sources/SubstrateCore/Tooling/Stories`) or a control to it: `docs/PLAYGROUND.md`
- Host view, its window and layers, and its state: `Sources/ZeroKitMac/ZeroKitCanvasView.swift`
- Live resize, the display link, going idle and drawing a frame: `Sources/ZeroKitMac/ZeroKitCanvasView+Frames.swift`
- IME, the text commands and the Edit menu's actions: `Sources/ZeroKitMac/ZeroKitCanvasView+TextInput.swift`
- Pointer, right button, pinch, keys and `performKeyEquivalent`: `Sources/ZeroKitMac/ZeroKitCanvasView+Input.swift`
- Scrolling from events to frames, and the scroll axis lock: `Sources/ZeroKitMac/CanvasScroll.swift`
- Which buttons and keys are down between events: `Sources/ZeroKitMac/CanvasHeld.swift`
- How far each frame steps, when one is owed, and the frame rate: `Sources/ZeroKitMac/CanvasFrameClock.swift`
- The display link, the caret's blink, and when the canvas rests and gives memory back: `Sources/ZeroKitMac/CanvasLoop.swift`
- Controller protocol: `Sources/ZeroKitMac/ZeroKitPageController.swift`
- Accessibility bridge: `Sources/ZeroKitMac/ZeroKitAccessibilityBridge.swift`
- Behind-window glass: `Sources/ZeroKitMac/ZeroKitBehindWindowBackdrop.swift`
- Frame graph, draw calls, `HitRegion`, `GlyphVibrancy`, `diagnoseClick`: `Sources/ZeroKitCore/Compositor/RenderContext.swift`
- Passes, pipelines, binary archive, precompiled-library load: `Sources/ZeroKitCore/Compositor/Compositor.swift`
- All MSL: `Sources/ZeroKitCore/Shaders/ZeroKitShaders.swift`; its precompiled form: `ZeroKitCompiledShaders.swift`
- Glyph and SF Symbol atlas, `FontRole`: `Sources/ZeroKitCore/Typography/GlyphAtlas.swift`; Geist (static
  faces plus the variable face for in-between weights such as `.book` = 450): `GeistFonts.swift`
- Text over several lines, `Paragraph` and `TextWrap`, drawn with `ctx.drawParagraph`: `Sources/ZeroKitCore/Typography/Paragraph.swift`.
  How `pretty` picks its lines, and the settings to tune: `LineSearch.swift` there. Never wrap text yourself. One line is `drawText`
- Rows, columns and stacks that fit what's in them, text included: `Box` in `Sources/ZeroKitUIAdapter/Box.swift`
- Tokens, colours, text styles, looks per state, trays and pills, and the surfaces under them (`Surface`):
  `Sources/ZeroKitStyle`, `docs/zerokit/STYLE.md`. Substrate's own values: `Sources/SubstrateCore/Tokens`, `Scene/TrayKind.swift`, `Scene/Chrome.swift`
- Scroll input: `Sources/ZeroKitCore/Input/ScrollResampler.swift`, `MomentumFriction.swift`
- Controls: `Sources/ZeroKitUI/Primitives`, listed in `AGENTS.md`; the renderer that draws their parts: `Sources/ZeroKitUIAdapter`
- Ready-made controls, pieces to make your own of, controls kept by id (`ControlKeeper`), and menu panels: `docs/zerokit/KIT.md`
- `textEditor`, which ZeroKitUI's fields draw with through `ui.textEditor`: `Sources/ZeroKitCore/Primitives/UIPrimitives.swift`
- What differs from upstream ZeroKit, and why: `docs/zerokit/CHANGES.md`

Colours are Display P3 (the layer, atlas and textures are P3). Write them in OKLCH through
`DisplayColor` (`Sources/ZeroKitStyle/DisplayColor.swift`), which maps into P3 with
CSS Color 4 gamut mapping.

## After editing a shader

The shaders ship precompiled. After any change to `ZeroKitShaders.swift`, run
`tools/compile-metallib.sh` (needs Xcode's Metal Toolchain: `xcodebuild -downloadComponent MetalToolchain`).
`ShaderTests.testPrecompiledShadersAreCurrent` fails while the metallib is stale; at run time a
stale one silently falls back to compiling the MSL at launch (about 120 ms and 11 MB).

## Verify, don't guess

`tools/check.sh` runs everything below that can pass or fail, and says what to fix.

**`--agent-inspect`** renders the page headless, runs actions, and prints JSON: every hit region
(ID, role, rect, z-order), the NSAccessibility tree, frame metrics, and invariant checks.

```sh
swift build
.build/debug/Substrate --agent-inspect --assert-invariants --screenshot /tmp/shot.png \
  --actions '[{"op":"click","id":"toolbar.layout.1"},{"op":"step","frames":60},
              {"op":"click","id":"search"},{"op":"type","text":"inv"}]'
```

The ops are `step`, `hover`, `click`, `diagnose_click`, `drag`, `scroll`, `swipe`, `type`, `key`, `keyup`, `change`,
`resize` and `record`. They're documented at the top of `Sources/Substrate/App/AgentInspect.swift`.
It also takes the snapshot options `--size`, `--buttons web|glass`, `--scroll`, `--change`,
`--pointer` and `--at`. The same thing is exposed over MCP as `zerokit_inspect` and `zerokit_diagnose_click` (`tools/zerokit-mcp.py`,
registered in `.mcp.json`).

**Snapshots** compare pixels: `.build/debug/Substrate --snapshot out.png [--change month] [--at 300]
[--pointer x,y] [--click x,y] [--type text]` renders one frame at 2x on the reference clock
(Dec 20, 2026 12:00), stepped at 1/120 s like the web harness. For refactors, render a set before
and after and require zero differing pixels.

**Glass follows `isLightMode`, the page doesn't.** Substrate's theme is light only, but every glass
shader picks its dark or light material from the canvas's `isLightMode`. `makeCanvas`
(`main.swift`) pins it light for the window, `--snapshot` and `--agent-inspect` alike; the window
is also `.aqua`. Off screen a canvas has no effective appearance and the flag starts dark, so
before it was pinned, snapshots drew dark glass over the light page whenever the system was in
Dark mode (measured: 0.49 vs 0.97 inside the open period select). If glass looks darker in one
render than another, check that flag before the shader. The window's key/active state doesn't
reach the glass shaders.

## Invariants

Breaking these causes dropped frames, resize jitter, leaks or broken macOS behaviour:

1. **No AppKit in `ZeroKitCore`.** Layout, physics, text state, shaders and rendering are Swift +
   Metal + CoreText. `NSView`/`NSEvent`/`NSAccessibility` stay in `ZeroKitMac`.
2. **Synchronous live resize.** During `inLiveResize`, `presentsWithTransaction = true` and submit
   inside a `CATransaction`. Never switch to async presentation mid-drag.
3. **256 px bucketed offscreen targets** so resizing allocates no textures per frame.
4. **True 0 Hz idle.** Pause the display link when nothing is dirty or animating, settle the caret
   blink, mark offscreen and atlas textures volatile when idle, and call `atlas.beginFrame()` each frame.
5. **No per-frame glyph allocations while animating.** Keep a symbol's `pointSize` fixed and scale it on the GPU.
6. **`.rgba16Float` NaN trap.** Sanitize with `isfinite` before writing; one NaN poisons the blur pyramid.
7. **One shared glass pyramid per frame**, with every glass surface in one instanced pass.
8. **Vibrant text over glass** via `GlyphVibrancy` (add in dark mode, reverse-subtract in light).
9. **Straight-alpha Porter-Duff borders.** Never `max(alpha, borderAlpha)`.
10. **Precompiled metallib, lazy PSOs, `MTLBinaryArchive`.** No MSL compile on the main thread at launch.
11. **Trackpad gestures.** Keep the axis lock across `.ended` → momentum, ignore momentum for
    discrete swipe actions, propagate `.cancelled` without committing, and never synthesize a
    zero-delta sample on `.ended`.
12. **⌘ shortcuts in `performKeyEquivalent`.** For IME, `selectedRange()` never returns `NSNotFound`,
    and Escape cancels marked text.
13. **Lazy, non-mutating accessibility.** Build the AX tree on demand, cache it per scene
    generation, and sync with `super.setAccessibilityValue`.

`references/metal-invariants.md` has the exact formulas (resize, glass optics, idle memory).
