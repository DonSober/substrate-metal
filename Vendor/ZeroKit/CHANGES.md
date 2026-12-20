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

Still to add in this milestone: per-corner radii (the pager's 4 pt inner corners), rounded clips,
blur on small groups.
