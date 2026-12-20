// Stacks horizontal crops of several PNGs into one image: node strip.mjs out.png x y w h in1.png in2.png ...
import { PNG } from "pngjs";
import { readFileSync, writeFileSync } from "node:fs";
const [out, x, y, w, h, ...inputs] = process.argv.slice(2);
const [X, Y, W, H] = [x, y, w, h].map(Number);
const dst = new PNG({ width: W, height: H * inputs.length });
inputs.forEach((file, i) => {
  const src = PNG.sync.read(readFileSync(file));
  PNG.bitblt(src, dst, X, Y, W, H, 0, i * H);
});
writeFileSync(out, PNG.sync.write(dst));
let prev = null;
inputs.forEach((file) => {
  const src = PNG.sync.read(readFileSync(file));
  let diff = 0;
  if (prev) for (let r = Y; r < Y + H; r++) for (let c = X; c < X + W; c++) { const i = (src.width * r + c) * 4; if (src.data[i] !== prev.data[i] || src.data[i + 1] !== prev.data[i + 1] || src.data[i + 2] !== prev.data[i + 2] || src.data[i + 3] !== prev.data[i + 3]) diff++; }
  console.log(file, prev ? `${diff} px differ from previous` : "first");
  prev = src;
});
