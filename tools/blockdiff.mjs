// Mean absolute RGB difference per block between two PNGs inside a region; lists the worst blocks.
//   node blockdiff.mjs a.png b.png x y w h [block=20] [top=15]
import { readFileSync } from "node:fs";
import { PNG } from "pngjs";
const [a, b, x, y, w, h, bs = 20, top = 15] = process.argv.slice(2);
const A = PNG.sync.read(readFileSync(a)), B = PNG.sync.read(readFileSync(b));
const blocks = [];
let total = 0, n = 0;
for (let by = +y; by < +y + +h; by += +bs) for (let bx = +x; bx < +x + +w; bx += +bs) {
  let s = 0, c = 0;
  for (let j = by; j < Math.min(by + +bs, +y + +h); j++) for (let i = bx; i < Math.min(bx + +bs, +x + +w); i++) {
    const k = (j * A.width + i) * 4;
    s += (Math.abs(A.data[k] - B.data[k]) + Math.abs(A.data[k + 1] - B.data[k + 1]) + Math.abs(A.data[k + 2] - B.data[k + 2])) / 3;
    c++;
  }
  total += s; n += c;
  blocks.push({ x: bx, y: by, d: +(s / c).toFixed(2) });
}
console.log("mean", (total / n).toFixed(3));
for (const bl of blocks.sort((p, q) => q.d - p.d).slice(0, +top)) console.log(bl);
