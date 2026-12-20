// Injected before the page loads. Replaces the clock so each step is exactly 1/120 s:
// performance.now, requestAnimationFrame, Date, and Web Animations (CSS and WAAPI).
(() => {
  const BASE_DATE = new Date(2026, 11, 20, 12, 0, 0).getTime(); // Dec 20, 2026, 12:00 local
  let frame = 0; // whole frames, so `now` is exactly frame / 120 s, with no drift
  let now = 0;
  let nextId = 1;
  let queue = [];
  const RealDate = Date;
  const started = new WeakMap();

  performance.now = () => now;
  window.requestAnimationFrame = (cb) => { const id = nextId++; queue.push([id, cb]); return id; };
  window.cancelAnimationFrame = (id) => { queue = queue.filter((q) => q[0] !== id); };
  // Called with `new`, a Date; called as a function, a string, as the real Date does.
  const FakeDate = function (...args) {
    const date = args.length ? new RealDate(...args) : new RealDate(BASE_DATE + now);
    return new.target ? date : date.toString();
  };
  FakeDate.prototype = RealDate.prototype;
  FakeDate.now = () => BASE_DATE + now;
  FakeDate.parse = RealDate.parse;
  FakeDate.UTC = RealDate.UTC;
  window.Date = FakeDate;

  // Web Animations run on their own timeline: pause every one and drive it from virtual time.
  const syncAnimations = () => {
    for (const a of document.getAnimations()) {
      const t = typeof a.currentTime === "number" ? a.currentTime : null;
      if (t === null) {
        continue; // a scroll timeline or an idle animation: not on the document timeline
      }
      if (!started.has(a)) {
        started.set(a, now - t);
      }
      if (a.playState !== "finished" && a.playState !== "idle") {
        a.pause();
        a.currentTime = now - started.get(a);
      }
    }
  };

  window.__clock = {
    now: () => now,
    step(n = 1) {
      for (let i = 0; i < n; i++) {
        frame += 1;
        now = (frame * 1000) / 120;
        const run = queue;
        queue = [];
        for (const [, cb] of run) { cb(now); }
        syncAnimations();
      }
    },
  };
})();
