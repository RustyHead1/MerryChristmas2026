// WebGPU renderer: simulation -> density grid -> light volumes -> sprites -> sky, bloom, tone mapping.
// Same structure as the TouchDesigner component GenRender; see README.md for the map between the two.
const HDR = 'rgba16float', GLOW = 64, BATCH = 16384, FIXED = 256, BLOOM = 6, NEAR = .1;
const SHADERS = ['sim', 'volume', 'shade', 'draw', 'comp', 'bloom', 'finish'];

export class Renderer {
  /** clouds: assets/clouds.json, the places of the point clouds in the atlas. */
  static async create(canvas, clouds, onStep = () => {}) {
    if (!navigator.gpu) throw new Error('no-webgpu');
    const adapter = await navigator.gpu.requestAdapter({ powerPreference: 'high-performance' });
    if (!adapter) throw new Error('no-webgpu');
    const L = adapter.limits, features = ['timestamp-query'].filter(f => adapter.features.has(f));
    const device = await adapter.requestDevice({ requiredFeatures: features, requiredLimits: { maxStorageBufferBindingSize: L.maxStorageBufferBindingSize, maxBufferSize: L.maxBufferSize } });
    const text = await Promise.all(SHADERS.map(async n => { const r = await fetch(`shaders/${n}.wgsl`); if (!r.ok) throw new Error(`shaders/${n}.wgsl could not be loaded`); return r.text(); }));
    text[0] = text[0].replace(/const CL_(\w+): vec2<u32> = .*;/g, (_, n) => { const c = clouds[n.toLowerCase()]; return `const CL_${n}: vec2<u32> = vec2<u32>(${c.offset}u, ${c.count}u);`; });
    const r = new Renderer(canvas, adapter, device, Object.fromEntries(SHADERS.map((n, i) => [n, text[i]])));
    await r.compile(onStep);
    return r;
  }

  constructor(canvas, adapter, device, code) {
    Object.assign(this, { canvas, adapter, device, code });
    this.context = canvas.getContext('webgpu');
    this.format = navigator.gpu.getPreferredCanvasFormat();
    this.context.configure({ device, format: this.format, alphaMode: 'opaque' });
    this.samp = device.createSampler({ magFilter: 'linear', minFilter: 'linear' });
    const max = Math.min(device.limits.maxStorageBufferBindingSize, device.limits.maxBufferSize);
    this.maxCount = Math.min(6e6, Math.floor(max / 32 / 65536) * 65536);        // sprites take 32 bytes each
    this.count = 0; this.capacity = 0; this.first = 0; this.grid = 0; this.phase = 0; this.prev = null; this.gpu = 0; this.binds = {};
    this.fields = Object.fromEntries(['shade', 'comp', 'finish'].map(n => [n, code[n].match(/\/\/ uniforms: (.*)/)[1].trim().split(' ')]));
    const U = GPUBufferUsage, buf = (size, usage) => device.createBuffer({ size, usage });
    this.ub = { film: buf(512, U.UNIFORM | U.COPY_DST), sim: buf(16, U.UNIFORM | U.COPY_DST), volume: buf(192, U.UNIFORM | U.COPY_DST), draw: buf(16, U.UNIFORM | U.COPY_DST), frame: buf(16, U.UNIFORM | U.COPY_DST), bloom: buf(16, U.UNIFORM | U.COPY_DST) };
    for (const n in this.fields) this.ub[n] = buf(this.fields[n].length * 16, U.UNIFORM | U.COPY_DST);
    this.ub.levels = [[1, 0], [1, 1], [.9, 1], [.35, 1]].map(v => { const b = buf(16, U.UNIFORM | U.COPY_DST); device.queue.writeBuffer(b, 0, new Float32Array([...v, 0, 0])); return b; });
    this.total = buf(16, U.STORAGE | U.COPY_DST | U.COPY_SRC);
    this.args = buf(20, U.INDIRECT | U.COPY_DST);
    this.glowBuf = buf(3 * GLOW ** 3 * 4, U.STORAGE | U.COPY_DST);
    const index = new Uint32Array(BATCH * 6);
    for (let i = 0; i < BATCH; i++) index.set([0, 1, 2, 2, 1, 3].map(k => 4 * i + k), 6 * i);
    this.index = buf(index.byteLength, U.INDEX | U.COPY_DST); device.queue.writeBuffer(this.index, 0, index);
    const T = GPUTextureUsage; this.usage3D = T.STORAGE_BINDING | T.TEXTURE_BINDING;
    this.stars = device.createTexture({ size: [1024, 2], format: 'rgba32float', usage: T.TEXTURE_BINDING | T.COPY_DST });
    this.wish = device.createTexture({ size: [512, 256], format: 'rgba32float', usage: T.TEXTURE_BINDING | T.COPY_DST });
    this.glow = [64, 32, 16, 8].map(n => this.volume3D([n, n, n])); this.glowUp = [8, 16, 32, 64].map(n => this.volume3D([n, n, n]));
    if (device.features.has('timestamp-query')) {
      this.query = device.createQuerySet({ type: 'timestamp', count: 2 });
      this.queryBuf = buf(16, U.QUERY_RESOLVE | U.COPY_SRC); this.queryRead = buf(16, U.MAP_READ | U.COPY_DST);
    }
  }

