// Interaction: brush, click, hold, shake, breath. Port of christmas/python/play.py.
import { clamp, smooth, mod } from './film.js';

const FINALE = 8;

export class Play {
  /** score: Score; sound(name, speed, pan, gain): plays a sample. */
  constructor(score, sound) { Object.assign(this, { score, sound, force: 1, breath: 0, pointer: null, lastNote: 0 }); this.clear(); }

  clear() {
    this.uv = null; this.v = [0, 0]; this.push = 0; this.glow = 0; this.down = false; this.hold = 0; this.power = 0; this.hit = null;
    this.bursts = Array.from({ length: 4 }, () => ({ p: [0, 0, 0], age: -1, power: 0, scale: 1 }));
    this.next = 0; this.shaking = 0; this.dust = 0; this.wind = 0; this.step = -1; this.last = 0; this.cursor = [.5, .5, 0, 0];
  }

  // Input, x and y from 0 to 1 with y pointing up. leave() when the pointer is gone.
  move(x, y) { this.pointer = { x, y, down: this.pointer?.down || false }; }
  press(x, y) { this.pointer = { x, y, down: true }; this.hit = [x, y]; this.uv ??= [x, y]; }
  release() { if (this.pointer) this.pointer.down = false; }
  leave() { this.pointer = null; }

  /** The pitch classes sounding at this moment, so that every click is in tune. */
  harmony(T) {
    const { t, midi, vel } = this.score, w = new Float64Array(12);
    for (const [back, ahead] of [[1.4, .1], [2.8, .5], [6, 6]]) {
      w.fill(0);
      for (let i = 0; i < t.length; i++) { const d = mod(t[i] - T + 150, 300) - 150; if (d > -back && d < ahead) w[midi[i] % 12] += vel[i] * Math.exp(Math.min(d, 0) / 1.5); }
      const top = Math.max(...w, 1e-6), keep = [...w.keys()].filter(i => w[i] > .22 * top);
      if (keep.length >= 2) return keep;
    }
    return [10, 2, 5];
  }

  /** height 0..1 = low to high. */
  ring(T, height, pan, gain) {
    const classes = this.harmony(T), want = 70 + 28 * height; let best = 82, d = 1e9;
    for (let m = 70; m < 99; m++) if (classes.includes(m % 12)) { const e = Math.abs(m - want) + (m === this.lastNote ? 3 : 0); if (e < d) { d = e; best = m; } }
    this.lastNote = best;
    this.sound('chime', 2 ** ((best - 82) / 12), pan, gain * (best > 88 ? .8 : 1));
  }

  shake(T) { this.shaking = this.dust = 1; for (let i = 0; i < 5; i++) this.ring(T, .15 + .2 * i, -.8 + .4 * i, .16); }

  strike(T, scene, x, y, point, dist, half, power) {
    const fire = scene === FINALE && y > .38; let p = point(x, y, dist);
    if (fire) {                                  // a rocket in the night sky behind the town
      const near = point(x, y, 1), eye = point(.5, .5, 0), d = near.map((a, i) => a - eye[i]), k = d[2] < -1e-3 ? (-1.9 - eye[2]) / d[2] : dist;
      p = eye.map((e, i) => e + d[i] * k);
      this.sound('pop', .85 + .4 * y, .8 * (2 * x - 1), .55);
    }
    this.bursts[this.next] = { p, age: 0, power: power * (fire ? .35 : 1), scale: Math.max(half * .52, .05) };
    this.next = (this.next + 1) % 4;
    this.ring(T, .1 + .85 * y, 2 * x - 1, .34);
    if (power > 1.2) this.ring(T, Math.min(.35 + .85 * y, 1), 1 - 2 * x, .30);
  }

