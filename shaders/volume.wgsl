// 体积部分：粒子写进网格 -> 密度 -> 灯光透射率和环境遮蔽、视线上的光学厚度、三维光晕。
// 对应 TouchDesigner 版的 splat / vox_* / light / ao / cam_tau / glow_*。环境遮蔽放在光照贴图的第四个通道里。
override G: u32 = 192u;             // 网格边长
override STEPS: u32 = 96u;          // 每个灯的步数
const GLOW = 64u;
const FIXED = 256.0;
struct Volume {
  half: vec4<f32>,                  // 半边长, 消光系数
  center: vec4<f32>,                // 中心, 环境遮蔽的距离
  light: array<vec4<f32>, 3>,       // 平行光：指向灯的方向；点光：世界坐标。w = 0 平行 / 1 点光 / -1 关闭
  camPos: vec4<f32>,                // 相机位置, 近平面
  camRight: vec4<f32>, camUp: vec4<f32>, camFwd: vec4<f32>,
  k: vec4<f32>,                     // 计数换成相对密度的系数, 发光换算系数, 格子边长的基数, 粒子数
}
@group(0) @binding(0) var<uniform> V: Volume;
@group(0) @binding(1) var samp: sampler;
@group(0) @binding(2) var<storage, read> stA: array<vec4<u32>>;
@group(0) @binding(3) var<storage, read> stC: array<vec4<u32>>;
@group(0) @binding(4) var<storage, read_write> dens: array<atomic<u32>>;
@group(0) @binding(5) var<storage, read_write> glow: array<atomic<u32>>;
@group(0) @binding(6) var src: texture_3d<f32>;
@group(0) @binding(7) var low: texture_3d<f32>;
@group(0) @binding(8) var dst: texture_storage_3d<rgba16float, write>;
@group(0) @binding(9) var<uniform> L: vec4<f32>;     // 三维光晕：这一级的权重, 1 = 有更粗的一级

fn add(x: u32, y: u32, z: u32, v: u32) { if (v != 0u) { atomicAdd(&dens[x + G * (y + G * z)], v); } }
fn part(t: u32, f: f32) -> vec2<u32> { let b = min(u32(f32(t) * f + 0.5), t); return vec2(t - b, b); }

@compute @workgroup_size(64) fn splat(@builtin(global_invocation_id) g: vec3<u32>, @builtin(num_workgroups) w: vec3<u32>) {
  let id = 2u * (g.x + g.y * w.x * 64u);                    // 用一半粒子，每颗算两份
  if (id >= u32(V.k.w)) { return; }
  let a = stA[id];
  let ws = unpack2x16float(a.w);
  let all_ = u32(clamp(ws.x * ws.y, 0.0, 16.0) * 2.0 * FIXED + 0.5);
  if (all_ == 0u) { return; }
  let q = (bitcast<vec3<f32>>(a.xyz) - V.center.xyz) / V.half.xyz;
  if (!all(abs(q) <= vec3(1.0))) { return; }
  let c = stC[id];
  let light = vec4(unpack2x16float(c.x), unpack2x16float(c.y));
  let power = light.a * f32(all_) / FIXED;
  if (power > 0.02) {                                       // 固定的随机偏移代替三线性，光源移动时不会一格一格跳
    let h = vec3(id * 2654435769u, id * 1597334677u, id * 3812015801u);
    let p = vec3<u32>(clamp((q + 1.0) * (0.5 * f32(GLOW)) + vec3<f32>(h >> vec3(8u)) / 16777216.0 - 0.5, vec3(0.0), vec3(f32(GLOW) - 1.0)));
    let k = 3u * (p.x + GLOW * (p.y + GLOW * p.z));
    let e = vec3<u32>(min(light.rgb * power, vec3(4000.0)) * 32.0 + 0.5);
    atomicAdd(&glow[k], e.r); atomicAdd(&glow[k + 1u], e.g); atomicAdd(&glow[k + 2u], e.b);
  }
  let y = (q + 1.0) * (0.5 * f32(G)) - 0.5;
  let b = floor(y); let f = y - b;
  let c0 = vec3<u32>(max(b, vec3(0.0))); let c1 = min(vec3<u32>(b + 1.0), vec3(G - 1u));
  let tx = part(all_, f.x);
  let t0 = part(tx.x, f.y); let t1 = part(tx.y, f.y);
  let a0 = part(t0.x, f.z); let a1 = part(t0.y, f.z); let b0 = part(t1.x, f.z); let b1 = part(t1.y, f.z);
  add(c0.x, c0.y, c0.z, a0.x); add(c0.x, c0.y, c1.z, a0.y); add(c0.x, c1.y, c0.z, a1.x); add(c0.x, c1.y, c1.z, a1.y);
  add(c1.x, c0.y, c0.z, b0.x); add(c1.x, c0.y, c1.z, b0.y); add(c1.x, c1.y, c0.z, b1.x); add(c1.x, c1.y, c1.z, b1.y);
}

@compute @workgroup_size(4, 4, 4) fn voxel(@builtin(global_invocation_id) c: vec3<u32>) {
  textureStore(dst, c, vec4(min(f32(atomicLoad(&dens[c.x + G * (c.y + G * c.z)])) * V.k.x, 65504.0), 0.0, 0.0, 1.0));
}

