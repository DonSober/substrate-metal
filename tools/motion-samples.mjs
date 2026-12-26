// Records samples from Motion itself, for the Swift port's tests to match.
// Run: cd tools && npm ci && node motion-samples.mjs
import { spring, inertia, keyframes, interpolate, getDefaultTransition, JSAnimation } from "motion-dom";
import { mixLinearColor } from "./node_modules/motion-dom/dist/es/utils/mix/color.mjs";
import * as easings from "motion-utils";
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

// Named easings and modifiers, 101 points each.
const easeCurves = {};
const ease101 = (f) => Array.from({ length: 101 }, (_, i) => f(i / 100));
for (const name of ["linear", "easeIn", "easeOut", "easeInOut", "circIn", "circOut", "circInOut", "backIn", "backOut", "backInOut", "anticipate"]) {
  easeCurves[name] = ease101(name === "linear" ? (p) => p : easings[name]);
}
easeCurves["steps4end"] = ease101(easings.steps(4, "end"));
easeCurves["steps4start"] = ease101(easings.steps(4, "start"));
easeCurves["mirrorBezier"] = ease101(easings.mirrorEasing(cubicBezier(0.5, 0, 0.75, 0)));
easeCurves["reverseBezier"] = ease101(easings.reverseEasing(cubicBezier(0.5, 0, 0.75, 0)));

// interpolate(): inputs sampled inside and outside the range.
const xs = Array.from({ length: 61 }, (_, i) => -50 + i * 5);
const interpolateCases = {
  simple: { input: [0, 100], output: [0, 1] },
  threeEased: { input: [0, 50, 100], output: [0, 1, 0], ease: ["easeIn", "easeOut"] },
  reversed: { input: [100, 0], output: [0, 1] },
  unclamped: { input: [0, 100], output: [10, 20], clamp: false },
  zeroDelta: { input: [0, 0, 100], output: [5, 10, 20] },
  single: { input: [40], output: [7] },
};
const interpolates = {};
for (const [name, c] of Object.entries(interpolateCases)) {
  const f = interpolate(c.input, c.output, { clamp: c.clamp ?? true, ease: c.ease?.map((e) => easings[e]) });
  interpolates[name] = { ...c, samples: xs.map((x) => ({ x, y: f(x) })) };
}

// Colour channels, 0…255.
const colorMixes = [];
for (const [a, b] of [[0, 255], [255, 0], [40, 200], [128, 128]]) {
  for (const v of [0, 0.25, 0.5, 0.75, 1, 1.2]) colorMixes.push({ a, b, v, y: mixLinearColor(a, b, v) });
}

// Keyframes generator.
const keyframeCases = {
  even: { keyframes: [0, 100, 50], duration: 600 },
  timed: { keyframes: [0, 10, 10, 90], times: [0, 0.2, 0.7, 1], ease: ["easeIn", "linear", "backOut"], duration: 1000 },
  oneEase: { keyframes: [20, -20, 40, 0], ease: "circOut", duration: 450 },
  pair: { keyframes: [3, 9], duration: 250 },
};
const keyframeSamples = {};
for (const [name, c] of Object.entries(keyframeCases)) {
  const g = keyframes({ ...c });
  keyframeSamples[name] = { ...c, samples: times(c.duration + 100).map((t) => ({ t, ...g.next(t) })) };
}

// Default transitions.
const defaults = {
  x: getDefaultTransition("x", { keyframes: [0, 1] }),
  scaleTo0: getDefaultTransition("scale", { keyframes: [1, 0] }),
  scaleTo1: getDefaultTransition("scale", { keyframes: [0, 1] }),
  opacity: getDefaultTransition("opacity", { keyframes: [0, 1] }),
  threeKeyframes: getDefaultTransition("x", { keyframes: [0, 1, 0] }),
};

// Delay and repeat, as an animation plays them.
const trackCases = {
  tweenLoop: { keyframes: [0, 100], duration: 300, ease: "easeIn", repeat: 2, repeatDelay: 100, delay: 50 },
  tweenReverse: { keyframes: [0, 100], duration: 300, ease: "easeIn", repeat: 3, repeatType: "reverse" },
  tweenReverseDelay: { keyframes: [0, 100], duration: 300, ease: "easeOut", repeat: 1, repeatType: "reverse", repeatDelay: 120 },
  tweenMirror: { keyframes: [0, 100], duration: 300, ease: "easeIn", repeat: 2, repeatType: "mirror" },
  springMirror: { keyframes: [0, 100], type: "spring", stiffness: 300, damping: 10, repeat: 2, repeatType: "mirror" },
  springLoopDelay: { keyframes: [0, 100], type: "spring", visualDuration: 0.3, bounce: 0.2, repeat: 1, delay: 200 },
  keyframesReverse: { keyframes: [0, 80, 20], times: [0, 0.3, 1], duration: 500, repeat: 2, repeatType: "reverse" },
};
const tracks = {};
for (const [name, c] of Object.entries(trackCases)) {
  const anim = new JSAnimation({ ...c, autoplay: false });
  tracks[name] = { options: c, samples: times(3500).map((t) => ({ t, ...anim.sample(t) })) };
  anim.stop();
}

mkdirSync("../Tests/ZeroKitMotionTests/Fixtures", { recursive: true });
writeFileSync("../Tests/ZeroKitMotionTests/Fixtures/motion-samples.json", JSON.stringify({ motion: "15.0.3", springs, retargets, beziers, inertias, easeCurves, interpolates, colorMixes, keyframeSamples, defaults, tracks }));
console.log("wrote samples for", Object.keys(springs).length, "springs,", Object.keys(inertias).length, "inertias");
