# ZeroKit in Substrate

ZeroKit v0.1 (MIT, see `LICENSE`) was copied from https://github.com/OskarGroth/ZeroKit at commit
899a888209b6b6df86fd5c227afd680d04ea5e5f: `Sources/ZeroKitCore` and `Sources/ZeroKitMac`, plus
`tools/compile-metallib.sh`, `tools/zerokit-mcp.py` (adapted) and the `zerokit` agent skill
(`.claude/skills/zerokit`). It's Substrate's code now: when the app needs a primitive ZeroKit
doesn't have, build it here. This file records how it differs from upstream; paths below are
relative to `Sources/`.

## Changes

1. `ZeroKitCore/Typography/GeistFonts.swift` (new): registers bundled Geist and Geist Mono TTFs for
   the process and resolves PostScript names.
2. `GlyphAtlas.font(role:sizePt:)`: uses Geist for every role when registered (mono roles use
   GeistMono; serif falls back to Geist Medium). Falls back to the system font otherwise.
3. `RenderContext.textEditor(...)`: new `leadingInsetPt` (default 0), the mirror of
   `trailingInsetPt`, so a field can keep an icon inside its own glass (Substrate's search field).

4. `TextFeatures` (new, `GlyphAtlas.swift`): per-call tracking (CoreText tracking, which keeps
   the font's kerning) and tabular figures (OpenType `tnum`). `measureWidth`, `shapeLine` and
   `RenderContext.drawText` take `features:` (default `.none`) and cache by it. The web sets
   letter-spacing per style, not per size, so this is per call. Truncation (`maxWidthPt`) still
   measures without features.
5. `GeistFonts.isRegistered` is `nonisolated(unsafe)`: written once at launch, read after. Registering again (the "already registered" error) keeps it true: it is set from whether Geist resolves.
6. `RenderContext.withClip(_:_:)`: a scoped rectangular clip that every draw (through `toClipPx`)
   and every registered hit region inside it is intersected with, so a scrolling panel clips its
   content without passing `clipPt` to each call.
7. Gradient mode 4 (`gradientAxis: 4`) in the UI shader: CSS's `linear-gradient(45deg, …)`, from
   the bottom-left corner (`fill`) to the top-right (`fillBottom`). Modes 0 to 3 are unchanged:
   0 vertical, 1 horizontal, 2 top-left to bottom-right.

Still to add in this milestone: per-corner radii (the pager's 4 pt inner corners), rounded clips,
blur on small groups.

8. **Crisp borders.** The generic rect shader's border mask gave half coverage to the pixel just
   inside a hairline, so every 1-device-pixel border bled into a second pixel. It is now the box-
   filter coverage of the band `d >= -borderW` over the pixel's footprint (`Shaders/ZeroKitShaders.swift`).
9. **Shadows clipped to their box.** `addSoftShadow(clipsToShape: true)` leaves out the shadow under
   the box that casts it, as CSS draws an outer `box-shadow`, so a translucent box doesn't show its
   own shadow through it; `offsetXPt` offsets it sideways (the shader reads it from `params1.z`).
10. **Circular corners.** `sdRoundedRect` drew an Apple superellipse (n = 3.6) for any corner short of
    a capsule, which reads markedly squarer than CSS's `border-radius` at the same radius. It now
    draws exact circular arcs; `continuous: true` still asks for the superellipse path.
11. **Per-corner radii.** `addRect(cornerRadiiPt:)` takes four circular radii (top-left, top-right,
    bottom-right, bottom-left), as a four-value CSS `border-radius`; the generic rect shader reads
    them from `params4` (`sdRoundedRect4`). Substrate's header tab rounds out at the row's ends.
12. **Half turns.** The vertex shaders applied a rigid-body rotation only when its sine was non-zero,
    so a turn of exactly π (sine ≈ 0, cosine −1) drew unrotated. They now also rotate when the
    cosine is below 1.
13. **Glyph blur.** `drawSymbol(blurPt:)` blurs a monochrome symbol as CSS `filter: blur()` does
    (the value is the Gaussian's standard deviation). The quad grows by three sigmas; the glyph
    fragment shader sums a 13 × 13 Gaussian grid over the atlas, clamped to the glyph's own cell.
14. **Glyph bands.** `withGlyphBand(topPt:bottomPt:featherPt:_:)` shows the glyphs drawn inside it
    only between two heights, fading over `featherPt` at each edge: CSS's clipped line with a mask
    gradient, as Substrate's letter morph draws it. The glyph fragment shader moved its shading into
    `glyphShade` and applies the band after it.
15. **Arcs.** `addArc(center:radiusPt:startRad:sweepRad:lineWidthPt:color:)` strokes a circular arc
    with round caps (an SVG circle's dashed stroke), from an exact arc distance (`sdArc`) in the
    generic rect shader, which reads it from `params3` when its radius (z) is positive.
16. **Opacity scopes.** `withOpacity(_:_:)` multiplies the opacity of the rects, arcs, sprites and
    glyphs drawn inside it (CSS `opacity` on a box whose content doesn't overlap itself).
    `CardDrawCommand.instance` is a `var` so the scope can reach sprites.
17. **Scale scopes.** `withScale(_:pivotPt:_:)` scales the rects (with their radius and border),
    arcs, sprites and glyphs drawn inside it about a point, as CSS `scale` does a box; clips stay.
18. **Text editor focus border.** `textEditor(focusBorderOverride:)` replaces the accent focus ring
    with a given colour and width, for fields whose focus is a quiet stroke.
19. **Glyph slices.** `PositionedGlyph.stringIndex` records each glyph's UTF-16 offset, and
    `drawText(only:)` draws just the glyphs of a range of the shaped text, exactly where (and with
    the subpixel phase) they sit in the whole run, so a part of a string can move on its own and
    land on the run's own pixels.
20. **No font smoothing.** Glyphs rasterize without Apple's font smoothing (`GlyphAtlas.smoothsFonts`,
    false), and the glyph shader no longer thickens light ink with an optical gamma: plain
    greyscale antialiasing, as CSS `-webkit-font-smoothing: antialiased`.
21. **Scroll input resampled to the display.** Vertical trackpad deltas, finger and momentum alike,
    go on a timeline by hardware timestamp (`ZeroKitCore/Input/ScrollResampler.swift`) and reach
    `handleVerticalScroll` from the frame loop, once per frame: the position at the frame's vsync
    less a measured look-back, interpolated, predicted at most one event interval (8 ms), never
    stepping back, exact once the stream ends. Wheel notches still arrive at once with
    `isPrecise: false` for the controller to ease. With no horizontal zone under the pointer, a
    gesture locks vertical on its first event instead of holding back 4 pt. `processScrollEvent`
    takes the event's `timestamp`.
22. **Frame pacing.** The display link steps controllers by the difference between successive
    `targetTimestamp`s, not callback times. Scroll input no longer renders between vsyncs when
    waking from idle (`requestRender(immediateWake:)` is still used for clicks and keys). The
    drawable-drain skip (dropping a tick after a slow `nextDrawable()`) is gone, the layer keeps
    three drawables at all times, and `Compositor.encode` waits at most one vsync for a ring slot
    instead of 20 ms. `ZEROKIT_SCROLL_TRACE=1` prints a line per scrolling frame on stderr.
23. **Momentum friction and phase.** `ZeroKitCore/Input/MomentumFriction.swift` damps the system's
    vertical momentum by `e^(−k·t)` from when it began (`k` from the controller's new
    `verticalMomentumFriction`, default 0) and drops the tail once it stops showing. The resampled
    deltas reach the controller through a new `handleVerticalScroll(…isMomentum:…)`, whose default
    forwards to the old method, so controllers can tell momentum from the finger (for elastic edges).
24. **Sideways swipes resampled.** Finger movement over a horizontal scroll zone goes through its
    own `ScrollResampler` and reaches the controller once per frame from the frame loop
    (`drainHorizontalScroll`), with `began` on the first delta and `ended` once the lift has been
    shown in full; a cancel resets it at once. The system's horizontal momentum is still
    dispatched per event with `isMomentum: true`, unchanged.
25. **Multiply sprites.** `addIconSprite(…blend: .multiply)` (new `SpriteBlend`) draws a sprite as
    CSS's `mix-blend-mode: multiply`: `dst × (1 − a + a × rgb)`. The sprite path of
    `cardSurfaceFragment` returns premultiplied colour when `params4.z` is set (that path never read
    it), and `Compositor` binds a new `cardMultiplyPipeline` (`destinationColor` /
    `oneMinusSourceAlpha`) for those sprites, splitting card batches where the blend changes.
    Sprites still draw after a layer's rects, so a multiply sprite darkens the rects beneath it.
26. **Moved out of `Vendor/`.** The two targets live at `Sources/ZeroKitCore` and
    `Sources/ZeroKitMac` beside the app's own; upstream's `LICENSE` and this file are in
    `docs/zerokit/`.
27. **Pruned.** Removed what Substrate never reaches:
    - `Layout/FlexLayout.swift`, `Input/TextSelection.swift`, `Physics/SpringPhysics.swift`
      (`ScrollAxisLock`, the one type still used, is now private to `ZeroKitCanvasView`),
      `ZeroKitMac/ZeroKitSwiftUIBridge.swift`, `Primitives/MacOSControlsHistorical.swift`.
    - `Media/VideoTextureProvider.swift` and `addMediaCard`'s `videoFrame:` (the card command's Y
      and CbCr texture slots remain; the morph path uses them).
    - The SwiftUI, AVFoundation and CoreVideo links.
28. **No "Time Machine" eras.** `Primitives/AppleUIEra.swift` is gone. It morphed every control,
    the palette and the shaders through six historical Apple looks; Substrate always drew the
    modern one. Gone with it: `RenderContext`'s `eraProgress`, `eraTimeline`, `lockModernChrome`,
    `setEraProgress`, `withLockedModernChrome` and `addRect(bypassEraMorph:)`, and the
    era branches in `UIPrimitives` and `MacOSControls`.
    In the MSL, `appleEraWeights`, `leopard2007Shade`, `platinum1997Shade`, `aquaGelShade`, the
    vertex outputs' era fields, every `eraProgress < 4.999` block and the rect shader's
    special-material chain (nothing passes `specialMaterial`) are gone, about 750 lines.
    `UIFrameUniforms.aux.x/w` and `BackdropUniforms.pad0/pad1` are now unused padding (0).
    Every snapshot rendered pixel-identical before and after.
29. **Precompiled shaders current again.** `ZeroKitCompiledShaders.swift` had been stale since the
    first shader change here, so every launch compiled the MSL. It is regenerated, macOS only
    (`tools/compile-metallib.sh` no longer builds iOS slices). `ShaderTests` fails when it goes stale.
30. **In-between Geist weights.** `GeistFonts.loadVariable(url:)` loads Geist's variable face
    (`Resources/Fonts/Variable/Geist-Variable.ttf`, OFL, vercel/geist-font v1.800) as a
    descriptor without registering it: its named instances reuse the static faces' PostScript names.
    `GeistFonts.font(weight:sizePt:)` returns any `wght` from 100 to 900. The new
    `FontRole.book` is 450 (the web's `font-weight: 450`), with regular as the fallback.
31. **`--agent-inspect` in the app** (`Substrate/App/AgentInspect.swift`), ported from the
    showcase's `runAgentInspect`. It adds `hover` by point or ID, `swipe` and `change`. It drops
    the showcase's tab, submode, era and stream ops, and adds a `precompiled_shaders_loaded`
    check. `tools/zerokit-mcp.py` wraps it, takes Substrate's snapshot options, and is registered
    in `.mcp.json`.
32. **Several liquid fields a frame.** `addLiquidField` used to keep one field per frame; a second
    call replaced the first. Fields now accumulate in `RenderContext.liquidFields` (at most
    `maxLiquidFields`, 8). Each mode-10 instance carries its field's index in `params3.x`.
    `Compositor` passes them all inline, and the shader takes `constant LiquidFieldUniforms*`.
    `addLiquidField(shadows:)` takes up to two stacked shadows in CSS `box-shadow` terms
    (`LiquidFieldShadow`: colour, offset, blur in points, σ = blur / 2). They follow the fused
    outline, so merging shapes share one shadow, and aren't drawn beneath the glass. They're carried
    in new `shadowGeom`/`shadowColor` slots (the uniforms are now 464 bytes). `nil`, the default,
    keeps the field's own grounded shadow, unchanged. `tint:` (straight-alpha RGBA, in the
    instance's otherwise unused `fillColor`) is laid over the glass's face beneath the rim light. Substrate's glass buttons use clear fields
    (`frost` 0) with `0 1px 1px` and `1px 3px 4px` black at 2% and a 33% white tint, through `Chrome.glassFaces`; the pager's two buttons share one field.
33. **System-face font roles.** `FontRole.systemRegular`, `.systemMedium` and `.systemSemibold` draw in
    SF Pro even when Geist is loaded (`isSystemFace` skips the Geist lookup), for tools that follow
    the platform's type, such as the motion playground's DialKit panel (`system-ui` on the web).
34. **Polylines and dots** (`RenderContext+Lines.swift`). `addPolyline(_:widthPt:color:)` strokes
    an open path as round-capped capsules turned onto each segment with `withRigidBody`, so joins are
    round; `addDot` is a filled circle. No shader change. The playground draws easing and spring
    curves with them. A turned rect drops its clip rect (it is in screen space), so the
    polyline clips as geometry instead: each segment is cut (Liang–Barsky) to `clipPt` or the
    `withClip` scope, inset by half the width so the round cap stays inside.
35. **Perceptual glass tint.** Every glass path (modes 1, 4, 7, 8, 9 and 10) tints through
    `appleApplyGlassTint` instead of `mix(colour, tint.rgb, tint.a)`. The tint's RGB is a stain
    colour and its alpha the strength: the face's luminance picks between a dark tone (the tint
    × 0.32) and a light tone (the tint mixed 58% toward white), and 28–55% of the backdrop's own
    chroma is kept (more for lighter tints), so it reads as stained glass over moving content.
    Over dark content a white tint now darkens rather than lightens the face; this is the intended
    model everywhere (`docs/zerokit/glass-material.md`). `addCrystalSphere3D` gains `tint:`.
36. **Frost is its own input.** `addLiquidGlass(frost:)` (default 1, the shape's own preset) and
    `addLiquidMetaball(frost:)` (default 0.10) carry it in `fillColorBottom.x`; 0 is clear, 1
    regular frosted glass. It scales mode 1's inner and outer blur radii and its blur-fill radius
    (1.5 to 8 pt). The metaball used to read frost from its tint's alpha, so tint and frost were
    one value; they're independent now. Liquid fields already had `frost:` (`meta.z`).
37. **Glass baseline** (`tools/glass-baseline.py`, `tools/pixdiff.mjs`): the `--agent-inspect`
    render set the glass material migration is diffed against, with each render's median
    `gpuExecMs`, and an exact pixel comparison that a zero-diff step can gate on. No change to
    ZeroKit itself (`PerfMetrics.gpuExecMs` already measured the frame).
38. **`GlassMaterial`** (`Compositor/GlassMaterial.swift`, and a struct of the same name in the
    MSL): every tunable value of the Liquid Glass material, 19 float4 rows, one per stage
    (refraction, frost, face matrix, edge bleed, ring shadow, tint, rim, bevel, Reduce
    Transparency). `RenderContext.internGlassMaterial` keeps a per-frame table of distinct
    materials (`RenderScene.glassMaterials`, at most `maxGlassMaterials`, 12), passed inline at
    fragment buffer 1. `addLiquidField(material:)` interns its material, by default
    `GlassMaterial.liquidField(frost:tint:)` (mode 10's literals, resolved by frost), and carries
    the index in `params2.y`. Nothing in the shader reads it yet (step 1 of
    `docs/zerokit/glass-material.md`); every baseline render is pixel-identical.
    `ShaderTests.testGlassMaterialLayoutMatchesShader` checks the Swift and MSL fields match in name
    and order.
39. **Liquid fields read their `GlassMaterial`.** Mode 10's look values come from the material
    table instead of shader literals, through stage functions shared for the coming rect path
    (`glassRefract`, `glassFrostFace`, `glassOuterRefract`, `glassFaceMatrix`, `glassEdgeBleed`,
    `glassRingShadow`, `glassTint`, `glassRim`, `glassBevelWeight`, `glassBevelColor`). The tint
    model takes its four values (`glassTintModel`); `appleApplyGlassTint` keeps the defaults for
    every other mode. Specular and diffuse spreads are cosines. Pixel-identical to step 1 on every
    baseline render.
40. **Glass data in a ring buffer.** Liquid fields and glass materials no longer go inline with
    `setFragmentBytes` (4 KB): `Compositor` writes them into one buffer per ring slot, fields first
    and materials from the next 256-byte boundary, bound at fragment slots 0 and 1. The buffer
    starts at 8 KB and doubles to fit. `RenderContext.maxLiquidFields` and `maxGlassMaterials` are
    removed, along with the silent drop of a field past the eighth (#32) and the material table's
    reuse of its last entry (#38).
41. **Glass has its own pipelines.** UI modes 1 (glass rect) and 10 (liquid field) moved out of
    `uiSurfaceFragment` into `glassSurfaceFragment`, specialized by the function constant
    `GLASS_SHAPE` into `glassRectPipeline` and `glassFieldPipeline` (`lazyPipeline` takes
    `constants:`). `encodeLayer` issues one instanced draw per run of instances sharing a pipeline,
    keeping the layer's order. Pixel-identical; about 20% less GPU time a frame on every baseline
    scene, including ones without that glass, because the UI fragment is smaller.
42. **`GlassMaterial` is `Codable` and has `setFrost(_:)`**, which re-resolves every frost-driven
    value (blur radii, blur-fill mix, the face matrices' max-luma and black points, the light fill,
    edge-bleed opacity) and leaves the rest as tuned; `liquidField(frost:)` ends with it, so app
    renders are unchanged. Used by Substrate's glass presets (`glass-presets.json`) and the Liquid
    Glass story's Frost control. Also `DialBuilder.reserve(height:)` (app side): a panel row for a
    control the panel doesn't draw, the story's text field.
43. **Canvas zoom: `RenderContext.withZoom(_:offsetPt:)`** draws its body at a larger scale rather
    than stretching it, mapping clips, hit regions and scroll zones out. Glyphs are rasterized at the
    next power of two and drawn down, so a pinch doesn't fill the atlas. Liquid fields scale their
    blur by mip level (`params3.y`), and the glass pyramid has 9 levels instead of 6 in a zoomed
    frame. `addLiquidGlass` draws under a zoom, but its blur doesn't grow. `--agent-inspect` has a
    `pinch` op.
44. **Chromatic dispersion** in `GlassMaterial.innerRefraction.w`: `glassRefract` samples red, green
    and blue at their own displacements. 0 (the default) skips the extra samples and is
    pixel-identical. `addLiquidField`'s comment used to claim dispersion mode 10 didn't have.
45. **Raised glass: `addLiquidField(raised:)`** samples the page with the glass layer's other glass
    drawn in, so glass can lie on glass. A second scene texture and pyramid, allocated on the first
    frame that needs them, are updated only around raised glass (copy, draw the glass beneath,
    re-blur those texels at each level). UI surface encoding moved into `encodeUISurfaces`, whose
    runs also split on raised.
46. **`GlassMaterial.lens`**: magnification about the glass's centre (`liquidFieldLensCentre`) and the
    dispersion style, `spectrum` or `warmCool` (`glassWarmCool`). Pixel-identical at the defaults.
    Decoding a material now keeps the default for any row the file lacks, so a new row doesn't make
    saved presets unreadable.
47. **Glass blur turns off at 0.** The blur pyramid starts at a quarter of the page's resolution, so a
    radius of 0 still read a blurred copy. The blur fill did so always and lightened 90% of the face
    toward it, which greyed out dark text under clear glass. Both blurs now fade in over their first
    point (`glassBlurAmount`), and a blur fill of 0 skips the stage. Unchanged at 1 pt and above.
48. **Frost 0 is completely clear.** `GlassMaterial.setFrost(0)` now gives no blur fill and neutral face
    matrices (it kept a 1.5 pt blur fill, lifted blacks, a 6% white fill and raised saturation), and
    the outer refraction reads the sharp page when the inner blur is 0. Frost 1 is unchanged; values
    between move with it. Saved materials keep their own rows until Frost is moved.
49. **`handleKeyUp`** on the page controller: one release for every press `handleKeyDown` took outside
    ⌘ shortcuts, sent early if the window loses focus or ⌘ goes down (AppKit then sends no key-up).
    `--agent-inspect` presses and releases a key unless `"hold": true`, which `{"op":"keyup"}` ends.
50. **`HitRegion.help`**, exported as the element's accessibility help.
51. **`addLiquidGlass(_:radiusPt:material:)`**: a rounded rect of glass in a `GlassMaterial`, drawn as a
    liquid field with one shape. `textEditor(glass:)` takes a material in place of `useGlass` and draws
    its focus border (the old glass ignored any under 1.75 pt). `withScale` scales liquid fields. Under
    Reduce Transparency every field's shapes get an outline.
52. **Floating glass on `.promotedCard`.** Raised glass now also samples glass on that layer, so a panel with
    raised pills can sit there, above the text and icons of `.glassChrome`. `textEditor(drawsField: false)`
    draws only the text, for a field on a surface of the caller's. `--agent-inspect` can press Home and End.
53. **One glass shader.** Modes 1 (`addLiquidGlass(tint:)`) and 4 (`addLiquidMetaball`) are deleted; every Liquid
    Glass surface is a liquid field in a `GlassMaterial`. `glassRectPipeline`, `GLASS_SHAPE` and
    `lazyPipeline(constants:)` went with them. `button(style: .glass)` takes `glass:` and draws its focus ring
    as a border; `isNestedGlass` is now real raised glass. Lost: mode 1's fallback over a transparent part of
    the window. Mode 10 is pixel-identical.
54. **Structured components.** `ZeroKitUI` (behaviors and primitives ported from UI SDK, Apache 2.0) and
    `ZeroKitUIAdapter` are new targets; see `UI.md`. In `ZeroKitMac`, `ZeroKitPageController.componentRuntime`
    (nil by default, and then nothing changes) lets the canvas project a component tree to
    `NSAccessibility` (`ZeroKitComponentAccessibility.swift`), agree with it on focus and Tab, wake for
    its timers, and send it the drag and release of a right press it took. `ZeroKitAXElement` is no longer `final`, so component elements can subclass it.
55. **`ZeroKitUIPage`** (`ZeroKitMac/ZeroKitUIPage.swift`): a `ZeroKitPageController` that forwards every
    input call to its `ZeroKitRenderer`. `ZeroKitMac` now depends on `ZeroKitUIAdapter`. In `ZeroKitUI`,
    `Control(get:set:)` binds a value the owner keeps, and commands build on a value just asked of a
    controlled owner (`PrimitiveContext.latest`), as UI SDK does since `8485a13` (#2373).
56. **Text in ZeroKitUI's fields.** `ui.textEditor` takes a `TextEditorStyle` and a `background`, shows a
    caret (a steady one), and selects with the pointer. In `ZeroKitCore`, `textEditor(colors:)` takes
    `TextEditorColors`, and `textEditorTextRect` says where a field's text goes. A focused `textEditor` now
    shows its caret unless `showSolidCaret` is false; before, nothing passed it, so no field had one.
57. **Eased values in ZeroKitUI's parts.** `PartVisuals` has `hover`, `press`, `focus` and `presence`, from
    0 to 1 (`ZeroKitRenderer+Motion.swift`), timed by `ui.motion` and each popup's `animation`. In
    `ZeroKitUI`, a part says where it is with `Transition`, `ToastRegionOptions` takes `enter`, and a
    popup's first open now enters like the rest; before, it was never `entering`.
58. **A default look for ZeroKitUI.** `ui.drawControl`, `drawFocusRing` and `drawPanel` draw a plain
    one, sized by `ui.tokens` (`LookTokens`, in `ZeroKitRenderer+Look.swift`), in the palette's colors.
59. **`scrollArea` in ZeroKitUI** (`Primitives/Controls/ScrollArea.swift`): scrolling with its own
    scrollbars, keys, focus reveal and follow-to-end. `HostObserver` gains `reveal`, so a primitive hears
    what `host.reveal` asks for.
60. **More of ZeroKitUI.** `autocomplete`, `calendar`, `datePicker`, `drawer`, `avatar` and `separator`,
    drawn on the gallery's new Pickers page. `DialogOptions` and `DialogState` gain `sheet`,
    `PopupRules` gains `exitDuration`, and `ui.textEditor` takes a `selection`.
61. **What moving Substrate's own controls onto ZeroKitUI needed.** `MenuOptions.onHighlight`;
    `ButtonOptions.isSelected`, for a button that is one row of a list; `ui.textEditor` takes a `clip`, and
    `ui.moveCaretToEnd(in:)` is new. Parts rendered inside `RenderContext.withZoom` are now measured where
    they show on the canvas, so they take presses at any zoom (`RenderContext.zoomed` is public).
62. **`ZeroKitCanvasView.reduceMotionOverride`** stands in for the system's Reduce Motion setting. The
    gallery's check turns it off, since it times fades and GitHub's Macs have the setting on.
63. **`textEditor` takes `glassShadows`** (`TextEditorStyle.glassShadows`), the drop shadows its glass casts, so
    a glass field can follow a preset that has them.
64. **`RenderLayer.popover`**, above `overlay`, for a panel that opens over menus and tooltips. Each layer
    draws its text over its own shapes, so on their layer their text shows through the panel.
65. **`PartState` in ZeroKitUI's parts** (`ZeroKitUIAdapter/ZeroKitRenderer+State.swift`): what a part is doing as one
    value, with one set of rules for which state wins. `ui.state(of:)` gives it before the part is rendered, `ui.hold`
    keeps a part in a state, and `ui.animation` and `ui.pace` let the page time the eased values. They now move in
    `step`, not as they're drawn.
66. **`Box`** (`ZeroKitUIAdapter/Box.swift`): a row or column that fits what's in it, with padding, a gap and three
    sizes (`hug`, `fill`, `fixed`). It gives each thing's frame, for `ui.part` or for drawing.
67. **`Paragraph`** (`ZeroKitCore/Typography/Paragraph.swift`): text over several lines, set the same way everywhere.
    `atlas.layout(_:widthPt:)` gives its lines and size, `ctx.drawParagraph` draws it. `TextWrap` is `nowrap`, `wrap`,
    `balance`, `pretty` (the default) or `stable`; `maxLines` ends the text in an ellipsis. The text is shaped once,
    then cut for any width, and both are kept while they're used. Lines break where the system says they may, so
    Thai, Chinese and Japanese work, and right-to-left text sits on the right. It replaces `wrapLines`,
    `wrapParagraphRanges` and the tooltips' own wrapping, which are gone; `textEditor` uses `stable`.
68. **`pretty` breaks lines the way Good Rag does.** `LineSearch.swift` and `LineBonds.swift` are ported from Good Rag
    (MIT, Copyright (c) 2026 Jean Chen; `LICENSE-GOOD-RAG`), without its hyphenation. What each flaw costs is in
    `RagSettings.standard`, which can change while the app runs. `LineSearchTests` holds the search to Good Rag's answers.
69. **`Box` holds text.** `Box(paragraph, atlas) { … }` is as wide as its longest line and as tall as its width makes
    it; `Box(_:size:fit:)` does the same for anything else. Ask for it `fitted(to:)` a width before its `size`.
    `limited` sets the least and most it may measure. A box is now measured once, when it's made, so depth costs nothing.
70. **`TextStyle` and `TextMeasuring`** (`ZeroKitCore/Typography/TextStyle.swift`): a weight, size and letter spacing in one
    value, which measures and places a line. Moved from the app. `Paragraph` takes one: `Paragraph("…", style)`.
71. **`ZeroKitStyle`**, a module for how an app looks (`docs/zerokit/STYLE.md`), moved out of Substrate. `Token`, `ColorToken`,
    `TextToken` and `InkUse` are named values that `TokenLibrary` tunes live and saves to the app's `TokenFile`. `StateStyle`
    is a control's look in each `PartState`. `DisplayColor` makes P3 colours from OKLCH and sRGB.
72. **`Tray`, `Element` and `Pen`** in it: a row of controls that fits what's in it. `Tray.Kind` is a struct an app makes its
    own of, and reads its values again each time. `.plain` is one in the palette's colours. A tray gets states and presses from an
    `ElementControls`; `ElementButtons` is one that makes a ZeroKitUI `button` for each id.
73. **`Surface`** in it: the flat and glass shapes, state washes and labels that controls are built from, each handed its
    colours and sizes. `GlassStyle` is a glass material with its shadows, whose colours can follow a named `ColorToken`.
74. **The `ZeroKit` library** exports every module in one import, with CoreGraphics and Foundation, so other packages can use it.

75. **`ZeroKitComponents`**, a module of ready-made controls on `ZeroKitStyle` (`docs/zerokit/STYLE.md`). `Kit` keeps
    one primitive per id, uses the newest closure, releases controls no longer drawn, and draws popups last. It offers
    `button`, `segmented`, `checkbox`, `switchControl`, `slider`, `scrollArea`, `textField`, `select`, `menu`, `popover`,
    `tooltip`, `dialog` (with `confirm`) and `toast`, each taking a `Control` or `Control(model, \.path)`. `Theme` holds
    button variants and metrics, and `ZeroKit` exports the new module too.

76. **`badge`** in ZeroKitUI: a small non-interactive label with a role and text. `ZeroKitComponents` adds `tabs`, `radioGroup`, `toggle` and `badge` on top of the primitives, and the gallery's More page checks them.

77. **Removed the old one-call controls** from ZeroKitCore/Primitives: the `mac*` controls, `ctx.button`, `badge`, `sparkline` and the public `scrollbar` helper (its drawing stays private for `textEditor`, which remains).

78. **`ControlKeeper`** (`ZeroKitComponents/Keeper`): the behaviour half of `Kit`, for an app that draws its own controls. It keeps a
    primitive by id, and its values and closures are always the newest given. A `Control` given by value used to keep the
    first one, and a menu ran its first action. `FieldControl` moved here from the app.
79. **`Panels`** in it, moved from the app's menus: `PanelLayout` lays rows out, `PanelMotion` grows a panel out of its button and slides
    the pill between rows, `PanelScene` draws it. An app hands them a `PanelStyle` and a `PanelLook`. `ZeroKit` now exports `SubstrateMotion`,
    whose `MotionPreset`s they move on.
80. **`Kit` draws on `ZeroKitStyle`.** `KitTokens` has its sizes, text and states, `Tray.Kind.kit` its shapes, and `kit.finish` turns
    trays and panels to glass. A `ButtonStyle` now names a `Tray.Kind`; its own radius, height, face and wash are gone.
    A slider takes a `step`, a dialog takes `content`, and a menu takes `entries` with checks, groups and submenus.
81. **Popups open inside popups.** Each lies above the one it was opened from, for drawing as well as for input. Before, a menu
    in a popover was drawn under it.
82. **`Tray.Kind` holds one reference**, so copying one is cheap. `TextStyle.drawnTop(centringCapsOn:scale:)` places a line by its capitals.
83. **Floors.** `ctx.withFloor` draws over everything on a lower floor, text and glass included, and `ctx.raised` over what its own floor
    has so far. `ui.popup` and `ui.floor` put parts on one, stacked in the order they opened, to any depth. `RenderLayer.popover` is
    gone, and so are hand-set `z`s and layers for popups. Raised glass samples only what lies under it.
84. **The kit is open.** `kit.box` makes a control of your own, with the drawing the kit uses: `drawButton`, `drawWell`, `drawRing`,
    `drawHouse`, `write`, `eased`. `kit.popup` and `kit.list` open a house of content or of rows for any primitive, and a `Tray` goes in a box.
    `Piece` draws with a context and a frame, without a layer.
85. **`kit.themed`** changes the theme for one box and its popups. `finish` is in `Theme`. A button's `style:` argument is gone.
    `Box.mapped` changes what a box holds and keeps its layout. `kit.render` takes no `viewport`, and `kit.dialog` returns nothing.
86. **`ControlKeeper` is in `ZeroKitUIAdapter`**, with `FieldControl`, and `ElementButtons` keeps its buttons in one.
    `sweep(unusedFor:)` lets go of what hasn't been asked for in some frames.
87. **`ZeroKitMotion`** was `SubstrateMotion`. Substrate's presets file and where it's kept are in `SubstrateCore`; `MotionLibrary.save` takes a URL.
88. **`Style` and `Paint`** (`ZeroKitStyle`): an element's layout, its looks, and what each state changes, under one name to use anywhere.
    States ease by themselves. `Size` and `Lettering` moved there from the panels. `Paint` replaces the kit's `Ink`.
89. **Elements.** `kit.row`, `column` and `stack` take a `Style`, a primitive's part and children, and place and draw them. State, ink and
    text pass down to what's in them. `kit.icon`, `paragraph`, `spacer` and `attached` go with them. `Box` has a `stack` axis, `anchored` and `sealed`.
90. **The kit is made of them**: `Theme` holds a `Style` for a checkbox, radio button, switch, badge, field, tooltip, dialog and toast, in
    place of loose sizes. `drawWell` is gone. A dialog's buttons take focus in the order they're read, so Cancel comes first.
91. **A cost limit.** The gallery's check fails if an element or a kit button costs over 4.4 times the same part and shapes drawn by hand
    in a debug build, or 5.5 times in a release build. Debug builds measure about 3.8 and 3.1; a release build, about 4.4 and 5.3.
92. **More of the kit**, found by building Substrate's Design System pages on it ([what they took](DESIGN-SYSTEM-NOTES.md)). `kit.grid`,
    `kit.disclosure` and `kit.combobox`; `kit.textField(lines:)`; `kit.paragraph(lineHeight:)`; `kit.progress` and `kit.replay` for
    something that plays. A `kit.scrollArea` given a width wraps what's in it to that width.
93. **`kit.theme.isLight`** draws a kit's page, and what opens over it, light or dark whatever the window is. `ctx.withAppearance` does it for any drawing.
94. **`Style.ringIsInside`** draws the focus ring inside the edge, for rows that touch. `Paint(0x19191b, 0.5)` takes a colour in hex.
95. `keeper.tabs` takes an `axis`, `keeper.combobox` is new, and a `collapsible` takes a `label` for its trigger.
96. **Text can hold attachments**: `TextEditorState.attachments`, each one U+FFFC in the text, with a width and what copying it gives.
    Lines break round them, the caret and selection step over them, and a word move or delete takes one whole. `Paragraph` takes `attachmentWidths`.
97. **`TextEditing`** is how a primitive decides what an edit does: it's given the edit and answers with the new text and caret, and keeps its
    own undo. `ui.textEditor(…, editing:)` draws one. `drawsText: false` leaves the drawing to `content`, as a code's boxes need.
98. **`ActiveTextInputContext.textRectPt`** is where the text lies. The canvas guessed 12 and 10 points in, so input-method popups and VoiceOver were off
    in any field with other insets. Pass `editor.textRect`.
99. **`otpInput` and `tokenInput`** are ported, with `kit.otpInput`, `kit.tagInput` and `kit.tokenInput`. A tag input is a `tokenInput` with `makeToken`.
100. **`MotionToken`**: press, fade, follow, morph, enter, exit, settle and pop. `MotionPreset(…, follows: MotionToken.morph)` moves as its token does,
    tuned or not, until it's given a value of its own (`isException`); `reset` puts it back. A save writes only the exceptions.
    The kit's and the panels' transitions follow them, and so do its hovers, presses and popups. `ui.animates(hover:press:focus:)` picks others.
101. **`StyleLibrary`** lists the named styles and changes any property of one while the app runs, at rest or in a state, with undo and a file. A
    `Style` takes its name first, `Style("card") { … }`, and so does `with`; one made `with` a change now follows its base. `StyleProperty` and
    `StyleValue` go through what's in one. `Paint.source`, `Size.source` and `Lettering.token` say whether a value is a token. `Style.layout` and
    `draft` are read on the main actor, and what makes a style is `@Sendable`.
102. **`ElementTree`** has what a kit drew in its last frame, once `kit.tree` is set. `kit.box` takes `as`, `look` and `part` to say what it is there.
103. **`StyleLibrary.saved` and `save(to:)`**, to tell what isn't saved yet, and `style.written(…)`, what the code says under a change. `StyleValue` is
    `Equatable`. `States.named` lists the states with their names. A popup's durations can be made of two `MotionPreset`s from outside the kit.
104. **`Palette`, `Swatch` and `ColorRole`** replace `InkSet`, `InkChoice` and `InkUse`. A palette is some hues, each at the strengths an app has.
    A role takes one, with others for `hover` and `selected`, and `TokenLibrary.set(_:to:)` changes which. A `StateStyle`'s ink is `.role(…)`, was `.use(…)`.
105. **A state's value can be a `Token` or a `ColorRole`** (`StateValue`), followed until it's tuned. `StateStyle.with(ink:)` is the same style
    with another ink at rest, for an icon beside a word. `TextToken` has `.strong` and `.tabular`, and no letter spacing to tune.
106. **The canvas takes input by value**: `pointerMoved(to:)`, `pointerDown(at:clickCount:modifiers:)`, `pointerDragged(to:)`, `pointerUp(at:)`,
    `keyPressed(_:)`, `keyReleased(code:)` and `insertTyped(_:)`. Its `NSEvent` overrides call them, so a harness with no window presses what a
    person presses. A press says what it came to (`PressOutcome`) and a key too (`KeyOutcome`). `setSyntheticPointer` is gone: move the pointer. `windowResignedKey()` is what the canvas does when its window stops being key, for a harness with no
    window: it lets go of the press, the right button, the scroll in hand and the keys, and tells the controller (`cancelActiveGestures`).
    `isPointerDragging` can be read: a press is held.
    The right button has `secondaryDown(at:)`, which hands back the menu instead of showing it, with `secondaryDragged(to:)` and
    `secondaryUp(at:)`. A pinch is `pinched(by:phase:)`. `drainScroll(frameTime:)` is the frame's share of a trackpad scroll: with no display
    link, call it after `processScrollEvent`, with a time past the events.
107. **A keeper has `room`**: how many controls it keeps before it lets go of those that weren't asked for in the last frame.
    `ElementButtons` sets it on a keeper of its own. A bound control reads its values once a render (`UIRuntime.beginRender`, which
    `ui.begin` calls), and again after a state changes or an owner is told. A line's segments are turned one layer at a time, and the
    atlas keeps 512 fonts.
108. **Pruned again.** `Media/TexturePool.swift` is gone: nothing asked it for a texture. A scene has no `glassBandsPx`: the bands
    were merged each frame and only ever asked whether there were any, which `needsBlurPyramid` now says itself.
    `RenderContext.mergedGlassBands` and `dumpSceneJSON`'s `glassBandCount` went with them.
109. **Pruned once more.** `MotionSequence`, `MotionStagger` and `MotionVector` are gone: only their tests used them. `MotionGeneratorEasing`
    and `motionWrap` went with the sequence, the one thing that called them, and the recorded samples hold no staggers or sequences.
    `MotionValue.play(_:)` went too: it played a sequence's track, and nothing else called it.
    A stagger is a delay on each spec, `spec.delayed(by:)`. `MotionMixed` has a file of its own. A scene has no `dumpSceneJSON` or
    `namedRectsPt`, and a context no `recordNamedRect`: nothing called the dump, and only the dump read the rects.
110. **Input has no default in `ZeroKitPageController`.** The pointer down, dragged and up, hover, scroll both ways, `cancelActiveGestures`,
    `handlePinch`, `handleKeyDown`, `handleKeyUp`, `activeTextInputContext`, `readActiveTextEditor`, `mutateActiveTextEditor` and
    `handleTextInputSubmit` must be written, or the page doesn't compile. Each had an empty default, so a page that left one out dropped that
    input without a sound. A page with nothing to do for one writes the empty body and says why. The scroll calls without `isMomentum` and
    `cancelled` are gone: a wheel notch now comes through the one with `isMomentum`, as false. The optional hooks keep their defaults.
    A `ZeroKitUIPage` writes `handlePinch`, `handleKeyUp` and `handleTextInputSubmit` itself, which the parts don't take.
111. **The default sizes are written once.** `LookTokens` has `controlHeight` (32) and `rowHeight` (26) beside its text sizes and padding,
    and `LookTokens.standard` is the set as it starts. `Tray.Kind.plain`, a `PanelStyle`'s rows and text, and what `KitTokens.fieldHeight`,
    `panelRow`, `text` and `small` fall back to all read it. Each wrote the number out itself before, so one could be changed and the
    others not. No value is different. A changed `ui.tokens` still reaches only what the renderer draws: a tray and the kit read `standard`.
112. **VoiceOver's confirm on a part's text field is Return.** `ZeroKitComponentElement.accessibilityPerformConfirm` focuses the field and
    sends it Return, so it commits, submits or adds a tag as the key does. A Return no part takes goes to `handleTextInputSubmit`, as before.
    The canvas's own confirm only called `handleTextInputSubmit`, which a page of parts leaves empty, so confirm did nothing in one.
113. **A pipeline that can't be built doesn't stop the app.** The pipelines on `CompositorSharedResources` throw
    `CompositorError.failedToCreatePipeline`, as `glyphDepthStencilWrite` does, where one that couldn't be built was a `fatalError`. A frame
    that needs it isn't drawn: `encode(scene:drawable:)` gives back `couldNotDraw`, and `snapshot` throws the error. It's tried once and
    written to stderr once. `buildEveryPipeline` still finds it in a test first.
