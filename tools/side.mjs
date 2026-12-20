// Crops the same region (device pixels) from one or more PNGs and lays the crops side by side,
// optionally zoomed with nearest-neighbour sampling, for comparing ours with the web.
//
//   node side.mjs out.png x y w h [--zoom N] a.png [b.png ...]
import { readFileSync, writeFileSync } from "node:fs";
import { PNG } from "pngjs";

const args = process.argv.slice(2);
let zoom = 1;
const zi = args.indexOf("--zoom");
if (zi >= 0) {
  zoom = Number(args[zi + 1]);
  args.splice(zi, 2);
}
const [out, xs, ys, ws, hs, ...inputs] = args;
if (!out || !inputs.length) {
  console.error("usage: node side.mjs out.png x y w h [--zoom N] a.png [b.png ...]");
  process.exit(64);
}
const [x, y, w, h] = [xs, ys, ws, hs].map(Number);
const gap = 8;
const img = new PNG({ width: inputs.length * w * zoom + (inputs.length - 1) * gap, height: h * zoom });
img.data.fill(255);
inputs.forEach((file, i) => {
  const src = PNG.sync.read(readFileSync(file));
  const ox = i * (w * zoom + gap);
  for (let py = 0; py < h * zoom; py++) {
    for (let px = 0; px < w * zoom; px++) {
      const sx = x + Math.floor(px / zoom);
      const sy = y + Math.floor(py / zoom);
      if (sx < 0 || sy < 0 || sx >= src.width || sy >= src.height) continue;
      const s = (sy * src.width + sx) * 4;
      const d = (py * img.width + ox + px) * 4;
      for (let c = 0; c < 4; c++) img.data[d + c] = src.data[s + c];
    }
  }
});
writeFileSync(out, PNG.sync.write(img));
