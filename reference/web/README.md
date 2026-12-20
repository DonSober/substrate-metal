# Web reference captures

Taken with `tools/web-capture.mjs` from a production build of the local web working copy
(`/Users/…/Solid/Substrate`, built with `bunx --bun vite build --outDir <scratch>` and served
statically), at 1440 x 900, device scale 2, with `tools/web-clock.js` installed (Dec 20, 2026
12:00 local, each step 1/120 s, 240 steps = 2.0 s before capture). The dev server can't be used:
Solid's dev build halts in `PeriodBar` (`CLEANUP_IN_FORBIDDEN_SCOPE`).

- `rest.png`: the page at rest.
- `rest-boxes.json`: every classed element's box (`getBoundingClientRect`), used for the
  0.5 pt geometry check.

Retake with: `cd tools && SUBSTRATE_WEB=http://localhost:<port>/ node web-capture.mjs ../reference/web/rest.png --boxes ../reference/web/rest-boxes.json`

The local source is the spec. At rest its boxes equal the deployed page's; the GitHub repository
is older (two-item layout toggle, no date sizers).