  update(film, T, dt, scene, { pos, fwd, right, up, tx, ty, focus: dist }) {
    const now = performance.now() / 1000, real = clamp(now - this.last, 1e-3, .1); this.last = now;
    const m = this.pointer, half = tx * dist, fade = tau => Math.exp(-real / tau), uF = film.uF, put = (k, ...x) => uF.set(x, 4 * k);
    const point = (x, y, d) => { const a = (2 * x - 1) * tx * d, b = (2 * y - 1) * ty * d; return pos.map((p, i) => p + fwd[i] * d + right[i] * a + up[i] * b); };
    let speed = 0;
    if (m) {
      if (this.uv) {
        const k = 1 - fade(.05), v = [(m.x - this.uv[0]) * 2 * tx * dist / real, (m.y - this.uv[1]) * 2 * ty * dist / real];
        this.v = this.v.map((a, i) => a + (clamp(v[i], -2.6 * half, 2.6 * half) - a) * k);
      }
      this.uv = [m.x, m.y]; speed = Math.hypot(...this.v) / Math.max(half, 1e-3);
    } else { this.v = [0, 0]; this.uv = null; }
    this.push = m ? Math.max(Math.min(speed / .9, 1), this.push * fade(.18)) : this.push * fade(.1);
    this.glow += ((m ? .55 + .45 * this.push : 0) - this.glow) * (1 - fade(.15));
    const down = !!m?.down;
    this.hold += ((down ? 1 : 0) - this.hold) * (1 - fade(down ? .5 : .12));
    if (this.hit) { this.strike(T, scene, ...this.hit, point, dist, half, .8); this.power = 0; this.hit = null; }
    if (this.down && !down && this.power > .35 && this.uv0) this.strike(T, scene, ...this.uv0, point, dist, half, .7 + 1.1 * this.power);     // the longer the hold, the wider the burst
    if (m) {
      const step = Math.floor(T / (film.BAR / 16));                       // chimes of the brush fall on sixteenths
      if (this.push > .4 && step !== this.step && dt > 0 && !down) this.ring(T, .15 + .8 * m.y, 2 * m.x - 1, .05 + .10 * this.push);
      this.step = step; this.uv0 = [m.x, m.y];
    }
    if (down) this.power = this.hold; else if (!this.down) this.power = 0;
    this.down = down;
    for (const b of this.bursts) if (b.age >= 0) b.age = b.age < 3.6 ? b.age + dt : -1;
    this.shaking = Math.max(this.shaking - dt / .9, 0); this.dust = Math.max(this.dust - dt / 3.4, 0);
    const blow = clamp(this.breath * 12 - .15, 0, 1.5);
    this.wind += (blow - this.wind) * (1 - fade(blow > this.wind ? .12 : .5));

    const k = this.push * this.force, vel = right.map((r, i) => r * this.v[0] + up[i] * this.v[1]);
    put(10, ...(this.uv ? point(...this.uv, dist) : [0, -99, 0]), Math.max(.14 * half, .02));
    put(11, ...vel, k);
    this.bursts.forEach((b, i) => { put(12 + i, ...b.p, b.age); uF[120 + i] = b.power * this.force; uF[124 + i] = b.scale; });
    put(24, ...fwd.map((f, i) => f * this.wind * 1.4 * dist + vel[i] * .25 * k + (i === 1 ? .3 * this.wind * dist : 0)), this.hold * this.force);
    const c = new Date();
    uF[105] = this.shaking * this.force; uF[106] = this.dust; uF[107] = (c.getHours() * 3600 + c.getMinutes() * 60 + c.getSeconds()) / 86400;
    this.cursor = [...(this.uv || this.cursor.slice(0, 2)), this.glow, this.hold];
  }

  /** Which caption is visible at this bar: [index, opacity]. Number 7 is written in the sky, so it is not repeated. */
  static caption(chapters, bar) {
    let i = 0; while (i + 1 < chapters.length && chapters[i + 1][0] <= bar) i++;
    if (i === 7) return [-1, 0];
    const s = bar - chapters[i][0], [a, b] = i === 0 ? [1.4, 6.2] : [.5, 4];
    return [i, smooth(s - a) * (1 - smooth(s - b))];
  }
}
