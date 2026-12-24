// The director: timeline, cameras, light and everything driven by the score. Port of christmas/python/film.py.
// The picture depends only on the time, so any moment can be reached directly and the loop is seamless.
import { sceneSky } from './sky.js';

const FPS = 60, TAU = 2 * Math.PI;
export const clamp = (x, a, b) => Math.min(Math.max(x, a), b);
export const smooth = x => { x = clamp(x, 0, 1); return x * x * (3 - 2 * x); };
export const mod = (x, y) => x - y * Math.floor(x / y);
export const dist = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1], a[2] - b[2]);

function mix(a, b, t) {
  if (Array.isArray(a) && Array.isArray(b)) return a.map((x, i) => mix(x, b[i], t));
  if (typeof a !== 'number' || typeof b !== 'number') return t > .5 ? b : a;
  return a + (b - a) * t;
}

/** Cubic Hermite through the keys, at rest at both ends. */
function curve(keys, x) {
  const n = keys.length;
  if (x <= keys[0][0]) return keys[0][1];
  if (x >= keys[n - 1][0]) return keys[n - 1][1];
  let i = 1; while (x >= keys[i][0]) i++;
  const [xa, a] = keys[i - 1], [xb, b] = keys[i], h = xb - xa, t = (x - xa) / h, vec = Array.isArray(a), get = (k, c) => vec ? keys[k][1][c] : keys[k][1];
  const slope = (k, c) => {
    if (k === 0 || k === n - 1) return 0;
    const x0 = keys[k - 1][0], x1 = keys[k][0], x2 = keys[k + 1][0], u = (get(k, c) - get(k - 1, c)) / (x1 - x0), v = (get(k + 1, c) - get(k, c)) / (x2 - x1);
    return (u * (x2 - x1) + v * (x1 - x0)) / (x2 - x0);
  };
  const one = c => {
    const p = get(i - 1, c), q = get(i, c), m0 = slope(i - 1, c) * h, m1 = slope(i, c) * h, t2 = t * t, t3 = t2 * t;
    return (2 * t3 - 3 * t2 + 1) * p + (t3 - 2 * t2 + t) * m0 + (3 * t2 - 2 * t3) * q + (t3 - t2) * m1;
  };
  return vec ? a.map((_, c) => one(c)) : one(0);
}

/** Per-frame envelopes of the music, baked by build/export.py. */
export class Score {
  constructor(buffer) {
    const [steps, notes] = new Uint32Array(buffer, 0, 2); let o = 8;
    const take = (T, n) => { const a = new T(buffer, o, n); o += a.byteLength; return a; };
    this.steps = steps;
    this.t = take(Float32Array, notes);
    [this.kick, this.bell, this.energy, this.grow] = [1.2, 1.2, 1.2, 1].map(top => Float32Array.from(take(Uint16Array, steps), x => x / 65535 * top));
    this.band = Array.from({ length: 16 }, () => Float32Array.from(take(Uint8Array, steps), x => x / 255 * 1.3));
    this.midi = take(Uint8Array, notes); this.vel = Float32Array.from(take(Uint8Array, notes), x => x / 255 * 1.5);
  }
  at(a, t) { const x = mod(t, this.steps / FPS) * FPS, i = Math.floor(x), p = a[i % this.steps]; return p + (a[(i + 1) % this.steps] - p) * (x - i); }
}

// Framing for upright phones, per shot [width, right, up], evenly spaced from its start to its end. See upright()
const UPRIGHT = [
  [[.70, 0, 0], [1.02, 0, 0]], [[.72, .04, .20], [.80, 0, .20]], [[.75, .10, .20], [.68, .10, .30]], [[.62, 0, .40]], [[.86, 0, .40], [.80, 0, .40]],
  [[.80, 0, .15]], [[.86, 0, .25], [.80, .10, .40]], [[1, .04, .74]], [[.76, .12, .30]], [[.80, -.12, .30]],
  [[.80, -.25, .15], [.86, .14, .15]], [[.80, .46, .20], [.90, .62, .20]], [[.92, -.08, .72], [.94, .06, .72], [.86, -.34, .50]], [[.70, .12, .10], [.94, .10, .10]], [[.68, 0, .30]],
  [[.84, -.10, .15], [.84, -.24, .15]], [[.76, .04, .10], [.80, 0, .10]], [[.94, -.02, .10], [.98, .10, .10], [.55, 0, 0]], [[.86, 0, .40], [.72, 0, .40]], [[.92, 0, 0], [.64, 0, .35]],
  [[.64, 0, .35]], [[.75, 0, 0]], [[.80, 0, 0], [.75, 0, .20]], [[.62, 0, .42], [.58, 0, .10]], [[.70, 0, 0]]];

