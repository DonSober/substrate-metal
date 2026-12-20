# Web reference captures

Taken with `tools/web-capture.mjs` against https://table-morph-perf-substrate.dossier-prance-0w.workers.dev/
at 1440 x 900, device scale 2, with `tools/web-clock.js` installed (Dec 20, 2026 12:00 local, each
step 1/120 s, 240 steps = 2.0 s before capture).

- `rest.png`: the page at rest.
- `rest-boxes.json`: every classed element's box (`getBoundingClientRect`), used for the
  0.5 pt geometry check.

Retake with: `cd tools && node web-capture.mjs rest ../reference/web/rest.png --boxes ../reference/web/rest-boxes.json`
