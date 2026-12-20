# Local changes to ZeroKit

1. `ZeroKitCore/Typography/GeistFonts.swift` (new): registers bundled Geist and Geist Mono TTFs for
   the process and resolves PostScript names.
2. `GlyphAtlas.font(role:sizePt:)`: uses Geist for every role when registered (mono roles use
   GeistMono; serif falls back to Geist Medium). Falls back to the system font otherwise.
3. `RenderContext.textEditor(...)`: new `leadingInsetPt` (default 0), the mirror of
   `trailingInsetPt`, so a field can keep an icon inside its own glass (Substrate's search field).

Still to add in this milestone: letter-spacing per size, rounded clips, blur on small groups.
