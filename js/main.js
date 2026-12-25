// Page: loading, the clock, input and the control bar.
import { Renderer } from './renderer.js';
import { Film, Score, clamp, mod } from './film.js';
import { Play } from './play.js';
import { Sound } from './audio.js';
import { Quality } from './quality.js';
import { gunzip, unpackCloud, loadImage } from './assets.js';

const $ = id => document.getElementById(id), body = document.body, query = new URLSearchParams(location.search);
const NEEDS = [['flake'], [], ['church', 'village'], ['carousel', 'reindeer'], ['reindeer', 'sleigh'], ['reindeer', 'sleigh'], ['reindeer', 'sleigh'], [], ['church', 'village', 'text']];
const touch = matchMedia('(pointer: coarse)').matches, phone = touch && Math.min(screen.width, screen.height) < 600, lite = query.has('lite') ? query.get('lite') !== '0' : phone, points = lite ? 'assets/lite/' : 'assets/';
const canvas = $('film'), sound = new Sound(), loaded = new Set(), store = { get: k => { try { return localStorage.getItem('noel.' + k); } catch { return null; } }, set: (k, v) => { try { localStorage.setItem('noel.' + k, v); } catch { /* private window */ } } };
let renderer, film, play, quality, started = false, playing = true, T = 2, fade = 0, fadeTo = 1, after = null, last = 0, wait = false, captions = store.get('captions') !== '0', idleAt = 0, tip = store.get('tip') ? 2 : 0, wishes = 0, frameMs = 16.7, hot = 0, latest = null;

const json = async p => { const r = await fetch(p); if (!r.ok) throw new Error(`${p} could not be loaded (${r.status})`); return r.json(); };
async function again(job, times = 3) { for (let i = 1; ; i++) try { return await job(); } catch (e) { if (i >= times) throw e; await new Promise(r => setTimeout(r, 800 * i)); } }

// ------------------------------------------------------------ loading

const progress = { need: 1, got: 0, add(n) { this.got += n; $('begin').style.setProperty('--done', clamp(this.got / this.need, 0, 1)); } };

async function load() {
  const clouds = await again(() => json(points + 'clouds.json'));
  renderer = await Renderer.create(canvas, clouds);
  renderer.device.lost.then(i => { if (i.reason !== 'destroyed') window.trouble('The graphics card was reset', 'The connection to it was lost, often because the computer slept or a driver was updated. ' + (i.message || '')); });
  const [shots, score, stars, moon] = await again(() => Promise.all([json('assets/shots.json'), fetch('assets/score.bin').then(r => gunzip(r)), fetch('assets/stars.bin').then(r => gunzip(r)), loadImage('assets/moon.webp')]));
  film = new Film(shots, new Score(score)); play = new Play(film.score, (...a) => sound.sample(...a));
  renderer.createAtlas(Object.values(clouds).reduce((s, c) => s + c.count, 0)); renderer.setStars(new Float32Array(stars)); renderer.setMoon(moon);
  progress.need = clouds.flake.bytes + 6.08e6;
  const cloud = async (n, count) => { const data = unpackCloud(await again(() => fetch(`${points}${n}.bin`).then(r => gunzip(r, count))), clouds[n]); renderer.setCloud(clouds[n].offset, data); loaded.add(n); };
  const track = async () => {
    const r = await fetch('assets/noel.ogg'); if (!r.ok) throw new Error('noel.ogg ' + r.status);
    const count = new TransformStream({ transform(c, k) { progress.add(c.byteLength); k.enqueue(c); } });
    await sound.load('noel', await new Response(r.body.pipeThrough(count)).arrayBuffer());
  };
  await cloud('flake', n => progress.add(n));
  await start();
  await again(track).catch(e => { console.error(e); say('The soundtrack could not be loaded, so the film is silent.'); });
  $('begin').disabled = false; $('begin').querySelector('span').textContent = 'Begin';
  for (const n of ['chime', 'pop']) again(() => fetch(`assets/${n}.ogg`).then(r => r.arrayBuffer())).then(b => sound.load(n, b)).catch(console.error);
  for (const n of ['village', 'church', 'reindeer', 'carousel', 'sleigh', 'text']) await cloud(n);
}