  volume3D(size) { return this.device.createTexture({ size, dimension: '3d', format: HDR, usage: this.usage3D }); }

  async compile(onStep) {
    const { device, code } = this, module = Object.fromEntries(SHADERS.map(n => [n, device.createShaderModule({ label: n, code: code[n] })])), jobs = [];
    this.pipe = {};
    const add = (name, p) => jobs.push(p.then(x => { this.pipe[name] = x; onStep(++this.ready / this.jobs); }));
    const compute = (name, m, entryPoint = 'main') => add(name, device.createComputePipelineAsync({ label: name, layout: 'auto', compute: { module: module[m], entryPoint } }));
    const full = (name, m, format, entryPoint = 'fs') => add(name, device.createRenderPipelineAsync({ label: name, layout: 'auto', vertex: { module: module[m], entryPoint: 'vs' }, fragment: { module: module[m], entryPoint, targets: [{ format }] } }));
    this.ready = 0;
    compute('sim', 'sim'); compute('shade', 'shade'); compute('shrink', 'volume', 'shrink'); compute('tau', 'volume', 'tau'); compute('glowRaw', 'volume', 'glowRaw'); compute('glowUp', 'volume', 'glowUp');
    const one = { srcFactor: 'one', dstFactor: 'one', operation: 'add' };
    add('draw', device.createRenderPipelineAsync({ label: 'draw', layout: 'auto', vertex: { module: module.draw, entryPoint: 'vs' }, fragment: { module: module.draw, entryPoint: 'fs', targets: [{ format: HDR, blend: { color: one, alpha: one } }] } }));
    full('comp', 'comp', HDR); full('finish', 'finish', this.format);
    for (const n of ['bright', 'shrink', 'grow']) full('bloom_' + n, 'bloom', HDR, n);
    this.jobs = jobs.length; this.volumeModule = module.volume;
    await Promise.all(jobs);
  }

  /** Atlas of all point clouds; clouds arrive one by one. */
  createAtlas(points) { this.atlas = this.device.createBuffer({ size: points * 16, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_DST }); }
  setCloud(offset, data) { this.device.queue.writeBuffer(this.atlas, offset * 16, data); this.first = 0; }
  setStars(data) { this.device.queue.writeTexture({ texture: this.stars }, data, { bytesPerRow: 1024 * 16 }, [1024, 2]); }
  setWish(data) { this.device.queue.writeTexture({ texture: this.wish }, data, { bytesPerRow: 512 * 16 }, [512, 256]); }
  setMoon(image) {
    this.moon = this.device.createTexture({ size: [image.width, image.height], format: 'rgba8unorm', usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST | GPUTextureUsage.RENDER_ATTACHMENT });
    this.device.queue.copyExternalImageToTexture({ source: image }, { texture: this.moon }, [image.width, image.height]);
  }

