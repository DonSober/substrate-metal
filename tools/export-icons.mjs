// Exports the web app's icons (each `function XIcon` in src/icons.tsx returns one <svg>) as
// standalone SVG for the app bundle, with `currentColor` left in place: the app tints them.
// Same rewrite as the AppKit app's Scripts/export-docs.ts. Run from tools/:
//   node export-icons.mjs "../../../../Solid/Substrate"
import { mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";

const web = resolve(process.argv[2] ?? "../../../../Solid/Substrate");
const out = resolve(import.meta.dirname, "../Sources/Substrate/Resources/Icons");
const source = readFileSync(`${web}/src/icons.tsx`, "utf8");
const oklch = {
  "oklch(73.92% 0.1576 235.34)": "#3FB7F0",
  "oklch(66.9% 0.1837 248.81)": "#2C9AF0",
};

mkdirSync(out, { recursive: true });
for (const file of readdirSync(out)) if (file.endsWith(".svg")) rmSync(`${out}/${file}`);
let count = 0;
for (const [, name, body] of source.matchAll(/function (\w+)Icon\(props: IconProps\) \{\s*return \(([\s\S]*?)\);\n\}/gu)) {
  if (!body.trim().startsWith("<svg")) continue; // wrappers such as ChevronRightIcon
  let svg = body
    .replaceAll(/\{\.\.\.props\}/gu, "")
    .replaceAll(/\{\/\*[\s\S]*?\*\/\}/gu, "")
    .replace("<svg", '<svg xmlns="http://www.w3.org/2000/svg"');
  for (const [from, to] of Object.entries(oklch)) svg = svg.replaceAll(from, to);
  if (/[{}]/u.test(svg)) throw new Error(`${name}Icon has an expression the export can't write`);
  writeFileSync(`${out}/${name}.svg`, `${svg.trim()}\n`);
  count++;
}
console.log(`wrote ${count} icons to ${out}`);
