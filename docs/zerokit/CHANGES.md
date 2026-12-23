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
33. **Structured components.** `ZeroKitUI` (behaviors and primitives ported from UI SDK, Apache 2.0) and
    `ZeroKitUIAdapter` are new targets; see `UI.md`. In `ZeroKitMac`, `ZeroKitPageController.componentRuntime`
    (nil by default, and then nothing changes) lets the canvas project a component tree to
    `NSAccessibility` (`ZeroKitComponentAccessibility.swift`), agree with it on focus and Tab, wake for
    its timers, and send it the drag and release of a right press it took. `ZeroKitAXElement` is no longer `final`, so component elements can subclass it.