// ------------------------------------------------------------ picture

function size() {
  // The picture fills the window, upright phones included; see UPRIGHT in film.js. Only extremely tall windows keep a margin
  const w = innerWidth, h = Math.min(innerHeight, w * 2.6), dpr = devicePixelRatio || 1, k = Math.min(quality.level.h / Math.sqrt(w * h * 9 / 16), dpr);
  canvas.style.width = w + 'px'; canvas.style.height = h + 'px';
  const limit = Math.min(1, renderer.device.limits.maxTextureDimension2D / (Math.max(w, h) * k));
  quality.top = Math.sqrt(w * h * 9 / 16) * dpr;
  renderer.resize(Math.max(Math.round(w * k * limit / 2) * 2, 2), Math.max(Math.round(h * k * limit / 2) * 2, 2)); renderer.setTau(quality.level.tau);
  if ($('wish').value.trim() && started !== undefined && film && wishFor !== isUpright()) writeWish($('wish').value);
  const text = Math.max(Math.min(w / 1280, h / 720), Math.min(w / 700, .6)); body.style.setProperty('--k', text); body.style.setProperty('--c', isUpright() ? Math.max(text, Math.min(w / 480, .9)) : text);      // the chapter lines are shorter than the title and can be larger on phones
}

async function apply() { const l = quality.level; renderer.setCount(l.n); size(); await renderer.setGrid(l.grid); }

async function start() {
  quality = new Quality(renderer.maxCount, { phone, tablet: touch && !phone });
  const q = store.get('quality'), k = q ? quality.levels.findIndex(l => l.name === q) : -1;
  await apply();
  if (k >= 0) quality.set(k);
  else {                                          // a short measurement decides where to begin
    for (let i = 0, t = performance.now(); i < 14 && performance.now() - t < 1500; i++) { const p = film.frame(12 + i / 60, renderer.w / renderer.h, { play }); renderer.render(p, film.uF); await renderer.device.queue.onSubmittedWorkDone(); if (i === 4) renderer.gpu = 0; await new Promise(r => setTimeout(r)); }
    quality.guess(renderer.gpu || 40);
  }
  await apply(); fillQuality(); film.snap = true;
  if (query.get('wish')) { $('wish').value = query.get('wish').slice(0, 40); }
  writeWish($('wish').value);
  let later; addEventListener('resize', () => { clearTimeout(later); later = setTimeout(size, 100); hot = performance.now() + 1500; });       // turning a phone sends several of these
  requestAnimationFrame(frame);
}

const ready = t => { const m = film.move(t); return [m[3], m[4]].every(s => NEEDS[s].every(n => loaded.has(n))); };

function clock(real) {
  if (!started) { T += real; if (T > 27.5 && fadeTo) go(() => { T = 2; film.snap = true; }); return; }     // behind the title: the first scene, silent
  const hold = !ready(T);
  if (hold !== wait) { wait = hold; $('wait').hidden = !wait; if (wait) sound.stop(); else if (playing) sound.play(T); }
  if (!playing || wait) return;
  if (!sound.playing) sound.play(T);             // the sound may become ready or be allowed later than the picture
  // Follow the sound: glide over small differences, wait when the picture is early, skip when it is late
  const heard = sound.time(), e = heard === null ? 0 : mod(heard - T - real + 150, 300) - 150;
  T = mod(Math.abs(e) > .4 || e > .08 ? heard : e < -.08 ? T : T + real + e * .06, film.LENGTH);
}

/** Fades out, runs f, fades in. */
function go(f) { fadeTo = 0; after = f; }

function frame(ts) {
  requestAnimationFrame(frame);
  const gap = ts - last; if (gap < 10.2) return;                       // fast displays: every second or third refresh is enough
  last = ts; const real = clamp(gap / 1000, 0, .25);
  if (gap < 250) frameMs += (gap - frameMs) * .06;
  clock(real);
  fade += clamp((wait ? 0 : fadeTo) - fade, -real / .45, real / .7);
  if (after && fade <= 0) { after(); after = null; fadeTo = 1; }
  play.breath = sound.breath();
  if (!playing && !play.pointer && ts > hot) { bar(ts); return; }      // paused and nobody there: the picture can rest
  const p = film.frame(T, renderer.w / renderer.h, { play, wish: wishes }); p.fade *= fade; latest = p;
  renderer.render(p, film.uF, { cursor: started ? play.cursor : [0, 0, 0, 0] });
  if (quality.step(renderer.gpu, gap, p.cut && !p.jump)) apply().then(() => { renderer.gpu = 0; });
  bar(ts);
}

