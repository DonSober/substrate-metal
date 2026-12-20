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

  // Motion anchors the WAAPI animations it makes with `animation.startTime = time.now()`, a
  // virtual time on the real document timeline, which reads as long finished. Keep such a start in
  // virtual time instead; syncAnimations drives the animation from it.
  const startTime = Object.getOwnPropertyDescriptor(Animation.prototype, "startTime");
  Object.defineProperty(Animation.prototype, "startTime", {
    configurable: true,
    get() { return started.has(this) ? started.get(this) : startTime.get.call(this); },
    set(value) {
      if (typeof value !== "number") { startTime.set.call(this, value); return; }
      started.set(this, value);
      this.pause();
      this.currentTime = Math.max(0, now - value);
    },
  });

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
