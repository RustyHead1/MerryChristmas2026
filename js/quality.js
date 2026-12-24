// Picture quality: a ladder of particle counts and picture sizes, climbed by measured GPU time.
// h is the height of a 16:9 picture with as many pixels; the picture is never larger than the window.
// tau: size of the table with the depth of everything along the view, as [pixels, layers].
export const LEVELS = [
  { name: 'Minimal', h: 432, n: .25e6, grid: 64, tau: [120 * 68, 64] }, { name: 'Lowest', h: 540, n: .5e6, grid: 96, tau: [160 * 90, 96] }, { name: 'Low', h: 720, n: 1e6, grid: 128, tau: [200 * 112, 128] },
  { name: 'Medium', h: 900, n: 1.7e6, grid: 128 }, { name: 'High', h: 1080, n: 2.6e6, grid: 160 }, { name: 'Very high', h: 1080, n: 4e6, grid: 192 }, { name: 'Ultra', h: 1440, n: 5e6, grid: 192 }, { name: 'Extreme', h: 2160, n: 6e6, grid: 192 }];
for (const l of LEVELS) l.tau ??= [240 * 135, 128];
export const FRAME = 1000 / 60;

export class Quality {
  /** max: most particles the graphics card can hold. phone, tablet: limits for memory, heat and battery. */
  constructor(max, { phone = false, tablet = false } = {}) {
    this.levels = LEVELS.filter((l, i) => i === 0 || (l.n <= max * 1.01 && !(phone && l.n > 3e6)));
    this.auto = true; this.cap = phone ? 3 : tablet ? 4 : 99; this.share = .6;
    this.top = 1080; this.i = Math.min(phone ? 1 : 2, this.levels.length - 1); this.blocked = new Map(); this.tries = new Map(); this.reset();
  }
  /** Rough share of a frame that a level costs, only used to predict the next step. */
  cost(l) { const h = Math.min(l.h, this.top); return .3 + l.n / 1e6 * .95 + h * h * 1.78 / 1e6 * .55 + (l.grid / 192) ** 3 * 1.1 + l.tau[0] * l.tau[1] / 4147200 * .3; }
  get level() { return this.levels[this.i]; }
  /** The highest level that would fit into this many milliseconds, judged by a measurement at the present one. */
  fit(gpu, ms) { let k = 0; this.levels.forEach((l, i) => { if (i <= this.cap && gpu * this.cost(l) / this.cost(this.level) < ms) k = i; }); return k; }
  guess(gpu) { this.i = this.fit(gpu, FRAME * this.share); this.reset(); }
  set(i) { this.auto = i < 0; if (i >= 0) this.i = Math.min(i, this.levels.length - 1); this.reset(); }
  reset() { this.late = this.calm = this.since = 0; }
  /** Once per frame. gpu and frame in ms; cut: a hard cut, the moment to climb unseen. Returns true when the level changed. */
  step(gpu, frame, cut) {
    if (!this.auto || frame > 1500) return false;                      // longer gaps: the page was in the background
    const dt = Math.min(frame, 250) / 1000, now = performance.now(); this.since += dt;
    if (this.since < 1.2) return false;
    // A slow frame only counts when the graphics card is busy. Otherwise the browser itself is slow, as in battery saving mode
    const over = gpu > FRAME * .92 || (frame > FRAME * 1.45 && gpu > FRAME * .6);
    this.late = Math.max(this.late + (over ? dt : -dt * .5), 0);
    if (this.late > (gpu > FRAME * 1.6 ? .5 : 1.2) && this.i > 0) { const n = this.tries.get(this.i) || 0; this.tries.set(this.i, n + 1); this.blocked.set(this.i, now + 90000 * 3 ** n); this.i = Math.min(this.i - 1, this.fit(gpu, FRAME * .8)); this.reset(); return true; }
    const up = this.i < this.cap ? this.levels[this.i + 1] : null;
    this.calm = up && !over && gpu * this.cost(up) / this.cost(this.level) < FRAME * (this.share + .08) && now > (this.blocked.get(this.i + 1) || 0) ? this.calm + dt : 0;
    if (this.calm > 3 && (cut || this.calm > 14)) { this.i++; this.reset(); return true; }
    return false;
  }
}
