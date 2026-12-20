// Captures the web reference at 1440x900, 2x, with the fixed clock.
//   node web-capture.mjs ../shots/web/rest.png [--boxes ../shots/web/rest-boxes.json] [--scroll 600]
//     [--pointer 700,690:700,740 [--at 90]]  rest the pointer at each point in turn (settling
//     between), then capture --at ms after the last move
//     [--after 640,540]  then move the pointer to each point in turn (after the clicks)
//     [--click 374,643:374,695]  then click each point in turn (settling between); --at counts
//     from the last click
//     [--type jun<<<]  then focus the search and type each character in turn (settling
//     between; "<" is Backspace); --at counts from the last key
import { chromium } from "playwright";
import { readFileSync, mkdirSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import { pathToFileURL } from "node:url";

export const URL_WEB = process.env.SUBSTRATE_WEB ?? "https://table-morph-perf-substrate.dossier-prance-0w.workers.dev/";
export const VIEWPORT = { width: 1440, height: 900 };

export async function openWeb({ headless = true } = {}) {
  const browser = await chromium.launch({ channel: "chrome", headless });
  const context = await browser.newContext({ viewport: VIEWPORT, deviceScaleFactor: 2, reducedMotion: "no-preference" });
  const page = await context.newPage();
  await page.addInitScript({ content: readFileSync(new URL("./web-clock.js", import.meta.url), "utf8") });
  await page.goto(URL_WEB, { waitUntil: "networkidle" });
  await page.evaluate(() => window.__clock.step(240)); // two seconds: layout, fonts and entrances settle
  return { browser, page, step: (n) => page.evaluate((k) => window.__clock.step(k), n) };
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [, , out, ...flags] = process.argv;
  const option = (name) => { const i = flags.indexOf(name); return i >= 0 ? flags[i + 1] : undefined; };
  const boxesOut = option("--boxes");
  const scroll = Number(option("--scroll") ?? 0);
  const pointer = (option("--pointer") ?? "").split(":").filter(Boolean).map((p) => p.split(",").map(Number));
  const atMs = Number(option("--at") ?? 0);
  const clicks = (option("--click") ?? "").split(":").filter(Boolean).map((p) => p.split(",").map(Number));
  const after = (option("--after") ?? "").split(":").filter(Boolean).map((p) => p.split(",").map(Number));
  const typed = [...(option("--type") ?? "")];
  if (!out) { console.error("usage: node web-capture.mjs out.png [--boxes out.json] [--scroll y]"); process.exit(64); }
  const { browser, page, step } = await openWeb();
  if (scroll) {
    await page.evaluate((y) => { document.querySelector(".panel").scrollTop = y; }, scroll);
    await step(12);
  }
  for (const [i, [x, y]] of pointer.entries()) {
    await page.mouse.move(x, y);
    await step(i < pointer.length - 1 || clicks.length || after.length ? 60 : Math.round((atMs * 120) / 1000));
  }
  for (const [i, [x, y]] of clicks.entries()) {
    await page.mouse.click(x, y);
    await step(i < clicks.length - 1 || after.length || typed.length ? 60 : Math.round((atMs * 120) / 1000));
  }
  for (const [i, [x, y]] of after.entries()) {
    await page.mouse.move(x, y);
    await step(i < after.length - 1 || typed.length ? 60 : Math.round((atMs * 120) / 1000));
  }
  if (typed.length) {
    await page.focus(".search-field-input");
    await step(12);
  }
  for (const [i, key] of typed.entries()) {
    await page.keyboard.press(key === "<" ? "Backspace" : key);
    await step(i < typed.length - 1 ? 60 : Math.round((atMs * 120) / 1000));
  }
  mkdirSync(dirname(out), { recursive: true });
  await page.screenshot({ path: out });
  if (boxesOut) {
    const dump = await page.evaluate(() => {
      const items = [];
      for (const el of document.querySelectorAll("*")) {
        const cls = typeof el.className === "string" ? el.className : "";
        if (!cls) { continue; }
        const r = el.getBoundingClientRect();
        if (r.width === 0 || r.height === 0) { continue; }
        items.push({ tag: el.tagName.toLowerCase(), cls, x: r.x, y: r.y, w: r.width, h: r.height, text: (el.children.length === 0 ? el.textContent : "").slice(0, 40) });
      }
      return items;
    });
    mkdirSync(dirname(boxesOut), { recursive: true });
    writeFileSync(boxesOut, JSON.stringify(dump, null, 1));
    console.log("boxes:", dump.length);
  }
  console.log("clock now:", await page.evaluate(() => window.__clock.now()), "date:", await page.evaluate(() => new Date().toString()));
  await browser.close();
}
