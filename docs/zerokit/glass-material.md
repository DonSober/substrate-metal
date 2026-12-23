# One Liquid Glass material

Plan for replacing ZeroKit's separate glass shader modes with one tunable material: one MSL source
built from shared stage functions, specialized into a few pipelines with function constants, its
values carried in a `GlassMaterial` struct, with use cases as presets in Swift. Status: steps 0–5
and glass on glass done (December 2026). Step 6 and tuning are left (section 6).

## 1. Inventory (December 2026)

(As found before the migration. Since step 4 glass runs in `glassSurfaceFragment`; since step 6 modes 1 and 4
are gone and every glass surface is mode 10.)

Every mode runs in one fragment function, `uiSurfaceFragment` in
`Sources/ZeroKitCore/Shaders/ZeroKitShaders.swift`, behind one pipeline (`Compositor.uiPipeline`),
chosen per instance by `params0.z`. Plain rects (mode 0) share that function and its register
budget.

| Mode | API (`RenderContext`) | What it is | Callers in Substrate |
| --- | --- | --- | --- |
| 1 | `addLiquidGlass` | Rounded rect (G2 supercircle), size-adaptive "pill → card" optics, nested-pill emulation, focus ring, behind-window fallback | selection bar, heat-map tooltip, period select shell, glass lab, `textEditor` (search field), `button` |
| 4 | `addLiquidMetaball` | Two shapes fused by smooth minimum; optics identical to mode 10 | none |
| 7 | `addClearGlassLens` | Clear lens for pressed switches and sliders: dome pull, chromatic dispersion, its own rim and bevel | `MacOSControls` (switch, slider), not drawn by Substrate |
| 8 | `addAppleWindowMaterial` | Flat window and sidebar materials and the menu-bar scrim (variants 0–3); blur and colour matrix, no refraction | none |
| 9 | `addCrystalSphere3D` | Ray-traced 3D sphere | none |
| 10 | `addLiquidField` | Up to 10 capsules fused by smooth minimum, ripples, stacked CSS shadows | `Chrome.glassFaces`: the period trigger's pill, the pager, filter, layout indicator |

Inputs are packed into whatever slot was free: frost is `fillColorBottom.x` in modes 1 and 4,
`LiquidFieldUniforms.meta.z` in mode 10; tint is `fillColor`; nested is `params2.x` in mode 1 but
reduce-transparency is `params2.x` in mode 10. Liquid fields are passed with `setFragmentBytes`:
8 fields × 464 bytes = 3,712 of Metal's 4,096-byte inline limit (`ShaderTests` guards it).

### Constants by stage

"Field" is mode 10 (mode 4 is the same numbers). "Rect" is mode 1, where `cardT =
smoothstep(22, 64, min half size in pt)` blends a pill preset (cardT 0) into a card preset (cardT 1).
`f` is frost (0 clear … 1 regular), `gs` is strength. Light/dark pairs are chosen by `lightMode`.

