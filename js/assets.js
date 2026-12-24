// Loading and unpacking. The point clouds are written by build/export.py: sorted in space, stored as differences, gzipped.
const half = new Float32Array(1), bits = new Uint32Array(half.buffer);
export function toHalf(x) {
  half[0] = x; const b = bits[0], s = (b >>> 16) & 0x8000, e = ((b >>> 23) & 255) - 112, m = b & 0x7fffff;
  if (e <= 0) return e < -10 ? s : s | (((m | 0x800000) >> (1 - e)) + 0x1000 >> 13);
  return e >= 31 ? s | 0x7c00 : (s | (e << 10) | (m >> 13)) + ((m >> 12) & 1);
}

export async function gunzip(response, onBytes) {
  if (!response.ok) throw new Error(`${response.url} could not be loaded (${response.status})`);
  const count = new TransformStream({ transform(c, k) { onBytes?.(c.byteLength); k.enqueue(c); } });
  return new Response(response.body.pipeThrough(count).pipeThrough(new DecompressionStream('gzip'))).arrayBuffer();
}

/** One cloud as 4 x u32 per point: xy, z and the normal, colour, glow and the extra value. cloudAt() in sim.wgsl reads it. */
export function unpackCloud(buffer, c) {
  const n = c.count, F = new Float32Array(buffer, 0, 4 * c.attrs + c.exs), B = new Uint8Array(buffer, F.byteLength), out = new Uint32Array(4 * n);
  const plane = k => B.subarray(k * n, (k + 1) * n), P = Array.from({ length: 12 }, (_, k) => plane(k));
  const colour = new Uint32Array(c.attrs), glow = new Uint32Array(c.attrs), extra = new Uint32Array(c.exs), top = 2 ** c.bits - 1;
  for (let i = 0; i < c.attrs; i++) { colour[i] = F[4 * i] | F[4 * i + 1] << 8 | F[4 * i + 2] << 16; glow[i] = toHalf(F[4 * i + 3]); }
  for (let i = 0; i < c.exs; i++) extra[i] = toHalf(F[4 * c.attrs + i]);
  const snorm = x => Math.round(Math.min(Math.max(x / 3, -1), 1) * 32767) & 0xffff, unzig = z => z & 1 ? -(z >> 1) - 1 : z >> 1;
  let x = 0, y = 0, z = 0, u = 0, v = 0;
  for (let i = 0; i < n; i++) {
    x += unzig(P[0][i] | P[1][i] << 8); y += unzig(P[2][i] | P[3][i] << 8); z += unzig(P[4][i] | P[5][i] << 8); u += unzig(P[6][i]); v += unzig(P[7][i]);
    const a = P[8][i] | P[9][i] << 8, o = 4 * i;
    out[o] = snorm(c.lo[0] + x * c.step) | snorm(c.lo[1] + y * c.step) << 16;
    out[o + 1] = snorm(c.lo[2] + z * c.step) | Math.round(u / top * 255) << 16 | Math.round(v / top * 255) << 24;
    out[o + 2] = colour[a];
    out[o + 3] = glow[a] | extra[P[10][i] | P[11][i] << 8] << 16;
  }
  return out;
}

export async function loadImage(url) {
  const r = await fetch(url);
  if (!r.ok) throw new Error(`${url} could not be loaded (${r.status})`);
  return createImageBitmap(await r.blob(), { colorSpaceConversion: 'none', premultiplyAlpha: 'none' });
}
