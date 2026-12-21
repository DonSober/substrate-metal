# Local changes to ZeroKit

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