  /** The particle count can change at any time: brightness does not depend on it. Memory only grows. */
  setCount(n) {
    n = Math.min(Math.round(n), this.maxCount);
    if (n > this.capacity) {
      for (const k of ['stA', 'stB', 'stC', 'sprites']) { this[k]?.destroy(); this[k] = this.device.createBuffer({ size: n * (k === 'sprites' ? 32 : 16), usage: GPUBufferUsage.STORAGE }); }
      this.capacity = n; this.first = 0; this.binds = {};
    } else if (n > this.count) this.first = Math.min(this.first, this.count);
    this.count = n;
  }

  async setGrid(n) {
    if (n === this.grid || n === this.nextGrid) return;
    this.nextGrid = n;
    const d = this.device, make = (entryPoint, constants) => d.createComputePipelineAsync({ label: entryPoint + n, layout: 'auto', compute: { module: this.volumeModule, entryPoint, constants } });
    const [splat, voxel, light] = await Promise.all([make('splat', { G: n }), make('voxel', { G: n }), make('light', { G: n, STEPS: n / 2 })]);
    if (this.nextGrid !== n) return;
    Object.assign(this.pipe, { splat, voxel, light });
    for (const t of [this.raw, this.lo, this.light, this.dens]) t?.destroy();
    this.dens = d.createBuffer({ size: n ** 3 * 4, usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_DST });
    this.raw = this.volume3D([n, n, n]); this.lo = this.volume3D([n / 2, n / 2, n / 2]); this.light = this.volume3D([n / 2, n / 2, n / 2]);
    this.grid = n; this.nextGrid = 0; this.binds = {};
  }

  /** Table of depth along the view: [pixels, layers], in the shape of the picture. */
  setTau([pixels, layers]) {
    const x = Math.max(Math.round(Math.sqrt(pixels * this.w / this.h) / 8), 4) * 8, size = [x, Math.max(Math.round(pixels / x), 16), layers];
    if (this.tau && size.every((n, i) => n === this.tauSize[i])) return;
    this.tau?.destroy(); this.tau = this.volume3D(size); this.tauSize = size; this.binds = {};
  }

  resize(w, h) {
    if (w === this.w && h === this.h) return;
    this.w = this.canvas.width = w; this.h = this.canvas.height = h;
    const T = GPUTextureUsage, tex = (div) => this.device.createTexture({ size: [Math.max(Math.round(w / div), 1), Math.max(Math.round(h / div), 1)], format: HDR, usage: T.RENDER_ATTACHMENT | T.TEXTURE_BINDING });
    for (const t of [this.part, this.hdr, ...(this.down || []), ...(this.up || [])]) t?.destroy();
    this.part = tex(1); this.hdr = tex(1); this.down = []; this.up = [];
    for (let i = 1; i <= BLOOM; i++) this.down.push(tex(2 ** i));
    for (let i = 1; i < BLOOM; i++) this.up.push(tex(2 ** i));
    this.binds = {}; this.prev = null;
  }

  bind(name, pipe, entries) {
    return this.binds[name] ??= this.device.createBindGroup({ layout: this.pipe[pipe].getBindGroupLayout(0), entries: Object.entries(entries).map(([k, v]) => ({ binding: +k, resource: v instanceof GPUBuffer ? { buffer: v } : v instanceof GPUTexture ? v.createView() : v })) });
  }

  fill(name, values) {
    const f = this.fields[name], a = new Float32Array(f.length * 4);
    f.forEach((n, i) => { if (!values[n]) throw new Error(`${name}: ${n} is missing`); a.set(values[n], 4 * i); });
    this.device.queue.writeBuffer(this.ub[name], 0, a);
  }