// ------------------------------------------------------------ control bar and captions

const clockText = t => `${Math.floor(t / 60)}:${String(Math.floor(t % 60)).padStart(2, '0')}`;
let shown = '', shownCaption = -2;
function bar(ts) {
  if (!started) return;
  const b = T / film.BAR, C = film.data.CHAPTERS; let c = 0; while (c + 1 < C.length && C[c + 1][0] <= b) c++;
  const [n, o] = captions ? Play.caption(C, b) : [-1, 0], el = $('caption');
  if (n !== shownCaption && n >= 0) {
    shownCaption = n;
    const [x, y, w, h] = n === 0 ? [0, 0, 1280, 170] : [((n - 1) % 2) * 640, 170 + 92 * ((n - 1) >> 1), 640, 92];
    Object.assign(el.style, { width: `calc(${w}px * var(--k))`, height: `calc(${h}px * var(--k))`, backgroundPosition: `calc(${-x}px * var(--k)) calc(${-y}px * var(--k))`, left: n === 0 ? '50%' : 'calc(24px * var(--k) + env(safe-area-inset-left))', transform: n === 0 ? 'translateX(-50%)' : '' });
    el.style.setProperty('--k', n > 0 ? 'var(--c)' : ''); el.classList.toggle('chapter', n > 0);
  }
  const below = Math.max((innerHeight - canvas.clientHeight) / 2, 0);
  el.style.bottom = `calc(${below}px + ${n === 0 ? 46 : 30}px * var(--k) + ${body.classList.contains('idle') ? 0 : Math.max(74 - below, 0)}px + env(safe-area-inset-bottom))`;
  el.style.opacity = o * fade;
  if (ts > idleAt && playing && !body.classList.contains('idle') && $('panel').hidden && !$('bar').contains(document.activeElement?.matches(':focus-visible') ? document.activeElement : null)) body.classList.add('idle');
  $('line').style.setProperty('--at', T / film.LENGTH);
  const s = clockText(T) + c;
  if (s !== shown) {
    shown = s; $('time').innerHTML = `${clockText(T)}<span class="all"> / 5:00</span>`; $('chapter').textContent = C[c][2];
    $('line').setAttribute('aria-valuenow', Math.round(T)); $('line').setAttribute('aria-valuetext', `${clockText(T)}, ${C[c][2]}`);
    if (!$('panel').hidden) $('stats').textContent = `${renderer.w} × ${renderer.h}, ${(renderer.count / 1e6).toFixed(1)} million particles, ${Math.round(1000 / frameMs)} fps${renderer.gpu ? `, ${renderer.gpu.toFixed(1)} ms per frame` : ''}`;
  }
}

function wake() { idleAt = performance.now() + (touch ? 3600 : 2600); hot = performance.now() + 1500; body.classList.remove('idle'); }
let tipTimer;
function say(text, ms = 6000) { $('tip').textContent = text; $('tip').classList.add('show'); clearTimeout(tipTimer); tipTimer = setTimeout(() => $('tip').classList.remove('show'), ms); }

function seek(t) { T = mod(t, film.LENGTH); film.snap = true; hot = performance.now() + 1500; if (playing && !wait && started) sound.play(T); }
function setPlaying(on) {
  playing = on; $('play').classList.toggle('no', !on); $('play').setAttribute('aria-label', on ? 'Pause' : 'Play'); wake();
  if (on && !wait) { sound.ctx?.resume().then(() => sound.play(T)); awake(); } else sound.stop();
}
function setMuted(on) { sound.muted = on; sound.level(); $('mute').classList.toggle('no', on); $('mute').setAttribute('aria-label', on ? 'Unmute' : 'Mute'); }
function setCaptions(on) { captions = on; $('captions').checked = on; store.set('captions', on ? '1' : '0'); }
function panel(open = $('panel').hidden) { $('panel').hidden = !open; $('more').setAttribute('aria-expanded', open); shown = ''; wake(); }
function fullscreen() { if (document.fullscreenElement) document.exitFullscreen(); else document.documentElement.requestFullscreen?.({ navigationUI: 'hide' }).catch(() => {}); }
let lock; async function awake() { try { lock = await navigator.wakeLock?.request('screen'); } catch { /* battery saver */ } }

