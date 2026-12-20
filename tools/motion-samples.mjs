// Records samples from Motion itself, for the Swift port's tests to match.
// Run: cd tools && npm i && node motion-samples.mjs
import { spring, inertia } from "motion-dom";
import { cubicBezier } from "motion-utils";
import { writeFileSync, mkdirSync } from "node:fs";

const STEP = 1000 / 120;
const times = (ms) => Array.from({ length: Math.floor(ms / STEP) + 1 }, (_, i) => i * STEP);

const springConfigs = {
  reshape: { stiffness: 305, damping: 35, mass: 1 },
  showMore: { stiffness: 351, damping: 40, mass: 2.5 },
  headerTab: { visualDuration: 0.2, bounce: 0 },
  selectionBar: { visualDuration: 0.25, bounce: 0 },
  hoverPill: { visualDuration: 0.2, bounce: 0 },
  underdamped: { visualDuration: 0.3, bounce: 0.25 },
  durationBounce: { duration: 800, bounce: 0.3 },
  overdamped: { visualDuration: 0.3, bounce: -0.5 },
  defaults: {},
  heavyOverdamped: { stiffness: 1000, damping: 200, mass: 1 },
  withVelocity: { stiffness: 305, damping: 35, mass: 1, velocity: 500 },
};

const springs = {};
for (const [name, cfg] of Object.entries(springConfigs)) {
  const from = 0;
  const to = name === "showMore" ? 1 : 100;
  const g = spring({ keyframes: [from, to], ...cfg });
  const samples = times(2500).map((t) => {
    const s = g.next(t);
    return { t, value: s.value, done: s.done, velocity: g.velocity(t) };
  });
  springs[name] = { options: { from, to, ...cfg }, samples };
}

// Retarget mid-flight: sample at 60 ms, aim at a new target with the spring's velocity.
const retargets = {};
for (const name of ["reshape", "showMore", "headerTab"]) {
  const cfg = springConfigs[name];
  const g = spring({ keyframes: [0, 100], ...cfg });
  const at = 60;
  const v = g.velocity(at);
  const value = g.next(at).value;
  g.retarget([value, 40], v);
  retargets[name] = {
    options: { from: 0, to: 100, ...cfg }, retargetAt: at, newTo: 40, fromValue: value, velocity: v,
    samples: times(1500).map((t) => { const s = g.next(t); return { t, value: s.value, done: s.done, velocity: g.velocity(t) }; }),
  };
}

const beziers = {};
for (const curve of [[0.25, 1, 0.5, 1], [0.2, 0, 0, 1], [0.42, 0, 1, 1], [0.25, 0.1, 0.25, 1]]) {
  const f = cubicBezier(...curve);
  beziers[curve.join(",")] = Array.from({ length: 101 }, (_, i) => ({ x: i / 100, y: f(i / 100) }));
}

const inertias = {};
const inertiaConfigs = {
  free: { keyframes: [0, 0], velocity: 1000 },
  bounds: { keyframes: [250, 250], velocity: 2000, min: 0, max: 300 },
  custom: { keyframes: [10, 10], velocity: -800, power: 0.5, timeConstant: 200 },
};
for (const [name, cfg] of Object.entries(inertiaConfigs)) {
  const g = inertia(cfg);
  inertias[name] = {
    options: { from: cfg.keyframes[0], velocity: cfg.velocity, power: cfg.power, timeConstant: cfg.timeConstant, min: cfg.min, max: cfg.max },
    samples: times(3000).map((t) => { const s = g.next(t); return { t, value: s.value, done: s.done }; }),
  };
}

mkdirSync("../Tests/SubstrateMotionTests/Fixtures", { recursive: true });
writeFileSync("../Tests/SubstrateMotionTests/Fixtures/motion-samples.json", JSON.stringify({ motion: "15.0.3", springs, retargets, beziers, inertias }));
console.log("wrote samples for", Object.keys(springs).length, "springs,", Object.keys(inertias).length, "inertias");
