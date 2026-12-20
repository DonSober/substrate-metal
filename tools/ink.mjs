// Ink extents (device px) of dark pixels in a region, per image: node ink.mjs x y w h a.png [b.png ...]
import { readFileSync } from "node:fs";
import { PNG } from "pngjs";
const [x, y, w, h, ...files] = process.argv.slice(2);
for (const f of files) {
  const p = PNG.sync.read(readFileSync(f));
  let top = 1e9, bottom = -1, left = 1e9, right = -1;
  for (let j = +y; j < +y + +h; j++) for (let i = +x; i < +x + +w; i++) {
    const k = (j * p.width + i) * 4;
    if ((p.data[k] + p.data[k + 1] + p.data[k + 2]) / 3 < 180) {
      top = Math.min(top, j); bottom = Math.max(bottom, j); left = Math.min(left, i); right = Math.max(right, i);
    }
  }
  console.log(f.split("/").pop(), { top, bottom, left, right });
}