const unit = v => { const n = Math.hypot(...v) || 1; return v.map(x => x / n); };
const frameOf = f => { const h = Math.hypot(f[0], f[2]) || 1e-6, r = [-f[2] / h, 0, f[0] / h]; return [r, [r[1] * f[2] - r[2] * f[1], r[2] * f[0] - r[0] * f[2], r[0] * f[1] - r[1] * f[0]]]; };

function integral(f, lo, hi, step = 1 / 60) {
  const n = Math.ceil((hi + step - lo) / step - 1e-9), s = new Float64Array(n); let last = f(lo);
  for (let i = 1; i < n; i++) { const v = f(lo + i * step); s[i] = s[i - 1] + (v + last) * .5 * step; last = v; }
  return x => { const k = clamp((x - lo) / step, 0, n - 1), i = Math.min(Math.floor(k), n - 2); return s[i] + (s[i + 1] - s[i]) * (k - i); };
}

export class Film {
  constructor(data, score) {
    Object.assign(this, { data, score, BAR: data.BAR, BARS: data.BARS, LENGTH: data.BAR * data.BARS });
    const spin = integral(b => this.BAR * (.95 * smooth((b - 47.8) / 3) + .35 * smooth((b - 56) / 6)), 46, 66), zero = spin(63.05);
    this.spin = b => spin(b) - zero;
    this.travel = integral(b => this.BAR * (b >= 64 ? 3.4 * (1 - .12 * smooth((b - 87) / 2)) : 3.4), 60, 113);
    this.wind = null; this.cache = new Map(); this.uF = new Float32Array(128); this.last = null; this.snap = true; this.T = 0;
    this.values = this.values.bind(this);
  }

  shot(bar) { const s = this.data.SHOTS; let i = 0; while (i + 1 < s.length && s[i + 1][0] <= bar) i++; return i; }

  values(i, bar) {
    const [, , scene, over] = this.data.SHOTS[i], all = { ...this.data.BASE, ...this.data.SCENES[scene], ...over }, out = {};
    for (const k in all) out[k] = all[k]?.k ? curve(all[k].k, bar) : all[k];
    return out;
  }

  moon(v) {
    const k = v.hour.toFixed(3) + ' ' + v.heading.toFixed(2);
    if (!this.cache.has(k)) this.cache.set(k, sceneSky(+v.hour.toFixed(3), +v.heading.toFixed(2)));
    return this.cache.get(k);
  }

  state(T, i) {
    const bar = T / this.BAR, [start, blend] = this.data.SHOTS[i]; let v = this.values(i, bar), t = blend ? (bar - start) / blend : 1;
    if (t < 1 && i > 0) {
      t = smooth(t);
      const a = this.values(i - 1, bar), out = {}, skyA = this.moon(a), skyB = this.moon(v);
      for (const x of [a, v]) x.focus = x.focus || dist(x.pos, x.at);
      for (const [x, s] of [[a, skyA], [v, skyB]]) if (x.key[0] === 'moon') x.key = [s[1], x.key[1], x.key[2]];
      for (const k in v) out[k] = mix(a[k], v[k], t);
      v = out; v.sky = t < .5 ? skyA : skyB;
    }
    return v;
  }

  /** How an upright picture frames shot i: share of the width, shift to the right and up (1 = half the width). */
  upright(bar, i) {
    const S = this.data.SHOTS, at = k => {
      const K = UPRIGHT[k], end = S[k + 1]?.[0] ?? this.BARS, x = clamp((bar - S[k][0]) / (end - S[k][0]), 0, 1) * (K.length - 1), j = Math.min(Math.floor(x), Math.max(K.length - 2, 0));
      return mix(K[j], K[j + 1] || K[j], smooth(x - j));
    };
    const t = S[i][1] && i ? smooth((bar - S[i][0]) / S[i][1]) : 1;
    return t < 1 ? mix(at(i - 1), at(i), t) : at(i);
  }