  /** p: result of Film.frame(); uF: its 32 vectors; cursor: [x, y, light, gather]. target: draw into this texture instead of the canvas. */
  render(p, uF, { cursor = [0, 0, 0, 0], target = null } = {}) {
    if (!this.grid || !this.w || !this.count || !this.tau) return;
    const { device, w, h, ub, count, grid } = this, q = device.queue, px = w / 1920 / p.lens, S = this.samp;
    const [bx, by, bz] = p.boxSize, box = bx * by * bz, halfBox = [bx / 2, by / 2, bz / 2], kappa = p.extinction / box, voxel = Math.max(bx, by, bz) / grid, focal = w * .5 / p.tx, ev = 2 ** p.exposure;
    this.phase = (this.phase + p.dt * .4) % (16 * Math.PI);
    if (p.cut) this.prev = null;
    q.writeBuffer(ub.film, 0, uF);
    const s = new ArrayBuffer(16); new Uint32Array(s).set([count, p.jump ? 0 : this.first]); new Float32Array(s)[2] = this.phase; q.writeBuffer(ub.sim, 0, s);
    this.first = 0xffffffff;
    q.writeBuffer(ub.draw, 0, new Uint32Array([count, 0, 0, 0])); q.writeBuffer(ub.frame, 0, new Float32Array([w, h, p.fill, 0])); q.writeBuffer(ub.bloom, 0, new Float32Array([p.threshold, ev, .65, 0]));
    const light = p.lights.map(l => [...l.dir, l.power > 0 ? l.kind : -1]);
    q.writeBuffer(ub.volume, 0, new Float32Array([...halfBox, kappa, ...p.boxCenter, .5, ...light.flat(), ...p.pos, NEAR, ...p.right, p.tx, ...p.up, p.ty, ...p.fwd, 0,
      grid ** 3 / (FIXED * count), p.extinction / count / 32 * GLOW ** 3 / box, Math.cbrt(box) * .24, count]));
    const row = (v, t) => [v[0] / t, v[1] / t, v[2] / t, -(v[0] * p.pos[0] + v[1] * p.pos[1] + v[2] * p.pos[2]) / t], vp = [row(p.right, p.tx), row(p.up, p.ty), row(p.fwd, 1)], prev = this.prev || vp;
    const steady = p.dt > 0 ? Math.min(1 / (60 * p.dt), 2) : 1;                 // same blur length whatever the frame rate
    this.fill('shade', { uHalf: [...halfBox, focal], uCenter: [...p.boxCenter, p.extinction * 1e6 / count], uCamPos: [...p.pos, NEAR], uCamFwd: [...p.fwd, 0], uCamRight: [...p.right, p.tx], uCamUp: [...p.up, p.ty], uAmbient: [...p.ambient, 1],
      uLight0: light[0], uLight1: light[1], uLight2: light[2], ...Object.fromEntries(p.lights.map((l, i) => ['uColor' + i, [...l.color.map(c => c * l.power), 0]])), uAlbedo: [.85, .83, .80, p.hgg], uSurface: [p.rough, .04, grid, 0],
      uLens: [p.focus, p.aperture, p.bokeh * px, Math.max(p.size * px, .75)], uMotion: [p.shutter * steady, 24 * px, this.prev ? 0 : 1, 1.2], uPrevX: prev[0], uPrevY: prev[1], uPrevW: prev[2], uRes: [w, h, 1, 0], uKeep: [1, 1, 0, 0],
      uFilm: [p.emit, p.glow, voxel * 1.6, voxel * 1.5], uGrain: [p.grain, p.fill, 0, 0] });
    this.prev = vp;
    this.fill('comp', { uSize: [w, h, 0, 0], uTop: [...p.top, 0], uBottom: [...p.horizon, 0], uCamRight: [...p.right, p.tx], uCamUp: [...p.up, p.ty], uCamFwd: [...p.fwd, 0], uMoonDir: p.moonDir, uMoonLook: p.moonLook, uPole: p.pole });
    this.fill('finish', { uSize: [w, h, 0, 0], uTone: [ev, 0, p.contrast, p.saturation], uOut: [0, 1 / 255, 0, 0], uCursor: cursor, uDebug: [0, p.bloom, 0, 0], uFade: [p.fade, p.vignette, 0, 0] });

    const e = device.createCommandEncoder(), stamp = this.query && !this.timing;
    e.clearBuffer(this.dens); e.clearBuffer(this.glowBuf); e.clearBuffer(this.total);
    const groups = n => { const g = Math.ceil(n / 64), x = Math.min(g, 1024); return [x, Math.ceil(g / x)]; };
    const c = e.beginComputePass(stamp ? { timestampWrites: { querySet: this.query, beginningOfPassWriteIndex: 0 } } : {});
    const run = (pipe, group, ...size) => { c.setPipeline(this.pipe[pipe]); c.setBindGroup(0, group); c.dispatchWorkgroups(...size); };
    const V = ub.volume;
    run('sim', this.bind('sim', 'sim', { 0: ub.film, 1: ub.sim, 2: this.stA, 3: this.stB, 4: this.stC, 5: this.atlas, 6: this.stars, 7: this.wish }), ...groups(count));
    run('splat', this.bind('splat', 'splat', { 0: V, 2: this.stA, 3: this.stC, 4: this.dens, 5: this.glowBuf }), ...groups(count / 2));
    run('voxel', this.bind('voxel', 'voxel', { 0: V, 4: this.dens, 8: this.raw }), grid / 4, grid / 4, grid / 4);
    run('shrink', this.bind('lo', 'shrink', { 1: S, 6: this.raw, 8: this.lo }), Math.ceil(grid / 8), Math.ceil(grid / 8), Math.ceil(grid / 8));
    run('light', this.bind('light', 'light', { 0: V, 1: S, 6: this.lo, 8: this.light }), Math.ceil(grid / 8), Math.ceil(grid / 8), Math.ceil(grid / 8));
    run('tau', this.bind('tau', 'tau', { 0: V, 1: S, 6: this.raw, 8: this.tau }), Math.ceil(this.tauSize[0] / 8), Math.ceil(this.tauSize[1] / 8), 1);
    run('glowRaw', this.bind('glowRaw', 'glowRaw', { 0: V, 5: this.glowBuf, 8: this.glow[0] }), 16, 16, 16);
    for (let i = 1; i < 4; i++) { const n = 16 >> i; run('shrink', this.bind('glowDown' + i, 'shrink', { 1: S, 6: this.glow[i - 1], 8: this.glow[i] }), n, n, n); }
    for (let i = 0; i < 4; i++) { const n = 2 << i; run('glowUp', this.bind('glowUp' + i, 'glowUp', { 0: V, 1: S, 6: this.glow[3 - i], 7: i ? this.glowUp[i - 1] : this.glow[3], 8: this.glowUp[i], 9: ub.levels[i] }), n, n, n); }
    run('shade', this.bind('shade', 'shade', { 0: ub.shade, 1: ub.draw, 2: this.stA, 3: this.stB, 4: this.stC, 5: this.sprites, 6: this.total, 7: this.light, 8: this.tau, 9: this.glowUp[3], 10: S }), ...groups(count));
    c.end();

    const pass = (view, timestampWrites) => e.beginRenderPass({ colorAttachments: [{ view, loadOp: 'clear', storeOp: 'store', clearValue: [0, 0, 0, 0] }], ...(timestampWrites ? { timestampWrites } : {}) });
    const full = (texture, pipe, group, stamps) => { const r = pass(texture.createView(), stamps); r.setPipeline(this.pipe[pipe]); r.setBindGroup(0, group); r.draw(3); r.end(); };
    q.writeBuffer(this.args, 0, new Uint32Array([BATCH * 6, Math.ceil(count / BATCH), 0, 0, 0]));
    let r = pass(this.part.createView());
    r.setPipeline(this.pipe.draw); r.setBindGroup(0, this.bind('draw', 'draw', { 0: ub.frame, 1: this.sprites, 2: this.total })); r.setIndexBuffer(this.index, 'uint32'); r.drawIndexedIndirect(this.args, 0); r.end();
    full(this.hdr, 'comp', this.bind('comp', 'comp', { 0: ub.comp, 1: S, 2: this.part, 3: this.moon }));
    full(this.down[0], 'bloom_bright', this.bind('bright', 'bloom_bright', { 0: ub.bloom, 1: S, 2: this.hdr }));
    for (let i = 1; i < BLOOM; i++) full(this.down[i], 'bloom_shrink', this.bind('down' + i, 'bloom_shrink', { 1: S, 2: this.down[i - 1] }));
    for (let i = BLOOM - 2; i >= 0; i--) full(this.up[i], 'bloom_grow', this.bind('up' + i, 'bloom_grow', { 0: ub.bloom, 1: S, 2: this.down[i], 3: i === BLOOM - 2 ? this.down[BLOOM - 1] : this.up[i + 1] }));
    full(target || this.context.getCurrentTexture(), 'finish', this.bind('finish', 'finish', { 0: ub.finish, 1: S, 2: this.hdr, 3: this.up[0] }), stamp ? { querySet: this.query, endOfPassWriteIndex: 1 } : null);
    if (stamp) { e.resolveQuerySet(this.query, 0, 2, this.queryBuf, 0); e.copyBufferToBuffer(this.queryBuf, 0, this.queryRead, 0, 16); }
    q.submit([e.finish()]);
    this.measure(stamp);
  }