// 降到一半，每轴 [1 3 3 1] / 8
fn half8(c: vec3<u32>, n: f32) -> vec4<f32> {
  var d = vec4(0.0);
  for (var i = 0u; i < 8u; i++) { d += textureSampleLevel(src, samp, (vec3<f32>(c) + 0.5 + (vec3<f32>(vec3(i & 1u, (i >> 1u) & 1u, i >> 2u)) * 2.0 - 1.0) * 0.375) / n, 0.0); }
  return d * 0.125;
}
@compute @workgroup_size(4, 4, 4) fn shrink(@builtin(global_invocation_id) c: vec3<u32>) {
  let n = textureDimensions(dst);
  if (any(c >= n)) { return; }
  textureStore(dst, c, half8(c, f32(n.x)));
}

fn exitBox(p: vec3<f32>, dir: vec3<f32>) -> f32 {
  let d = select(dir, vec3(1e-6), abs(dir) < vec3(1e-6));
  let t = (sign(d) * V.half.xyz - p) / d;
  return max(min(t.x, min(t.y, t.z)), 0.0);
}
fn density(p: vec3<f32>) -> f32 { return textureSampleLevel(src, samp, p / V.half.xyz * 0.5 + 0.5, 0.0).r; }
fn transmit(p: vec3<f32>, light: vec4<f32>) -> f32 {
  if (light.w < -0.5) { return 1.0; }
  var d = select(light.xyz, light.xyz - V.center.xyz - p, light.w > 0.5);
  let len = length(d);
  if (!(len > 1e-5)) { return 1.0; }
  d /= len;
  var dist = exitBox(p, d);
  if (light.w > 0.5) { dist = min(dist, len); }
  let dt = dist / f32(STEPS);
  var sum = 0.0;
  for (var i = 0u; i < STEPS; i++) { sum += density(p + d * ((f32(i) + 0.5) * dt)); }
  return exp(-sum * dt * V.half.w);
}
@compute @workgroup_size(4, 4, 4) fn light(@builtin(global_invocation_id) c: vec3<u32>) {
  let n = G / 2u;
  let p = ((vec3<f32>(c) + 0.5) / f32(n) * 2.0 - 1.0) * V.half.xyz;
  var ao = 0.0;
  for (var k = 0; k < 14; k++) {
    var d = vec3(0.0);
    if (k < 6) { d[k >> 1u] = select(-1.0, 1.0, (k & 1) == 0); }
    else { let b = k - 6; d = (vec3(f32(b & 1), f32((b >> 1u) & 1), f32(b >> 2u)) * 2.0 - 1.0) * 0.57735027; }
    let dt = min(exitBox(p, d), V.center.w) / 8.0;
    var t = 0.0;
    for (var i = 0; i < 8; i++) { t += density(p + d * ((f32(i) + 0.5) * dt)); }
    ao += exp(-t * dt * V.half.w);
  }
  textureStore(dst, c, vec4(transmit(p, V.light[0]), transmit(p, V.light[1]), transmit(p, V.light[2]), ao / 14.0));
}

// 与视锥对齐，沿视线从近到远累积光学厚度。每个线程负责一条视线
@compute @workgroup_size(8, 8, 1) fn tau(@builtin(global_invocation_id) c: vec3<u32>) {
  let size = textureDimensions(dst);
  if (any(c.xy >= size.xy)) { return; }
  let ndc = (vec2<f32>(c.xy) + 0.5) / vec2<f32>(size.xy) * 2.0 - 1.0;
  let ray = V.camFwd.xyz + V.camRight.xyz * (ndc.x * V.camRight.w) + V.camUp.xyz * (ndc.y * V.camUp.w);
  let m = dot(V.center.xyz - V.camPos.xyz, V.camFwd.xyz); let r = dot(abs(V.camFwd.xyz), V.half.xyz);
  let near = max(m - r, V.camPos.w); let far = max(m + r, near + 1e-3);
  let dz = (far - near) / f32(size.z - 1u); let k = V.half.w * dz * length(ray); let o = V.camPos.xyz - V.center.xyz;
  var t = 0.0;
  textureStore(dst, vec3(c.xy, 0u), vec4(0.0, 0.0, 0.0, 1.0));
  for (var i = 1u; i < size.z; i++) {
    let p = o + ray * (near + (f32(i) - 0.5) * dz);
    if (all(abs(p) <= V.half.xyz)) { t += k * density(p); }
    textureStore(dst, vec3(c.xy, i), vec4(min(t, 65504.0), 0.0, 0.0, 1.0));
  }
}

@compute @workgroup_size(4, 4, 4) fn glowRaw(@builtin(global_invocation_id) c: vec3<u32>) {
  let i = 3u * (c.x + GLOW * (c.y + GLOW * c.z));
  let e = vec3(f32(atomicLoad(&glow[i])), f32(atomicLoad(&glow[i + 1u])), f32(atomicLoad(&glow[i + 2u]))) * V.k.y;
  textureStore(dst, c, vec4(min(e, vec3(30000.0)), 1.0));
}
@compute @workgroup_size(4, 4, 4) fn glowUp(@builtin(global_invocation_id) c: vec3<u32>) {
  let n = f32(textureDimensions(dst).x);
  let at = (vec3<f32>(c) + 0.5) / n;
  var e = textureSampleLevel(src, samp, at, 0.0).rgb * (V.k.z / n * L.x);
  if (L.y > 0.5) {
    var d = vec3(0.0);
    for (var i = 0u; i < 8u; i++) { d += textureSampleLevel(low, samp, at + (vec3<f32>(vec3(i & 1u, (i >> 1u) & 1u, i >> 2u)) * 2.0 - 1.0) / n, 0.0).rgb; }
    e += d * 0.125;
  }
  textureStore(dst, c, vec4(e, 1.0));
}
