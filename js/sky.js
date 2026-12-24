// The real sky over Beijing on 24 December 2026. Port of christmas/sky.py.
// Scene axes: x right, y up, -z forward.
const RAD = Math.PI / 180, LAT = 39.9042, LON = 116.4074, TZ = 8;
const jd = hour => 2461041.5 + 357 + (hour - TZ) / 24;

function ecliptic(lon, lat, t) {
  const e = (23.4393 - .013 * t) * RAD, l = lon * RAD, b = lat * RAD;
  const x = Math.cos(b) * Math.cos(l), y = Math.cos(b) * Math.sin(l), z = Math.sin(b);
  return [x, y * Math.cos(e) - z * Math.sin(e), y * Math.sin(e) + z * Math.cos(e)];
}

function moon(hour) {           // Meeus, chapter 47, main terms
  const t = (jd(hour) - 2451545) / 36525;
  const L = 218.3165 + 481267.8813 * t, A = [297.8502 + 445267.1114 * t, 357.5291 + 35999.0503 * t, 134.9634 + 477198.8675 * t, 93.2721 + 483202.0175 * t];
  const s = (...k) => Math.sin(k.reduce((a, b, i) => a + b * A[i], 0) * RAD);
  const lon = L + 6.289 * s(0, 0, 1, 0) + 1.274 * s(2, 0, -1, 0) + .658 * s(2, 0, 0, 0) + .214 * s(0, 0, 2, 0) - .185 * s(0, 1, 0, 0) - .114 * s(0, 0, 0, 2) + .059 * s(2, 0, -2, 0) + .057 * s(2, -1, -1, 0) + .053 * s(2, 0, 1, 0) + .046 * s(2, -1, 0, 0) - .041 * s(0, 1, -1, 0) - .035 * s(1, 0, 0, 0) - .030 * s(0, 1, 1, 0);
  const lat = 5.128 * s(0, 0, 0, 1) + .281 * s(0, 0, 1, 1) + .278 * s(0, 0, 1, -1) + .173 * s(2, 0, 0, -1) + .055 * s(2, 0, -1, 1) + .046 * s(2, 0, -1, -1) + .033 * s(2, 0, 0, 1);
  return ecliptic(lon, lat, t);
}

function toLocal(hour) {        // rows: east, zenith, south
  const d = jd(hour) - 2451545, h = ((280.46062 + 360.98564737 * d + LON) % 360) * RAD, p = LAT * RAD;
  return [[-Math.sin(h), Math.cos(h), 0], [Math.cos(p) * Math.cos(h), Math.cos(p) * Math.sin(h), Math.sin(p)], [Math.sin(p) * Math.cos(h), Math.sin(p) * Math.sin(h), -Math.cos(p)]];
}

const apply = (m, v) => m.map(r => r[0] * v[0] + r[1] * v[1] + r[2] * v[2]);

/** Turns the whole sky so that the Moon stands `heading` degrees right of straight ahead. Returns [matrix, moon, pole]. */
export function sceneSky(hour, heading) {
  const m = toLocal(hour), [e, , s] = apply(m, moon(hour)), a = heading * RAD - Math.atan2(e, -s), c = Math.cos(a), k = Math.sin(a);
  const out = [0, 1, 2].map(() => [0, 0, 0]);
  for (let i = 0; i < 3; i++) { const x = m[0][i], y = m[1][i], z = m[2][i]; out[0][i] = x * c - z * k; out[1][i] = y; out[2][i] = x * k + z * c; }
  return [out, apply(out, moon(hour)), apply(out, [0, 0, 1])];
}