  /** GPU time of a frame in milliseconds, in this.gpu. */
  measure(stamp) {
    if (this.timing) return;
    this.timing = true;
    const done = ms => { if (ms > 0) { ms = Math.min(ms, 1000); this.gpu = this.gpu ? this.gpu + (ms - this.gpu) * .15 : ms; } this.samples = (this.samples || 0) + 1; this.timing = false; };
    if (stamp) this.queryRead.mapAsync(GPUMapMode.READ).then(() => { const t = new BigUint64Array(this.queryRead.getMappedRange()), ms = Number(t[1] - t[0]) / 1e6; this.queryRead.unmap(); done(ms); }, () => { this.timing = false; });
    else { const t = performance.now(); this.device.queue.onSubmittedWorkDone().then(() => done(performance.now() - t), () => { this.timing = false; }); }
  }

  /** Renders one frame into memory (for tests and pictures): RGBA bytes, top row first. */
  async capture(p, uF, opt = {}) {
    const { device, w, h } = this, target = device.createTexture({ size: [w, h], format: this.format, usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_SRC });
    this.render(p, uF, { ...opt, target });
    const stride = Math.ceil(w * 4 / 256) * 256, b = device.createBuffer({ size: stride * h, usage: GPUBufferUsage.MAP_READ | GPUBufferUsage.COPY_DST }), e = device.createCommandEncoder();
    e.copyTextureToBuffer({ texture: target }, { buffer: b, bytesPerRow: stride }, [w, h]); device.queue.submit([e.finish()]);
    await b.mapAsync(GPUMapMode.READ);
    const src = new Uint8Array(b.getMappedRange()), out = new Uint8Array(w * h * 4), swap = this.format.startsWith('bgra');
    for (let y = 0; y < h; y++) out.set(src.subarray(y * stride, y * stride + w * 4), y * w * 4);
    if (swap) for (let i = 0; i < out.length; i += 4) { const t = out[i]; out[i] = out[i + 2]; out[i + 2] = t; }
    b.destroy(); target.destroy();
    return out;
  }
}