function fillQuality() {
  const s = $('quality'); s.replaceChildren(new Option('Automatic', -1), ...quality.levels.map((l, i) => new Option(`${l.name}: ${l.n / 1e6} million, up to ${l.h}p`, i)));
  s.value = quality.auto ? -1 : quality.i;
  s.onchange = () => { quality.set(+s.value); if (quality.auto && renderer.gpu) quality.guess(renderer.gpu); store.set('quality', quality.auto ? '' : quality.level.name); apply(); };
}

/** Draws the wish with a script font of this computer and scatters points over the letters. Upright phones get up to three lines. */
function writeWish(text, upright = isUpright()) {
  text = text.trim().replace(/\s+/g, ' '); wishes = 0; wishFor = upright;
  if (!text) return;
  const c = document.createElement('canvas'), g = c.getContext('2d', { willReadFrequently: true }), font = '200px "French Script MT", "Snell Roundhand", "Segoe Script", "Brush Script MT", "Dancing Script", cursive', LINE = 250;
  g.font = font;
  const width = t => g.measureText(t).width, words = text.split(' '), full = upright ? 2.2 : 3.5; let lines = [text];
  if (upright) for (let n = 2, best = full / width(text); n <= Math.min(3, words.length); n++) {       // break where the letters get largest
    const lots = n === 2 ? words.slice(1).map((_, i) => [i + 1]) : words.slice(1).flatMap((_, i) => words.slice(i + 2).map((_, j) => [i + 1, i + 2 + j]));
    for (const cut of lots) { const l = [0, ...cut].map((k, i) => words.slice(k, cut[i]).join(' ')), s = Math.min(full / Math.max(...l.map(width)), 2.3 / (n * LINE)); if (s > best * 1.05) { best = s; lines = l; } }
  }
  c.width = Math.min(Math.ceil(Math.max(...lines.map(width))) + 160, 8000); c.height = LINE * lines.length + 170; g.font = font; g.textBaseline = 'middle'; g.textAlign = 'center';
  const n = 512 * 256, out = new Float32Array(4 * n), at = lines.map(() => []), box = { x0: 1e9, x1: -1, y0: 1e9, y1: -1 };
  lines.forEach((t, k) => {
    g.clearRect(0, 0, c.width, c.height); g.fillText(t, c.width / 2, 210 + LINE * k);
    const a = g.getImageData(0, 0, c.width, c.height).data; let x0 = 1e9, x1 = -1;
    for (let y = 0; y < c.height; y++) for (let x = 0; x < c.width; x++) if (a[4 * (y * c.width + x) + 3] > 127) { at[k].push(x, y); x0 = Math.min(x0, x); x1 = Math.max(x1, x); box.y0 = Math.min(box.y0, y); box.y1 = Math.max(box.y1, y); }
    at[k].x0 = x0; at[k].x1 = x1; box.x0 = Math.min(box.x0, x0); box.x1 = Math.max(box.x1, x1);
  });
  const total = at.reduce((s, a) => s + a.length, 0); if (!total) return;
  const s = Math.min(full / (box.x1 - box.x0 + 1), .92 / LINE), low = lines.length > 1 ? -.30 : .22 - (box.y1 - box.y0 + 1) / 2 * s;
  for (let i = 0; i < n; i++) {
    let k = 2 * Math.floor(Math.random() * total / 2), l = 0; while (k >= at[l].length) k -= at[l++].length;
    const a = at[l], px = a[k] + Math.random(), x = (px - (box.x0 + box.x1 + 1) / 2) * s;
    out[4 * i] = x; out[4 * i + 1] = (box.y1 + 1 - a[k + 1] - Math.random()) * s + low;
    out[4 * i + 2] = lines.length > 1 ? clamp((l + (px - a.x0) / (a.x1 - a.x0 + 1)) / lines.length, 0, .999) : clamp(x / 4 + .5, 0, .999);        // the moment at which it is written
  }
  renderer.setWish(out); wishes = n;
}
const isUpright = () => renderer.w / renderer.h < .975;
let wishFor = false;