  /** Movements that follow the music. */
  motion(T) {
    const { BAR } = this, b = T / BAR, s = this.score, sin = Math.sin, x = T * FPS, g = s.grow, i = clamp(Math.floor(x), 0, s.steps - 2);
    const m = { spin: this.spin(b), stride: (T - 64 * BAR) / this.data.STRIDE, travel: this.travel(b) % 12, grow: T < 200 ? -.05 + 1.05 * (g[i] + (g[i + 1] - g[i]) * clamp(x - i, 0, 1)) : -.05,
      collapse: b < 116 ? smooth((b - 110) / 1.15) : 0, treegrow: clamp((b - 111.4) / 7.6, 0, 1) ** 1.15, treelit: smooth((b - 118.6) / 1.6), star: smooth((b - 120) / .25),
      write: clamp((b - 137.2) / 7, 0, 1.02), erase: clamp((b - 151.6) / 3, 0, 1), town: 0, breakout: clamp((b - 63.05) / 1.1, 0, 1.2), pitch: 0, bank: 0, height: 0, across: 0 };
    if (b > 112 && b <= 137.2) m.write = -.02;
    if (b >= 64 && b < 88) { const up = Math.max(b - 86.9, 0); m.height = .9 * up * up; m.pitch = .42 * smooth(up / .9); m.across = .10 * sin(.9 * T); }
    else if (b >= 88 && b < 92) { m.height = mix(-1.7, .12, smooth((b - 88) / 2.6)); m.pitch = .50 * (1 - smooth((b - 88.4) / 2.6)); m.bank = .10 * sin(.8 * T); }
    else if (b >= 92 && b < 98) { const u = (b - 92) / 6; m.across = -3.3 + 6.6 * u; m.height = .05 + .42 * sin(Math.PI * u); m.pitch = .26 * Math.cos(Math.PI * u); }
    else if (b >= 98 && b < 104) { m.height = .06 * sin(1.1 * T); m.pitch = .06 * sin(.9 * T + 1); m.bank = .16 * sin(.7 * T); }
    else if (b >= 104 && b < 112) { m.height = .10 + .10 * sin(2.1 * T); m.pitch = .10 * sin(1.7 * T); m.bank = .22 * sin(1.3 * T); m.across = .45; }
    return m;
  }

  move(T) {
    const m = this.data.MOVES, b = T / this.BAR; let k = m.length - 1;
    for (let i = 0; i < m.length; i++) if (m[i][0] <= b) k = i; else break;
    if (b < m[0][0]) k = m.length - 1;
    const [start, stagger, flight, a, z, flow] = m[k];
    return flight <= 0 ? [start * this.BAR, 0, 1e-3, z, z, flow] : [start * this.BAR, stagger, flight, a, z, flow];
  }

  /** Works out one frame. Returns the parameters for the renderer; `this.uF` holds the 32 vectors of the simulation. */
  frame(T, aspect, opt = {}) {
    T = mod(T, this.LENGTH);
    const last = this.last, step = last === null ? 0 : mod(T - last + this.LENGTH / 2, this.LENGTH) - this.LENGTH / 2, jump = this.snap || last === null || Math.abs(step) > .35 || step < 0;
    const dt = jump ? 0 : step, i = this.shot(T / this.BAR), cut = jump || (i !== this.shot(last / this.BAR) && this.data.SHOTS[i][1] === 0);
    this.last = T; this.snap = false; this.T = T;
    return this.apply(this.state(T, i), T, dt, jump, cut, aspect, i, opt);
  }