| Stage | Field (mode 10) | Rect (mode 1) |
| --- | --- | --- |
| Inner refraction: amount, height | −60·gs pt over 20 pt | −12→−60 pt over 6→20 pt, × mix(0.35, 1, gs) |
| Inner blur profile (`blurAlpha` at the deep end, mid, rim), × 5 pt × f | 0.8, 0.4, 0.5; deep end at −36 pt | 0→0.8, 0→0.4, 0.5; deep end at −(min half) pt; LOD lowered by 1 − cardT |
| Blur fill: radius, darken/lighten weight, mix into face | 1.5→8 pt by f; 0.9; 0.5·f | 1.5→8 pt by f; 0.9; 0.5 (frost doesn't scale it) |
| Outer refraction: amount, height, opacity | +49·gs pt over 39.2 pt; 0.6 on d ∈ [−1, 0] | +16→+49 over 16→39.2; 0.6 |
| Face matrix, dark (max luma complement, W, B, S) | 0.25→0.65 by f; 1.125; 0.04→0.125 by f; 1.3 | 1 − (0.60→0.35 by cardT); 1.125; 0.125; 1.3 |
| Face matrix, light (complement, W, B, S, white fill) | 0.06; 1.03; 0.16→0.40 by f; 1.2; 0.06→0.20 by f | 0.06; 1.03; 0.40; 1.2; 0.20 |
| Edge bleed: reach, opacity dark/light, matrix dark/light | 68.6 pt; 0.8/0.5 × f; (0.5, 0.125, 1.0)/(1.0, 0.9, 1.2) | same, × cardT instead of f |
| Ring shadow: offset, blur, band, opacity | 8 pt down, 5 pt, 0.8, 6% | same |
| Tint | `appleApplyGlassTint`: dark tone tint × 0.32, light tone mix(tint, white, 0.58), chroma kept 0.28→0.55 | same function |
| Specular rim: width, spread | 1 pt, no angular cutoff (`saturate(n·l)`) | 1 pt, cutoff at 80°→90° by cardT |
| Diffuse rim: depth, spread, falloff | 8 pt, 0.65 × 90°, 11.3333 | 8 pt, 0.65 × (80°→90°), 11.3333 |
| Rim strength, meniscus catch-light | × gs; meniscus 0.35 | × mix(0.65, 1, gs) × 1.42 on nested pills; no meniscus |
| Outer bevel: width, darken, lit by | 0.5 pt, 0.25, **vertical** normal, spread cos 0.2588 (dark) / −0.1045 (light) | 0.5 pt, 0.25, **horizontal** normal, spread cos 75° / cos 106° |
| Shadow | grounded (9 pt down, reach 22, 42%/16%) or up to 2 stacked CSS shadows | none (callers draw `addSoftShadow`) |
| Reduce Transparency | flat (0.92, 0.94, 0.97) / (0.16, 0.19, 0.25) | opaque elevated rect, on the CPU |
| Behind-window fallback (backdrop alpha < 2%) | none | base alpha 0.44/0.28, base (0.96, 0.96, 0.97)/(0.11, 0.11, 0.13) |
| Nested | none | parent face matrix + parent edge bleed, LOD ≥ 2 |
| Focus ring | none | border ≥ 1.75 pt drawn inside |

The two paths have drifted apart: the rim's angular cutoff, the bevel's axis, which values frost
scales, and whether strength scales the rim linearly differ for no documented reason. Merging
them means choosing one behaviour per row; the material makes each row a value instead of code.

Shared helpers stay as they are: `appleBlurRadiusToLod`, `appleRefractionOffset`,
`appleApproxErfcHalf`, `appleApplyMaxLuma`, `appleApplyGlassMatrix`, `appleApplyGlassTint`,
`appleVibrantRimColor`, `appleSupercircleSDF`, `evalLiquidFieldSDF`.

### Out of scope

- **Mode 8** (window materials) has no refraction or rim; it's a blur plus a colour matrix. It
  can later read the same face-matrix block, but it isn't refractive glass.
- **Mode 9** (crystal sphere) is ray tracing, not a surface material. It stays its own path.
- **Mode 7** (control lens) has optics of its own (dome pull, dispersion). It moves last, as
  extra material blocks, or stays separate if Substrate never draws AppKit-style controls.

## 2. `GlassMaterial`

One struct of `SIMD4<Float>` rows, mirrored field for field in MSL, so its layout is identical on
both sides (a `ShaderTests` guard checks the stride, as it does for the liquid-field uniforms).
Each block is one stage of the effect, so the glass lab can show them as groups.

```swift
public struct GlassMaterial: Equatable, Sendable {
  // Refraction
  var innerRefraction: SIMD4<Float>    // amountPt, heightPt, strength, -
  var outerRefraction: SIMD4<Float>    // amountPt, heightPt, opacity, LOD sharpening (mip levels)
  // Frost
  var frost: SIMD4<Float>              // frost 0…1, innerBlurPt, blurFillPt (at frost 1), blurFillMix
  var blurProfile: SIMD4<Float>        // deep, mid, rim blurAlpha; deep-end depth (pt, 0 = shape's own)
  // Face colour matrix, per appearance
  var faceDark: SIMD4<Float>           // maxLumaComplement, white, black, saturation
  var faceLight: SIMD4<Float>
  var faceLightFill: SIMD4<Float>      // straight-alpha fill mixed in by the light matrix
  // Edge bleed
  var edgeBleed: SIMD4<Float>          // reachPt, opacityDark, opacityLight, -
  var bleedDark: SIMD4<Float>          // white, black, saturation, -
  var bleedLight: SIMD4<Float>
  // Ring shadow
  var ringShadow: SIMD4<Float>         // offsetYPt, blurPt, band, opacity
  // Tint
  var tint: SIMD4<Float>               // straight-alpha RGB, strength in alpha
  var tintModel: SIMD4<Float>          // darkTone, lightToneMix, chromaKeep (dark tint), chromaKeep (light tint)
  // Rim light
  var specular: SIMD4<Float>           // widthPt, spread cosine, intensity, meniscus
  var diffuse: SIMD4<Float>            // depthPt, spread cosine, falloff, intensity
  // Outer bevel
  var bevel: SIMD4<Float>              // widthPt, darken, spread cos (dark), spread cos (light)
  var bevelAxis: SIMD4<Float>          // normal weights (x, y): which way the bevel is lit
  // Accessibility fallbacks
  var reducedDark: SIMD4<Float>        // opaque face under Reduce Transparency
  var reducedLight: SIMD4<Float>
}
```

With `lens` (magnification, dispersion style), added after `outerRefraction` later, that is 20 rows
(320 bytes). Shadows stay where they are (`LiquidFieldShadow`, per field), since
they belong to a silhouette, not to the material.

Rules:

- **Two surfaces, chosen by elevation.** The design always has two: the **house**, the lower
  surface that holds pill buttons and expands into a panel of rows, and the **pill**, the raised
  surface (a button face, or the highlighted row, which matches the buttons). A house is the same
  material whether it's 32 pt tall or a 120 pt panel, so materials are picked by elevation, never
  by size: mode 1's automatic pill-to-card blend (`cardT`) goes away. A pill always sits on a
  house, which makes glass on glass (`GLASS_NESTED`, then a real second capture) core, not an
  edge case. How the two change between states is still open.
- **Materials are values, presets are names.** Substrate defines two `GlassPreset`s, `.house` and
  `.pill` (plus a tooltip or menu variant if one ever needs to differ), the way `AppMotion`
  defines `MotionPreset`s: a Swift fallback, overridden by `glass-presets.json`, tuned live in the
  glass lab, saved from it.
- **Perceptual tint everywhere.** `appleApplyGlassTint` is the one tint model, for consistency.
  `tintModel` keeps its parameters (dark tone, light-tone mix, chroma kept under dark and light
  tints) tunable. There's no flat-mix switch: with one model decided, it would only be dead code.
- **One table a frame.** `RenderContext` interns each distinct material into
  `scene.glassMaterials` and the instance carries its index. Typical frames have 2–4 entries.
- **Buffers, not inline bytes.** Materials and liquid fields move to a staged `MTLBuffer`
  (like `uiBuffer`), which lifts the 4 KB ceiling and the 8-field cap.
- **Structure is function constants, values are the buffer.** `GLASS_SHAPE` (rect or field),
  `GLASS_NESTED`, `GLASS_STACKED_SHADOWS` and `GLASS_BEHIND_WINDOW` select code; everything
  continuous is a material value. Specialized pipelines are built lazily and kept in the binary
  archive (invariant 10), from the one precompiled library.

## 3. Migration

Each step lands on its own, builds, keeps `ShaderTests` green (re-run `tools/compile-metallib.sh`
after shader edits) and is checked by pixel diff of the same `--agent-inspect` renders before and
after. Steps marked **zero diff** must render identically; the rest change pixels on purpose and
get a before/after shown to you.

**Step 0: baseline.**
- Record `CHANGES.md` entries for the uncommitted shader work (perceptual tint, the `frost`
  inputs, the metaball's frost moving from tint alpha to `fillColorBottom.x`, the sphere's tint).
- Capture the baseline set with `--agent-inspect --screenshot`: the page at rest, the period
  select open, the pager hovered, the selection bar, the heat-map tooltip and the glass lab.
- Add GPU time per frame (`MTLCommandBuffer.gpuStartTime`/`gpuEndTime`) to the inspect metrics,
  so the pipeline split can be measured rather than assumed.

**Step 1: the struct (zero diff). Done.** `GlassMaterial` in Swift
(`ZeroKitCore/Compositor/GlassMaterial.swift`) and MSL; `ShaderTests` checks the two declare the
same fields in the same order and that the table fits 4 KB. `RenderContext.internGlassMaterial`
fills a per-frame table (`RenderScene.glassMaterials`, at most 12, passed inline at fragment
buffer 1 until step 3); `addLiquidField(material:)` interns its material (by default
`GlassMaterial.liquidField(frost:tint:)`, mode 10's literals resolved) and puts the index in
`params2.y`. The shader declares the table but doesn't read it yet. All nine baseline scenes:
0 pixels differ.

What stays a literal in the shader rather than a material value, because it's the shape of a
curve rather than a look: the blur fill's 0.9 darken/lighten weight, the outer refraction's band
(d from −1 to 0), the rim falloff's 0.25 + 0.75 ramp, the vibrant rim matrix, the ripple wave and
the grounded shadow (which belongs to the field's silhouette, like the stacked shadows). Any of
them can become a value later if the lab needs it.

**Step 2: liquid fields read the material (zero diff). Done.** Mode 10 reads every look value from
its `GlassMaterial` (`glassMaterials[params2.y]`) through stage functions in the MSL, in order:
`glassRefract` (inner refraction through the frost blur), `glassFrostFace` (blur fill),
`glassOuterRefract`, `glassFaceMatrix`, `glassEdgeBleed`, `glassRingShadow`, `glassTint`
(`glassTintModel`, which `appleApplyGlassTint` now calls with the default model), `glassRim`,
`glassBevelWeight` and `glassBevelColor`. They take a signed distance and a normal, so mode 1 can
call them in step 6. The material's strength (`innerRefraction.z`) multiplies the instance's.
Sampled the other way: raising the ring shadow's opacity in `liquidField(frost:)` changes every
scene with liquid glass, and putting it back gives 0 differing pixels in all nine.

Changed on the way: the specular and diffuse spreads are stored as cosines (as the bevel's already
were), so the shader does no trig and the default material reproduces the old literals bit for bit.
Two things stay with the mode rather than becoming stages: the drop shadows (grounded or stacked)
and the ring shadow's offset distance, because both re-evaluate the shape's own SDF. The bevel's
colour still goes through the regular-frost face matrix as literals, whatever the material's frost;
that's one of the mode 1 vs 10 questions for step 6.

**Step 3: buffers (zero diff). Done.** Liquid fields and materials share one shared-storage buffer
per ring slot (`Compositor.glassDataBuffers`): fields first, materials from the next 256-byte
boundary, bound at fragment slots 0 and 1 at those offsets. It starts at 8 KB and doubles when a
frame needs more; it never shrinks. `maxLiquidFields` (8) and `maxGlassMaterials` (12) are gone, so
`addLiquidField` no longer drops a ninth field silently. Zero pixels differ on all nine scenes, and
again with the buffer forced to start at 256 bytes (so every frame takes the growth path).

**Step 4: the glass pipeline (zero diff, faster). Done.** Modes 1 and 10 moved, unchanged, into
`glassSurfaceFragment`, specialized by the function constant `GLASS_SHAPE` (0 rect, 1 field) into
`Compositor.glassRectPipeline` and `glassFieldPipeline`. Both are built lazily from the one
precompiled library, and the binary archive keeps them. `uiSurfaceFragment` keeps modes 0, 2–9.
`encodeLayer` draws a layer's UI instances in runs, one instanced draw per run of the same
pipeline, in the layer's order. Modes 4, 7, 8 and 9 stay in the UI fragment until steps 6 and 7.

Results: 0 pixels differ in all nine scenes. GPU time, measured by alternating three captures of
the step 3 build (rebuilt in a scratch copy, itself pixel-identical to step 3) with three of this
one, 7 frames each: every scene 0.7–1.2 ms faster (about 20%; at rest 4.76 → 3.92 ms median),
with no overlap between the two sets. The glass lab, which draws no mode 1 or 10 glass, gains as
much (5.72 → 4.81 ms): the win is the smaller UI fragment, not just the glass. Cost: up to three
more draw calls a frame (20 → 23 at rest), CPU encode still about 0.25 ms.

**Step 5: presets and the lab.** Split in two (decided December 21, 2026): the lab first, the
period select's house after the presets are tuned in it.

*5a, done.* `GlassPreset` (`.house`, `.pill`; `SubstrateCore/Glass/GlassPresets.swift`) with a
Swift fallback each, overridden by `glass-presets.json` through `GlassPresetLibrary` (loaded at
launch with the tokens and motion presets). The pill falls back to today's button glass (clear,
33% white tint); the house to regular frost with a 20% white tint, a starting point only.
`GlassMaterial` is `Codable` and gains `setFrost(_:)`, which re-resolves every frost-driven value
(`liquidField(frost:)` now ends with it; zero diff on the app's scenes).

The lab is the **Material** view in the component browser (third rail item), following the
SolidJS playground's shell; the old glass lab on the second rail item is gone. Its stage:

- any number of glass elements (Add house, Add pill, Remove), each a liquid field in its preset's
  material, dragged anywhere on the stage, sized and rounded from the panel;
- an editable backdrop: a solid colour or two-stop gradient (OKLCH, three directions), an image
  from disk (Choose image…, scale, offset, opacity; redrawn into Display P3, at most 2048 px), and
  text typed into the panel (size, weight, line height, ink colour) that wraps across the stage;
- the material of the preset being edited, by stage (Refraction, Frost, Face, Edge bleed, Ring
  shadow, Tint, Rim light, Bevel, with the light direction as an angle), plus a Frost macro that
  calls `setFrost`. Save writes `glass-presets.json`, Copy puts it on the clipboard, Reset (or
  Reset House/Pill) returns to the fallbacks.

Known gaps: an image's corners are square where it meets the stage's rounded corners, and dropping a file on
the stage isn't supported (Choose image… only). `tools/glass-baseline.py`'s `glass-lab` scene is
now `glass-story`.

**Since December 22, 2026** presets are named values, not the two-case enum above, and own their drop
shadows and merge distance; surfaces are assigned to them (`GlassSurface`), and a surface that morphs
(the period select opening, the ⌘ Actions palette growing out of the selection bar) mixes the two presets.
The Material view shows the app's components in place of loose glass elements. See
`docs/PLAYGROUND.md`.

*5b, done, on the untuned presets* (decided December 21, 2026: carry on with the app, tune later).
`Chrome.glassFaces` draws in `GlassPreset.pill` (pager and toolbar too, unchanged since the fallback
is their old look), and `Chrome.glassHouse` draws the house. The period select is a house with one
pill on it, in the same materials closed, moving and open; the tray, the mode 1 shell and the
crossfade between pill styles are gone from its glass version. `--buttons web` keeps them. The
other trays (dates, pager, toolbar) are still flat.

A pill on a house is raised glass (`addLiquidField(raised:)`, section 6): it samples the page with
the house drawn in. Before that it sampled the bare page and cut a hole through the frosted house.

**Step 6: rects join.** Mode 1 runs through the same stage functions with `GLASS_SHAPE = rect`.
`addLiquidGlass` takes a material (by elevation; no size adaptivity). Its divergences become
values: rim cutoff, bevel axis, nested emulation (`GLASS_NESTED`), focus ring, behind-window
fallback (`GLASS_BEHIND_WINDOW`). Mode 4 is deleted (a field with two shapes). Where modes 1 and
10 differ (rim cutoff, bevel axis, what frost scales, how strength scales the rim), each
difference is settled here with before/after renders, one at a time.

*Done December 21, 2026.* Rects needed no shader work: a field with one shape already uses the rect's
outline (`appleSupercircleSDF`), so `addLiquidGlass(material:)` draws one. The user settled the look: the
search field, the selection bar and the heat-map tooltip are houses, and the selection bar's buttons are
pills on it. Rim cutoff, bevel axis, what frost scales and strength are whatever the preset says. Modes 1
and 4, `addLiquidGlass(tint:)`, `addLiquidMetaball` and `GLASS_SHAPE` are deleted, with mode 1's nested
emulation and its behind-window fallback (glass over a transparent part of the window; Substrate's window
is opaque). `button(style: .glass)` takes a material, and `--buttons web` menus open on a house.

**Step 7: what's left.** Decide mode 7 (fold in, or leave with `MacOSControls`). Modes 8 and 9
stay.

## 4. Decisions (December 21, 2026)

1. **Appearance: light only until there's a dark theme.** The window was already `.aqua`;
   `makeCanvas` now pins the canvas's `isLightMode` too, so the window, `--snapshot` and
   `--agent-inspect` draw the same glass. (Off screen the flag used to start dark, which is why
   snapshots drew darker glass; it was never the window's active state.)
2. **Perceptual tint everywhere**, for consistency.
3. **Two surfaces by elevation** (house and pill), not size-adaptive optics. See section 2.
4. **Mode 1 vs mode 10 differences are settled in step 6** with before/after renders, not up front.

## 5. Baseline (step 0)

`tools/glass-baseline.py capture <dir>` renders nine scenes through `--agent-inspect` at 2x with
invariants asserted: the page at rest, the period select opening (mid-animation), open and
hovered, the pager hovered, the search field focused, the selection bar, the heat-map tooltip and
the glass lab. (It has since gained the playground's panels, and the page states that draw the
colors, inks, shapes and motions being made tunable: hovers, focus, filter chips, sorting, and
motions caught part way. `scenes()` lists them all.) Each is rendered 5 times (`--runs`); the script checks every run drew identical
pixels (the clock is fixed, so they must), keeps the PNG, and writes `<name>.json` with the median
`gpuExecMs` (the command buffer's GPU start to end), every run's time and the frame's metrics.

`tools/glass-baseline.py compare <before> <after>` reports differing pixels per scene
(`tools/pixdiff.mjs`, exact, exits 1 on any difference) and the change in median GPU time. It
exits 1 if any scene differs, so a zero-diff step gates on it.

Workflow for each step: `swift build`, capture into `.build/glass-baseline/<step>-before`, make
the change, build, capture `<step>-after`, compare. `.build` is ignored by git, so the sets stay
local; regenerate a "before" from the previous commit when needed.

GPU times are single frames on a shared machine; across captures the same scene has ranged from
about 1.6 to 4.2 ms. Compare medians taken back to back, and treat differences under about 0.5 ms
as noise.

Step 0 baseline (December 21, 2026, before any migration code): all nine scenes pass their
invariants and render identically across runs; median GPU time 4.0 to 5.0 ms per scene.

## 6. Polish list

Started December 21, 2026, after the period select moved onto the presets.

**Done**

- **Canvas zoom** (component browser, every story), 1x to 8x: pinch or ⌘-scroll about the pointer,
  ⌘+ ⌘− ⌘0, or the control in the stage's corner; scroll or drag the bare backdrop to pan.
  `StageZoom` over `RenderContext.withZoom`, which redraws at the larger scale. Glass keeps its
  optics: refraction, rim and shadow are in points, and a blur moves up log2(zoom) mip levels
  (`GlassBackdrop.zoomLod`; the pyramid grows from 6 to 9 levels while zoomed).
- **Chromatic dispersion**: `innerRefraction.w`, the fraction by which blue bends further than green
  and red less (`glassRefract`). Three samples, skipped at 0. The pill starts at 0.06, the house at 0.
  The outer refraction (the rim's last point) doesn't disperse.
- **Blur off at 0, Frost 0 clear.** A blur radius of 0 used to read the quarter-resolution pyramid; it
  now reads the page. Frost 0 resolves every frost-driven row to a neutral value, so it only leaves
  the bending, the light and the tint. The rows in the tables above describe the shader before this.
- **Help in the lab.** Holding H explains the control under the pointer (`DialHelp`, copy in
  `MaterialKnob.help` and `PanelHelp`). A new control needs a line there.
- **Magnification and warm/cool fringes**, after a reference the user supplied. `lens.x` scales what
  the glass shows about its centre (1 off, the lab goes to 3; fused shapes blend their centres), before
  it refracts. It enlarges the page as drawn, so sharp type softens as it grows. `lens.y` picks how
  dispersion is coloured: `spectrum` (three samples) or `warmCool` (12, `glassWarmCool`), which keeps
  fringes to red-yellow and blue-cyan with no green or magenta. Both presets leave both off.
- **Glass on glass**: raised glass samples a second backdrop, the page with the layer's other glass
  drawn in (`Compositor.encodeRaisedBackdrop`). Only the region around raised glass is redrawn and
  blurred again. Two surfaces only: raised glass doesn't see other raised glass, and labels drawn on
  the glass layer aren't in it. It replaced `GlassMaterial.over`, an emulation that lasted a day.

**Left**

- **Tune `.house` and `.pill`** in the Material view, against the real components. On the light
  canvas the house is nearly white, so the pill stands out from it only by its rim and shadow.