// ------------------------------------------------------------ input

function begin() {
  if ($('begin').disabled || started) return;
  sound.begin().catch(console.error); awake(); body.classList.remove('landing'); wake();
  if (document.activeElement === $('begin')) $('begin').blur();
  go(() => { started = true; play.clear(); seek(0); if (query.get('t')) seek(+query.get('t') || 0); });
}

function controls() {
  const at = e => { const r = canvas.getBoundingClientRect(); return [clamp((e.clientX - r.left) / r.width, 0, 1), clamp(1 - (e.clientY - r.top) / r.height, 0, 1)]; }, fingers = new Set();
  canvas.addEventListener('pointermove', e => { if (!started) return; wake(); if (e.pointerType !== 'touch' || fingers.size === 1) play.move(...at(e)); if (!tip) { tip = 1; store.set('tip', '1'); setTimeout(() => say(touch ? 'Drag, tap, hold and let go. Two fingers shake the snow globe.' : 'Move, click, hold and release. Right click shakes the snow globe. H for help.'), 7000); if (phone && isUpright()) setTimeout(() => say('Turn the phone sideways for the wide picture.'), 17000); } });
  for (const n of ['touchstart', 'gesturestart']) canvas.addEventListener(n, e => e.preventDefault(), { passive: false });      // no magnifier, no zoom
  canvas.addEventListener('pointerdown', e => {
    if (!started) return;
    if (playing && sound.ctx?.state !== 'running') sound.ctx?.resume();        // after a call or an alarm
    e.preventDefault(); wake(); if (!$('panel').hidden) panel(false); document.activeElement?.blur();
    if (e.pointerType === 'touch') { fingers.add(e.pointerId); if (fingers.size === 2) { play.release(); play.shake(T); return; } if (fingers.size > 2) return; }
    if (e.button === 2) { play.shake(T); return; }
    if (e.button === 0) { try { canvas.setPointerCapture(e.pointerId); } catch { /* already gone */ } play.press(...at(e)); }
  });
  const up = e => { if (!started) return; if (playing && sound.ctx?.state !== 'running') sound.ctx?.resume(); if (e.pointerType === 'touch') { fingers.delete(e.pointerId); if (!fingers.size) play.leave(); } else if (e.button === 0 || e.type === 'pointercancel') play.release(); };
  canvas.addEventListener('pointerup', up); canvas.addEventListener('pointercancel', up);
  canvas.addEventListener('pointerleave', e => { if (e.pointerType !== 'touch' && !canvas.hasPointerCapture(e.pointerId)) play?.leave(); });
  canvas.addEventListener('contextmenu', e => e.preventDefault());
  $('bar').addEventListener('pointermove', wake); $('panel').addEventListener('pointermove', wake);

  const line = $('line'), where = e => { const r = line.getBoundingClientRect(); return clamp((e.clientX - r.left) / r.width, 0, .9999) * 300; };
  const hint = e => { const t = where(e), o = line.querySelector('output'), C = film.data.CHAPTERS; let c = 0; while (c + 1 < C.length && C[c + 1][0] * film.BAR <= t) c++; o.textContent = `${clockText(t)}  ${C[c][2]}`; const r = line.getBoundingClientRect(), half = o.offsetWidth / 2; o.style.left = clamp(e.clientX - r.left, half, r.width - half) + 'px'; };
  line.addEventListener('pointerdown', e => { line.setPointerCapture(e.pointerId); line.classList.add('drag'); hint(e); seek(where(e)); });
  line.addEventListener('pointermove', e => { hint(e); if (line.classList.contains('drag') && Math.abs(where(e) - T) > .4) seek(where(e)); });
  for (const n of ['pointerup', 'pointercancel']) line.addEventListener(n, () => line.classList.remove('drag'));
  line.addEventListener('keydown', e => { const d = { ArrowLeft: -5, ArrowRight: 5, ArrowDown: -5, ArrowUp: 5, PageDown: -30, PageUp: 30 }[e.key]; if (d) { seek(T + d); e.preventDefault(); e.stopPropagation(); wake(); } });

  $('begin').onclick = begin; $('play').onclick = () => setPlaying(!playing); $('mute').onclick = () => setMuted(!sound.muted); $('more').onclick = () => panel(); $('shake').onclick = () => { play.shake(T); wake(); };
  $('full').onclick = fullscreen; $('full').hidden = !document.fullscreenEnabled; $('screenful').hidden = !phone || document.fullscreenEnabled || navigator.standalone === true; $('close').onclick = () => panel(false);
  $('volume').oninput = e => { sound.volume = e.target.value ** 1.6; if (sound.muted) setMuted(false); sound.level(); store.set('volume', e.target.value); };
  const v = store.get('volume'); if (v !== null && +v >= 0) $('volume').value = v; sound.volume = $('volume').value ** 1.6;
  $('captions').checked = captions; $('captions').onchange = e => setCaptions(e.target.checked);
  $('microw').hidden = !navigator.mediaDevices?.getUserMedia;
  $('mic').onchange = async e => { try { await sound.microphone(e.target.checked, () => { e.target.checked = false; say('The microphone was switched off by the system.'); }); } catch (x) { console.error(x); e.target.checked = false; say(x.name === 'NotAllowedError' ? 'The browser did not allow the microphone.' : `The microphone could not be started (${x.name}).`); } };
  $('wishes').onsubmit = e => { e.preventDefault(); writeWish($('wish').value); $('wish').blur(); panel(false); seek(film.data.CHAPTERS[7][0] * film.BAR); if (!playing) setPlaying(true); };
  if (touch && navigator.share) $('copy').textContent = 'Share';
  $('copy').onclick = async () => { const u = new URL(location.href), w = $('wish').value.trim(); u.search = w ? '?wish=' + encodeURIComponent(w) : ''; u.hash = ''; if (touch && navigator.share) { navigator.share({ title: document.title, url: u.href }).catch(() => {}); return; } try { await navigator.clipboard.writeText(u.href); say('Link copied. Whoever opens it sees your wish.'); } catch { prompt('Copy this link', u.href); } };

  addEventListener('keydown', e => {
    if (e.ctrlKey || e.altKey || e.metaKey || e.target.matches('input:not([type=checkbox]):not([type=range]), select')) return;
    if (!started) { if ((e.key === ' ' || e.key === 'Enter') && e.target === body) begin(); return; }
    const k = e.key.toLowerCase(), C = film.data.CHAPTERS, bars = T / film.BAR;
    if (k >= '1' && k <= '9' && k.length === 1) seek(C[+k - 1][0] * film.BAR);
    else if (k === 'arrowleft' || k === 'arrowright') { if (e.target.type === 'range') return; seek((bars + (k === 'arrowright' ? 1 : -1)) * film.BAR); }
    else if (k === ' ') { if (e.target.matches('button, input')) return; setPlaying(!playing); e.preventDefault(); }
    else if (k === 'c') { setCaptions(!captions); say(captions ? 'Captions on' : 'Captions off', 1400); } else if (k === 'm') { setMuted(!sound.muted); say(sound.muted ? 'Sound off' : 'Sound on', 1400); }
    else if (e.repeat) return; else if (k === 's') play.shake(T); else if (k === 'h') panel(); else if (k === 'f') fullscreen(); else if (k === 'escape') panel(false); else return;
    if (k !== 's') wake();
  });
  document.addEventListener('visibilitychange', () => {
    if (!started || !playing) return;
    if (document.hidden) { if (touch) sound.ctx?.suspend(); return; }          // a phone in the pocket should be quiet; a computer may go on playing
    awake(); if (sound.ctx?.state !== 'running') sound.ctx?.resume().then(() => { if (!wait && !sound.playing) sound.play(T); });
  });
  shaker();
}