  apply(v, T, dt, jump, cut, aspect, i, { softness = 1, grain = 1, play = null, wish = 0 }) {
    const { score: s, BAR, LENGTH, uF } = this, m = this.motion(T), kick = s.at(s.kick, T), bell = s.at(s.bell, T), energy = s.at(s.energy, T), [matrix, moondir, pole] = v.sky || this.moon(v);
    const pos = [...v.pos], at = [...v.at], d = Math.max(dist(pos, at), 1e-3), a = v.shake * .006 * d;
    [[31, 53, 0], [37, 61, 2], [29, 47, 4]].forEach(([f1, f2, p], i) => { pos[i] += a * (Math.sin(TAU * f1 * T / LENGTH + p) + .5 * Math.sin(TAU * f2 * T / LENGTH + 2 * p)); });
    at[1] += .010 * kick * d * (T >= 104 * BAR && T < 110 * BAR ? v.fade : 0) * Math.sin(T * 71);
    if (!this.wind || jump) this.wind = [0, 0, 0];
    const L = v.snowbox, size = [L, .7 * L, L];
    this.wind = this.wind.map((w, k) => mod(w + v.wind[k] * dt, 3 * size[k]));
    let fwd = unit(at.map((q, k) => q - pos[k])), [right, up] = frameOf(fwd);
    // The film is framed for 16:9. Wider windows see more at the sides, taller ones more above and below.
    // Upright phones would show everything very small, so the picture closes in on the subject of each shot
    const half = Math.tan(v.fov * Math.PI / 360), g = clamp((1.2 - aspect) / .45, 0, 1), [crop, sx, sy] = g ? this.upright(T / BAR, i).map((x, k) => mix(k ? 0 : 1, x, g)) : [1, 0, 0];
    if (sx || sy) { fwd = unit(fwd.map((x, k) => x + half * (right[k] * sx + up[k] * sy))); [right, up] = frameOf(fwd); }
    const tx = half * Math.max(aspect * 9 / 16, 1) * crop, ty = tx / aspect, focus = v.focus || d;
    const [start, stagger, flight, sa, sb, flow] = this.move(T), put = (k, ...x) => uF.set(x, 4 * k);
    put(0, T, dt, sa, sb);
    put(1, start, stagger, flight, cut || (flight < .01 && T - start >= 0 && T - start < Math.max(dt, 1e-3) * 1.5) ? 1 : 0);
    put(2, ...flow);
    put(3, m.grow, m.spin, mod(m.stride, 64), m.travel);
    put(4, v.snow, v.flake, g > .5 ? 1 : 0, v.stars);       // z: upright, the wish stands on two lines
    put(5, ...this.wind, L);
    put(6, ...pos, 0); put(7, ...fwd, 0); put(8, ...right, tx); put(9, ...up, ty);
    for (let i = 0; i < 16; i++) uF[64 + i] = s.at(s.band[i], T);
    put(20, kick, bell, energy, 0);
    put(21, m.pitch, m.bank, m.height, m.across);
    put(22, m.collapse, m.treegrow, m.treelit, m.star);
    put(23, m.write, m.erase, m.town, m.breakout);
    put(25, ...moondir, Math.max(v.moon, 1e-3));
    for (let i = 0; i < 3; i++) put(27 + i, ...matrix[i], 0);
    uF[104] = wish;
    const view = { pos, fwd, right, up, tx, ty, focus };
    play?.update(this, T, dt, sb, view);
    const lights = ['key', 'rim', 'lamp'].map(k => ({ dir: v[k][0] === 'moon' ? moondir : v[k][0], color: v[k][1], power: v[k][2], kind: k === 'lamp' ? 1 : 0 }));
    return { ...view, T, lens: tx / half, dt, jump, cut, scene: sb, from: sa, lights, boxCenter: v.box[0], boxSize: v.box[1], aperture: v.aperture * .60 * softness, bokeh: v.bokeh * .75, shutter: v.shutter, extinction: v.extinction, hgg: v.hgg, rough: v.rough,
      size: v.size * .56 * grain, exposure: v.exposure, bloom: v.bloom * (1 + .25 * bell), threshold: v.threshold, saturation: v.saturation, contrast: v.contrast, ambient: v.ambient, top: v.top, horizon: v.horizon,
      grain: v.cover, fill: Math.min(.44 * v.cover, .72), moonDir: [...moondir, Math.max(v.moon, 1e-3)], moonLook: [v.moonlight, v.halo, .004, v.clouds], pole: [...pole, T], emit: v.emit, glow: v.glow, fade: v.fade, vignette: v.vignette };
  }
}
