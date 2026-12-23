// Exact pixel comparison of two PNGs of the same size: how many pixels differ at all, the largest
// channel difference, and the box they fall in. Exits 1 when any pixel differs (or sizes differ),
// so a zero-diff step can gate on it.
//   node pixdiff.mjs a.png b.png [--tolerance 0]
import { readFileSync } from "node:fs";
import { PNG } from "pngjs";

const args = process.argv.slice(2);
const tolIndex = args.indexOf("--tolerance");
const tolerance = tolIndex >= 0 ? +args[tolIndex + 1] : 0;
const [a, b] = tolIndex >= 0 ? args.filter((_, i) => i !== tolIndex && i !== tolIndex + 1) : args;
const A = PNG.sync.read(readFileSync(a));
const B = PNG.sync.read(readFileSync(b));
if (A.width !== B.width || A.height !== B.height) {
  console.log(JSON.stringify({ sizeMismatch: [[A.width, A.height], [B.width, B.height]] }));
  process.exit(1);
}
let differing = 0, maxDelta = 0;
let minX = Infinity, minY = Infinity, maxX = -1, maxY = -1;
for (let y = 0; y < A.height; y++) {
  for (let x = 0; x < A.width; x++) {
    const k = (y * A.width + x) * 4;
    const d = Math.max(Math.abs(A.data[k] - B.data[k]), Math.abs(A.data[k + 1] - B.data[k + 1]),
                       Math.abs(A.data[k + 2] - B.data[k + 2]), Math.abs(A.data[k + 3] - B.data[k + 3]));
    if (d > tolerance) {
      differing++;
      minX = Math.min(minX, x); minY = Math.min(minY, y); maxX = Math.max(maxX, x); maxY = Math.max(maxY, y);
    }
    maxDelta = Math.max(maxDelta, d);
  }
}
const box = differing ? { x: minX, y: minY, w: maxX - minX + 1, h: maxY - minY + 1 } : null;
console.log(JSON.stringify({ differing, maxDelta, box }));
process.exit(differing ? 1 : 0);