/** Shaking the phone shakes the snow globe. iPhones ask for permission, so there it waits for the switch. */
function shaker() {
  if (!touch || typeof DeviceMotionEvent === 'undefined') return;
  let hits = 0, first = 0, hit = 0, done = 0; const asks = typeof DeviceMotionEvent.requestPermission === 'function', box = $('motion');
  const feel = e => {
    const a = e.acceleration, g = e.accelerationIncludingGravity, now = performance.now();
    const force = a && a.x !== null ? Math.hypot(a.x, a.y, a.z) : g && g.x !== null ? Math.abs(Math.hypot(g.x, g.y, g.z) - 9.81) : 0;
    if (!started || force < 13 || now - hit < 90) return;
    if (now - first > 1000) { first = now; hits = 0; }
    hit = now; if (++hits >= 3 && now - done > 1500) { done = now; hits = 0; play.shake(T); navigator.vibrate?.(40); }
  };
  const set = on => { removeEventListener('devicemotion', feel); if (on) addEventListener('devicemotion', feel); box.checked = on; };
  // Some browsers have the question but send the movements without it
  const probe = e => { if (e.acceleration?.x == null && e.accelerationIncludingGravity?.x == null) return; removeEventListener('devicemotion', probe); if (!box.checked) set(true); };
  $('motionrow').hidden = false; if (!phone) $('motionrow').querySelector('span').firstChild.data = 'Shake the tablet';
  box.onchange = async () => { let ok = box.checked; if (ok && asks) ok = await DeviceMotionEvent.requestPermission().then(r => r === 'granted', () => false); if (box.checked && !ok) say('The phone did not allow it.'); removeEventListener('devicemotion', probe); set(ok); };
  if (asks) addEventListener('devicemotion', probe); else set(true);
}

/** What to do when there is no WebGPU depends on the device. */
function advice() {
  const ua = navigator.userAgent, apple = /iPhone|iPad|iPod/.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1);
  if (!isSecureContext) return 'WebGPU only works on secure pages. Open the address with https.';
  const why = 'It is drawn live by the graphics chip through WebGPU, which this browser does not offer. ';
  $('address').hidden = false; $('address').onclick = async () => { try { await navigator.clipboard.writeText(location.href); $('address').textContent = 'Copied'; } catch { prompt('Copy this address', location.href); } };
  if (/MicroMessenger|QQ\/|Weibo|FBAN|FBAV|Instagram|Line\//.test(ua)) return why + (apple ? 'Open the page in Safari, on iOS 26 or later.' : 'Open the page in Chrome, on Android 12 or later.');
  if (apple) return why + 'On an iPhone or iPad it needs iOS 26 or later.';
  if (/Android/.test(ua)) return why + 'On Android it needs a current Chrome and Android 12 or later.';
  return why + 'A current version of Chrome, Edge, Firefox or Safari can do that.';
}

function ticks() { for (const c of film.data.CHAPTERS.slice(1)) { const i = document.createElement('i'); i.style.left = c[0] / film.BARS * 100 + '%'; $('line').append(i); } }

if (location.protocol !== 'file:') {
  if (!navigator.gpu) window.trouble('This browser cannot draw the film', advice());
  else { controls(); load().then(() => { window.noel.done = true; }).catch(e => { console.error(e); window.trouble(...(e.message === 'no-webgpu' ? ['The graphics chip is not available', touch ? 'The browser knows WebGPU, but this device does not support it yet.' : 'The browser supports WebGPU but found no usable graphics card. Update the graphics driver, or check that hardware acceleration is switched on in the browser settings.'] : ['The film could not be loaded', e.message])); }); }
}
window.noel = { get state() { return { T, started, playing, wait, fade, level: quality?.level, auto: quality?.auto, gpu: renderer?.gpu, frameMs, loaded: [...loaded], heard: sound.time(), latency: sound.latency, w: renderer?.w, h: renderer?.h, count: renderer?.count, grid: renderer?.grid, wishes, p: latest }; }, seek, sound, get play() { return play; }, get renderer() { return renderer; }, get film() { return film; } };
const once = setInterval(() => { if (film) { clearInterval(once); ticks(); } }, 100);
