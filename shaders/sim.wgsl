// 由 build/shaders.py 从 christmas/shaders/film_*.glsl 生成，不要直接修改
struct Sim { count: u32, first: u32, phase: f32, pad: f32 }        // 粒子数；编号不小于 first 的直接放到目标位置；流场相位
@group(0) @binding(0) var<uniform> uF: array<vec4<f32>, 32>;
@group(0) @binding(1) var<uniform> S: Sim;
@group(0) @binding(2) var<storage, read_write> stA: array<vec4<u32>>;   // 位置 xyz；可见度, 截面倍数
@group(0) @binding(3) var<storage, read_write> stB: array<vec4<u32>>;   // 这一帧的位移 xyz, 松开的程度；速度 xyz, 0
@group(0) @binding(4) var<storage, read_write> stC: array<vec4<u32>>;   // 颜色, 发光；法线, 表面程度
@group(0) @binding(5) var<storage, read> atlas: array<vec4<u32>>;
@group(0) @binding(6) var sStars: texture_2d<f32>;
@group(0) @binding(7) var sWish: texture_2d<f32>;

var<private> fresh: bool;
var<private> i_P: vec3<f32>; var<private> i_Vel: vec3<f32>; var<private> i_Life: f32; var<private> i_Weight: f32; var<private> i_Siz: f32;
var<private> i_Col: vec4<f32>; var<private> i_Nrm: vec4<f32>;
var<private> o_P: vec3<f32>; var<private> o_PrevP: vec3<f32>; var<private> o_Vel: vec3<f32>; var<private> o_Life: f32; var<private> o_Weight: f32; var<private> o_Siz: f32;
var<private> o_Col: vec4<f32>; var<private> o_Nrm: vec4<f32>;

// 从点云里取一个点。打包方式见 js/assets.js
fn cloudAt(cloud: vec2<u32>, k: u32) -> Texel {
  let d = atlas[cloud.x + k % cloud.y];
  let q = unpack2x16float(d.w); let zx = unpack2x16snorm(d.y).x; let c = unpack4x8unorm(d.z);
  var o: Texel;
  o.p = vec3(unpack2x16snorm(d.x), zx) * 3.0;
  o.col = c.rgb * c.rgb;
  let e = unpack4x8unorm(d.y).zw * 2.0 - 1.0;
  var n = vec3(e, 1.0 - abs(e.x) - abs(e.y));
  if (n.z < 0.0) { let t = (1.0 - abs(n.yx)) * select(vec2(-1.0), vec2(1.0), n.xy >= vec2(0.0)); n.x = t.x; n.y = t.y; }
  o.n = normalize(n);
  o.em = q.x;
  o.ex = q.y;
  return o;
}

@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) g: vec3<u32>, @builtin(num_workgroups) w: vec3<u32>) {
  let id = g.x + g.y * w.x * 64u;
  if (id >= S.count) { return; }
  let a = stA[id]; let b = stB[id]; let c = stC[id];
  fresh = id >= S.first;
  i_P = bitcast<vec3<f32>>(a.xyz);
  let ws = unpack2x16float(a.w); i_Weight = ws.x; i_Siz = ws.y;
  i_Life = unpack2x16float(b.y).y;
  i_Vel = vec3(unpack2x16float(b.z), unpack2x16float(b.w).x);
  i_Col = vec4(unpack2x16float(c.x), unpack2x16float(c.y)); i_Nrm = vec4(unpack2x16float(c.z), unpack2x16float(c.w));
  simulate(id);
  let d = o_P - o_PrevP;
  stA[id] = vec4(bitcast<vec3<u32>>(o_P), pack2x16float(vec2(o_Weight, o_Siz)));
  stB[id] = vec4(pack2x16float(d.xy), pack2x16float(vec2(d.z, o_Life)), pack2x16float(o_Vel.xy), pack2x16float(vec2(o_Vel.z, 0.0)));
  stC[id] = vec4(pack2x16float(o_Col.rg), pack2x16float(o_Col.ba), pack2x16float(o_Nrm.xy), pack2x16float(o_Nrm.zw));
}

fn sstep1(a: f32, b: f32, x: f32) -> f32 { let t = clamp((x - a) / (b - a), f32(0.0), f32(1.0)); return t * t * (3.0 - 2.0 * t); }
fn gmod1(x: f32, y: f32) -> f32 { return x - y * floor(x / y); }
fn gmod3(x: vec3<f32>, y: vec3<f32>) -> vec3<f32> { return x - y * floor(x / y); }
fn nonfinite3(x: vec3<f32>) -> vec3<bool> { return (bitcast<vec3<u32>>(x) & vec3<u32>(0x7f800000u)) == vec3<u32>(0x7f800000u); }
const k_off_0: array<f32, 4> = array<f32, 4>(0.0, 0.16, 0.36, 0.50);
const k_coat_1: array<vec4<f32>, 8> = array<vec4<f32>, 8>(vec4<f32>(1.0, 1.0, 1.0, 0.0), vec4<f32>(1.45, 1.12, 0.80, 0.0), vec4<f32>(0.80, 0.90, 1.06, 0.75), vec4<f32>(0.62, 0.58, 0.58, 0.0), vec4<f32>(1.0, 0.95, 0.86, 0.80), vec4<f32>(1.20, 0.90, 0.66, 0.0), vec4<f32>(0.78, 0.82, 0.92, 0.35), vec4<f32>(1.30, 1.15, 1.0, 0.15));
const k_pal_2: array<vec3<f32>, 6> = array<vec3<f32>, 6>(vec3<f32>(0.72, 0.03, 0.03), vec3<f32>(0.95, 0.60, 0.18), vec3<f32>(0.80, 0.84, 0.92), vec3<f32>(0.72, 0.03, 0.03), vec3<f32>(0.06, 0.16, 0.55), vec3<f32>(0.95, 0.60, 0.18));
const k_pal_3: array<vec3<f32>, 5> = array<vec3<f32>, 5>(vec3<f32>(1.0, 0.60, 0.22), vec3<f32>(1.0, 0.10, 0.05), vec3<f32>(1.0, 0.62, 0.24), vec3<f32>(0.10, 0.75, 0.25), vec3<f32>(0.15, 0.38, 1.0));
const k_pal_4: array<vec3<f32>, 5> = array<vec3<f32>, 5>(vec3<f32>(0.62, 0.03, 0.04), vec3<f32>(0.03, 0.26, 0.12), vec3<f32>(0.88, 0.82, 0.70), vec3<f32>(0.08, 0.14, 0.42), vec3<f32>(0.90, 0.58, 0.18));
const k_pal_5: array<vec3<f32>, 4> = array<vec3<f32>, 4>(vec3<f32>(1.0, 0.62, 0.22), vec3<f32>(1.0, 0.16, 0.10), vec3<f32>(0.18, 0.80, 0.42), vec3<f32>(0.72, 0.86, 1.0));
const GR_PI: f32 = 3.14159265358979;
fn grHash3(v_in: vec3<u32>) -> vec3<u32> {
  var v = v_in;
  v = ((v * 1664525u) + 1013904223u);
  v.x += (v.y * v.z);
  v.y += (v.z * v.x);
  v.z += (v.x * v.y);
  v ^= (v >> vec3<u32>(16u));
  v.x += (v.y * v.z);
  v.y += (v.z * v.x);
  v.z += (v.x * v.y);
  return v;
}
fn grRand3(v: vec3<u32>) -> vec3<f32> {
  return (vec3<f32>((grHash3(v) >> vec3<u32>(8u))) * (1.0 / 16777216.0));
}
fn grBad(v: vec3<f32>) -> bool {
  return (any(nonfinite3(v)) || any(nonfinite3(v)));
}
const GR_FLOW_NORM: f32 = 1450.0;
fn grNoisePair(x: vec3<f32>, phase: f32, seed: u32, a: ptr<function, f32>, ga: ptr<function, vec3<f32>>, gb: ptr<function, vec3<f32>>) {
  let cell: vec3<f32> = floor((x + dot(x, vec3<f32>((1.0 / 3.0)))));
  let x0: vec3<f32> = ((x - cell) + dot(cell, vec3<f32>((1.0 / 6.0))));
  var g: vec3<f32> = step(x0.yzx, x0.xyz);
  if ((((g.x + g.y) + g.z) > 2.5)) {
    g.z = 0.0;
  }
  let l: vec3<f32> = (1.0 - g);
  let o1: vec3<f32> = min(g, l.zxy);
  let o2: vec3<f32> = max(g, l.zxy);
  var off = array<vec3<f32>, 4>(vec3<f32>(0.0), o1, o2, vec3<f32>(1.0));
  (*a) = 0.0;
  (*ga) = vec3<f32>(0.0);
  (*gb) = vec3<f32>(0.0);
  for (var i: i32 = 0; (i < 4); i++) {
    let d: vec3<f32> = ((x0 - off[i]) + (f32(i) * (1.0 / 6.0)));
    let t: f32 = (0.5 - dot(d, d));
    if ((t <= 0.0)) {
      continue;
    }
    let h: vec3<u32> = grHash3((vec3<u32>(vec3<i32>((cell + off[i]))) + vec3<u32>(seed, (seed * 31u), (seed * 131u))));
    let e1: vec3<f32> = normalize((((vec3<f32>((h & vec3<u32>(0xffffu))) * (1.0 / 32767.5)) - 1.0) + 1e-4));
    let e2: vec3<f32> = normalize((cross(e1, ((vec3<f32>((h >> vec3<u32>(16u))) * (1.0 / 32767.5)) - 1.0)) + 1e-5));
    let e3: vec3<f32> = cross(e1, e2);
    let th1: f32 = ((phase * f32((1u + (h.x & 7u)))) * 0.125);
    let th2: f32 = ((phase * f32((1u + (h.y & 7u)))) * 0.125);
    let va: vec3<f32> = ((cos(th1) * e1) + (sin(th1) * e2));
    let vb: vec3<f32> = ((cos(th2) * e3) + (sin(th2) * e1));
    let t2: f32 = (t * t);
    let t3: f32 = (t2 * t);
    let t4: f32 = (t2 * t2);
    let da: f32 = dot(va, d);
    let db: f32 = dot(vb, d);
    (*a) += (t4 * da);
    (*ga) += ((t4 * va) - (((8.0 * t3) * da) * d));
    (*gb) += ((t4 * vb) - (((8.0 * t3) * db) * d));
  }
}
fn grFlow(p: vec3<f32>, freq_in: f32, octaves: u32, gain: f32, phase: f32, seed: u32, r: f32, dr: vec3<f32>) -> vec3<f32> {
  var freq = freq_in;
  let K: f32 = GR_FLOW_NORM;
  var rot: vec3<f32> = vec3<f32>(0.0);
  var pot: vec3<f32> = vec3<f32>(0.0);
  var amp: f32 = 1.0;
  var sum: f32 = 0.0;
  for (var i: u32 = 0u; (i < min(octaves, 6u)); i++) {
    var a: f32;
    var ga: vec3<f32>;
    var gb: vec3<f32>;
    grNoisePair(((p * freq) + (f32(i) * vec3<f32>(17.13, 5.71, 11.37))), phase, (seed + (i * 7919u)), &a, &ga, &gb);
    rot += (amp * cross(ga, gb));
    pot += (((amp / freq) * a) * gb);
    sum += (amp * amp);
    amp *= gain;
    freq *= 2.0;
  }
  return ((((r * rot) + cross(dr, pot)) * K) / sqrt(max(sum, 1e-6)));
}
fn grRamp(s_in: f32) -> vec2<f32> {
  var s = s_in;
  s = clamp(s, 0.0, 1.0);
  return vec2<f32>(((s * s) * (3.0 - (2.0 * s))), ((6.0 * s) * (1.0 - s)));
}
fn grBoundRamp(q: vec3<f32>, halfsize: vec3<f32>, margin: f32, mode: u32, r: ptr<function, f32>, dr: ptr<function, vec3<f32>>) {
  (*r) = 1.0;
  (*dr) = vec3<f32>(0.0);
  if ((mode == 0u)) {
    let R: f32 = length(q);
    let f: vec2<f32> = grRamp(((1.0 - R) / margin));
    (*r) = f.x;
    (*dr) = ((((-f.y) / margin) * q) / (max(R, 1e-5) * halfsize));
  } else if ((mode == 1u)) {
    let fx: vec2<f32> = grRamp(((1.0 - abs(q.x)) / margin));
    let fy: vec2<f32> = grRamp(((1.0 - abs(q.y)) / margin));
    let fz: vec2<f32> = grRamp(((1.0 - abs(q.z)) / margin));
    (*r) = ((fx.x * fy.x) * fz.x);
    (*dr) = (((-sign(q)) / (margin * halfsize)) * vec3<f32>(((fx.y * fy.x) * fz.x), ((fx.x * fy.y) * fz.x), ((fx.x * fy.x) * fz.y)));
  }
}
const ATLAS_W: u32 = 2048u;
const STARCOUNT: u32 = 1024u;
const BAR: f32 = 1.87500;
const FIREWORKS: i32 = 16;
const FIRE: array<vec4<f32>, 16> = array<vec4<f32>, 16>(vec4<f32>(139.00000, (-1.90000), 1.55000, (-1.60000)), vec4<f32>(140.00000, 1.80000, 1.75000, (-1.80000)), vec4<f32>(141.50000, (-0.70000), 2.15000, (-2.20000)), vec4<f32>(143.00000, 2.40000, 1.35000, (-1.40000)), vec4<f32>(143.50000, (-2.50000), 1.85000, (-1.90000)), vec4<f32>(144.00000, 0.00000, 2.25000, (-2.40000)), vec4<f32>(145.00000, 1.50000, 1.95000, (-2.00000)), vec4<f32>(145.50000, (-1.60000), 1.65000, (-1.50000)), vec4<f32>(146.00000, 2.60000, 2.05000, (-2.20000)), vec4<f32>(146.50000, (-2.30000), 2.15000, (-2.30000)), vec4<f32>(147.00000, 0.60000, 1.85000, (-1.70000)), vec4<f32>(147.50000, (-0.90000), 1.75000, (-1.60000)), vec4<f32>(148.00000, 0.00000, 2.05000, (-2.00000)), vec4<f32>(148.50000, 2.00000, 1.85000, (-1.80000)), vec4<f32>(149.00000, (-2.00000), 1.95000, (-1.90000)), vec4<f32>(149.75000, 0.90000, 2.25000, (-2.30000)));
const FIRE2: array<vec2<f32>, 16> = array<vec2<f32>, 16>(vec2<f32>(0.00000, 1.00000), vec2<f32>(1.00000, 1.10000), vec2<f32>(2.00000, 0.90000), vec2<f32>(3.00000, 0.90000), vec2<f32>(1.00000, 1.00000), vec2<f32>(0.00000, 1.50000), vec2<f32>(2.00000, 1.00000), vec2<f32>(3.00000, 1.00000), vec2<f32>(1.00000, 1.10000), vec2<f32>(0.00000, 1.00000), vec2<f32>(2.00000, 1.10000), vec2<f32>(1.00000, 0.90000), vec2<f32>(3.00000, 1.70000), vec2<f32>(0.00000, 1.10000), vec2<f32>(1.00000, 1.10000), vec2<f32>(2.00000, 1.00000));
const CHIMNEYS: u32 = 24u;
const CHIMNEY: array<vec3<f32>, 24> = array<vec3<f32>, 24>(vec3<f32>(0.79710, 0.57290, 0.59340), vec3<f32>((-0.94750), 0.27470, (-0.04180)), vec3<f32>(0.30330, 0.32360, 1.30520), vec3<f32>((-1.10950), 0.51300, 0.82350), vec3<f32>(1.07060, 0.42010, (-0.48240)), vec3<f32>((-0.83990), 0.35520, 1.45150), vec3<f32>(1.40870, 0.41960, (-0.02150)), vec3<f32>(1.46410, 0.41530, 0.59640), vec3<f32>(1.25550, 0.33900, 1.09290), vec3<f32>((-1.52580), 0.31040, 0.33580), vec3<f32>((-1.45780), 0.46420, (-0.23190)), vec3<f32>(0.82570, 0.36140, 1.66410), vec3<f32>(0.90120, 0.28510, (-1.23560)), vec3<f32>((-1.35310), 0.35220, (-0.86780)), vec3<f32>((-0.79780), 0.37000, (-1.35960)), vec3<f32>(0.50780, 0.50460, 2.20880), vec3<f32>((-2.01500), 0.37650, 0.00400), vec3<f32>((-2.02090), 0.31110, 0.68000), vec3<f32>(2.09720, 0.33420, 0.26380), vec3<f32>((-0.95490), 0.55590, 2.17670), vec3<f32>(1.91340, 0.43530, (-0.65500)), vec3<f32>(1.57450, 0.32430, 1.79110), vec3<f32>((-1.68610), 0.56230, 1.69930), vec3<f32>((-0.33920), 0.45550, (-1.91950)));
const NEARBALLS: i32 = 14;
const NEARBALL: array<i32, 28> = array<i32, 28>(94, 99, 85, 79, 76, 102, 107, 104, 91, 70, 96, 74, 110, 88, 133, 127, 131, 138, 135, 141, 117, 119, 145, 125, 144, 112, 121, 114);
const CL_FLAKE: vec2<u32> = vec2<u32>(0u, 350000u);
const CL_REINDEER: vec2<u32> = vec2<u32>(350000u, 700000u);
const CL_SLEIGH: vec2<u32> = vec2<u32>(1050000u, 500000u);
const CL_CAROUSEL: vec2<u32> = vec2<u32>(1550000u, 800000u);
const CL_CHURCH: vec2<u32> = vec2<u32>(2350000u, 560000u);
const CL_VILLAGE: vec2<u32> = vec2<u32>(2910000u, 1700000u);
const CL_TEXT: vec2<u32> = vec2<u32>(4610000u, 400000u);
const SEED: u32 = 1224u;
const TAU: f32 = 6.28318530718;
struct Target { p: vec3<f32>, n: vec3<f32>, surf: f32, col: vec3<f32>, em: f32, w: f32, siz: f32 }
fn rnd(id: u32, salt: u32) -> vec3<f32> {
  return grRand3(vec3<u32>(id, salt, SEED));
}
fn rot(a: f32) -> mat2x2<f32> {
  let c: f32 = cos(a);
  let s: f32 = sin(a);
  return mat2x2<f32>(c, s, (-s), c);
}
fn sq(x: f32) -> f32 {
  return (x * x);
}
fn onSphere(u: vec2<f32>) -> vec3<f32> {
  let c: f32 = ((2.0 * u.x) - 1.0);
  let s: f32 = sqrt(max((1.0 - (c * c)), 0.0));
  return vec3<f32>((s * cos((TAU * u.y))), c, (s * sin((TAU * u.y))));
}
fn ballPoint(u: vec3<f32>) -> vec3<f32> {
  return (onSphere(u.xy) * pow(u.z, (1.0 / 3.0)));
}
fn vnoise(x: vec3<f32>) -> f32 {
  let i: vec3<f32> = floor(x);
  let f: vec3<f32> = (x - i);
  let w: vec3<f32> = ((f * f) * (3.0 - (2.0 * f)));
  var c: array<f32, 8>;
  for (var k: i32 = 0; (k < 8); k++) {
    c[k] = grRand3(vec3<u32>(((vec3<i32>(i) + vec3<i32>((k & 1), ((k >> 1u) & 1), (k >> 2u))) + 4096))).x;
  }
  return mix(mix(mix(c[0], c[1], w.x), mix(c[2], c[3], w.x), w.y), mix(mix(c[4], c[5], w.x), mix(c[6], c[7], w.x), w.y), w.z);
}
fn fbm(x: vec3<f32>) -> f32 {
  return ((((0.53 * vnoise(x)) + (0.27 * vnoise(((x * 2.03) + 7.1)))) + (0.13 * vnoise(((x * 4.1) + 3.7)))) + (0.07 * vnoise((x * 8.3))));
}
fn spread(n: vec3<f32>, b: vec3<f32>, r: f32) -> vec3<f32> {
  let t: vec3<f32> = normalize(cross(n, select(vec3<f32>(1.0, 0.0, 0.0), vec3<f32>(0.0, 1.0, 0.0), (abs(n.y) < 0.9))));
  return (((t * cos((TAU * b.x))) + (cross(n, t) * sin((TAU * b.x)))) * ((sqrt(b.y) * r) * 1.2));
}
struct Texel { p: vec3<f32>, n: vec3<f32>, col: vec3<f32>, em: f32, ex: f32 }
fn blank() -> Target {
  var o: Target;
  o.p = vec3<f32>(0.0);
  o.n = vec3<f32>(0.0, 1.0, 0.0);
  o.surf = 0.0;
  o.col = vec3<f32>(0.86, 0.91, 1.0);
  o.em = 0.0;
  o.w = 1.0;
  o.siz = 1.0;
  return o;
}
const SNOWCOL: vec3<f32> = vec3<f32>(0.84, 0.90, 1.0);
const NEEDLE: vec3<f32> = vec3<f32>(0.022, 0.095, 0.045);
const GOLDCOL: vec3<f32> = vec3<f32>(1.0, 0.66, 0.24);
const WARM: vec3<f32> = vec3<f32>(1.0, 0.62, 0.26);
fn whole(w: f32) -> f32 {
  return ((floor((((w * 300.0) / TAU) + 0.5)) * TAU) / 300.0);
}
fn glint(id: u32, rate: f32) -> f32 {
  let h: vec3<f32> = rnd(id, 611u);
  var q1_: f32;
  if ((h.x < 0.06)) {
    q1_ = pow(max(sin(((TAU * h.y) + (uF[0].x * whole(((TAU * rate) * (0.5 + h.z)))))), 0.0), 24.0);
  } else {
    q1_ = 0.0;
  }
  return q1_;
}
const FIR_BRANCHES: f32 = 170.0;
fn branchAt(tree: u32, b: f32, s: f32, lat: f32, R: f32, outward: ptr<function, vec3<f32>>) -> vec3<f32> {
  let r: vec3<f32> = rnd(((tree * 977u) + u32(b)), 71u);
  let h: f32 = ((b + 0.5) / FIR_BRANCHES);
  let L: f32 = (((R * pow((1.0 - h), 0.82)) * (0.76 + (0.36 * r.x))) + 0.010);
  let a: f32 = ((b * 2.399963) + (0.7 * r.y));
  (*outward) = vec3<f32>(cos(a), 0.0, sin(a));
  let side: vec3<f32> = vec3<f32>((-(*outward).z), 0.0, (*outward).x);
  let droop: f32 = mix(0.62, 0.30, h);
  return (((vec3<f32>(0.0, (0.075 + (0.905 * h)), 0.0) + ((*outward) * (L * s))) + (side * (L * lat))) + vec3<f32>(0.0, (L * (((0.20 * s) - ((droop * s) * s)) - (((0.20 * lat) * lat) / max(s, 0.1)))), 0.0));
}
fn fir(u: vec3<f32>, v: vec3<f32>, tree: u32, R: f32, snowy: f32, p: ptr<function, vec3<f32>>, n: ptr<function, vec3<f32>>, col: ptr<function, vec3<f32>>, order: ptr<function, f32>, snow: ptr<function, f32>) {
  (*snow) = 0.0;
  if ((u.x < 0.045)) {
    let y: f32 = (v.x * 0.93);
    let a: f32 = (TAU * v.y);
    (*n) = vec3<f32>(cos(a), 0.1, sin(a));
    (*p) = (vec3<f32>(0.0, y, 0.0) + (((*n) * vec3<f32>(1.0, 0.0, 1.0)) * ((0.020 * (1.0 - y)) + 0.003)));
    (*col) = vec3<f32>(0.16, 0.085, 0.045);
    (*order) = (0.8 * y);
    return;
  }
  let h: f32 = (1.0 - pow((1.0 - ((u.x - 0.045) / 0.955)), 0.56));
  let b: f32 = min(floor((h * FIR_BRANCHES)), (FIR_BRANCHES - 1.0));
  let s0: f32 = ((floor((sqrt(u.y) * 9.0)) + 0.6) / 9.6);
  let t: f32 = (v.x * v.x);
  let sg: f32 = select(1.0, (-1.0), (u.z < 0.5));
  let tl: f32 = (((0.40 * (1.05 - s0)) * sstep1(0.0, 0.25, s0)) + 0.03);
  let stem: f32 = step(0.80, v.y);
  let s: f32 = mix((s0 + ((0.62 * t) * tl)), u.y, stem);
  let lat: f32 = mix(((sg * t) * tl), 0.0, stem);
  var o: vec3<f32>;
  (*p) = branchAt(tree, b, s, lat, R, &o);
  let j: vec3<f32> = (rnd((u32((u.x * 16777216.0)) ^ u32((v.z * 8388608.0))), 72u) - 0.5);
  (*snow) = step(v.z, (snowy * (0.45 + (0.55 * s))));
  let lat3: vec3<f32> = vec3<f32>((-o.z), 0.0, o.x);
  let along: f32 = ((floor((select(t, s, (stem > 0.5)) * 46.0)) + 0.5) / 46.0);
  let sn: f32 = mix((s0 + ((0.62 * along) * tl)), along, stem);
  let ln: f32 = mix(((sg * along) * tl), 0.0, stem);
  var o2: vec3<f32>;
  let q0: vec3<f32> = branchAt(tree, b, sn, ln, R, &o2);
  let nr: vec3<f32> = rnd(((((((u32(b) * 7919u) + (u32((s0 * 9.6)) * 6131u)) + (u32((along * 46.0)) * 53u)) + (u32(floor(((j.x + 0.5) * 7.0))) * 977u)) + select(0u, 17u, (sg > 0.0))) + select(0u, 31u, (stem > 0.5))), 73u);
  let dir: vec3<f32> = normalize(((((o * 0.55) + (lat3 * select((0.7 * sg), ((nr.y * 2.0) - 1.0), (stem > 0.5)))) + ((nr - 0.5) * vec3<f32>(1.5, 1.3, 1.5))) + vec3<f32>(0.0, 0.18, 0.0)));
  let leaf: vec3<f32> = (q0 + (dir * ((0.011 + (0.009 * nr.z)) * (j.y + 0.5))));
  (*p) = mix(leaf, (((*p) + (j * vec3<f32>(0.013, 0.007, 0.013))) + vec3<f32>(0.0, 0.009, 0.0)), vec3<f32>((*snow)));
  (*n) = mix(normalize((((o * 0.8) + vec3<f32>(0.0, 0.55, 0.0)) + ((nr - 0.5) * 1.5))), normalize(((vec3<f32>(0.0, 1.0, 0.0) + (o * 0.35)) + (j * 0.8))), vec3<f32>((*snow)));
  (*col) = mix(((NEEDLE * (0.7 + (1.1 * v.z))) * mix(vec3<f32>(1.0), vec3<f32>(1.5, 1.25, 0.8), vec3<f32>((s * 0.5)))), SNOWCOL, vec3<f32>((*snow)));
  (*order) = ((0.72 * h) + (0.28 * s));
}
fn forestGround(x: vec2<f32>) -> f32 {
  return ((((0.10 * sin(((0.7 * x.x) + 0.5))) * cos((0.6 * x.y))) + (0.05 * sin(((1.9 * x.x) + (1.3 * x.y))))) + (0.55 * sq(sstep1(1.4, 5.5, abs((x.x + (0.25 * sin((0.8 * x.y)))))))));
}
fn townGround(x: vec2<f32>) -> f32 {
  let r: f32 = length(vec2<f32>((x.x * 0.85), (x.y + 0.1)));
  return ((((0.05 * sin(((1.7 * x.x) + 0.4))) * cos(((1.3 * x.y) - 0.7))) + (0.30 * pow(clamp(((r - 1.7) / 2.2), 0.0, 1.0), 1.5))) + ((0.10 * sin(((0.9 * x.x) + (2.1 * x.y)))) * clamp(((r - 1.2) / 2.0), 0.0, 1.0)));
}
fn rideGround(x: vec2<f32>) -> f32 {
  let k: f32 = (TAU / 12.0);
  return ((((0.050 * sin((((2.0 * k) * x.x) + (1.1 * x.y)))) + (0.026 * sin((((5.0 * k) * x.x) - (2.3 * x.y))))) + (0.40 * sq(sstep1(0.7, 3.6, abs(x.y))))) + (0.010 * sin((((14.0 * k) * x.x) + (5.0 * x.y)))));
}
fn bend(p: ptr<function, vec3<f32>>, n: ptr<function, vec3<f32>>, j: vec2<f32>, a: f32) {
  let m: mat2x2<f32> = rot(a);
  let q2_ = (j + (m * ((*p).xy - j)));
  (*p).x = q2_.x;
  (*p).y = q2_.y;
  let q3_ = (m * (*n).xy);
  (*n).x = q3_.x;
  (*n).y = q3_.y;
}
fn deerPose(p: ptr<function, vec3<f32>>, n: ptr<function, vec3<f32>>, ex: f32, ph: f32, amt: f32, stream: f32) {
  let bone: u32 = u32(ex);
  let s: f32 = fract(ex);
  let y: f32 = (*p).y;
  let z: f32 = (*p).z;
  if (((bone >= 1u) && (bone <= 4u))) {
    let f: f32 = fract((ph - k_off_0[(bone - 1u)]));
    let hind: bool = (bone <= 2u);
    let swing: f32 = clamp(((f - 0.34) / 0.66), 0.0, 1.0);
    let hip: f32 = (amt * select(mix((-0.66), 0.62, ((swing * swing) * (3.0 - (2.0 * swing)))), mix(0.62, (-0.66), (f / 0.34)), (f < 0.34)));
    let flex: f32 = (amt * pow(max(sin((3.14159 * clamp((swing * 1.12), 0.0, 1.0))), 0.0), 1.2));
    let J0: vec2<f32> = select(vec2<f32>(0.25, (-0.03)), vec2<f32>((-0.36), 0.0), hind);
    let J1: vec2<f32> = select(vec2<f32>(0.24, (-0.21)), vec2<f32>((-0.33), (-0.22)), hind);
    let J2: vec2<f32> = select(vec2<f32>(0.25, (-0.45)), vec2<f32>((-0.44), (-0.44)), hind);
    let J3: vec2<f32> = select(vec2<f32>(0.25, (-0.70)), vec2<f32>((-0.395), (-0.70)), hind);
    bend(p, n, J3, ((select((-1.1), (-1.0), hind) * flex) * sstep1((J3.y + 0.03), (J3.y - 0.03), y)));
    bend(p, n, J2, ((select((-1.75), 1.15, hind) * flex) * sstep1((J2.y + 0.05), (J2.y - 0.05), y)));
    bend(p, n, J1, ((select(0.75, (-0.95), hind) * flex) * sstep1((J1.y + 0.07), (J1.y - 0.07), y)));
    bend(p, n, J0, ((hip * select(0.95, 0.92, hind)) * sstep1((J0.y + 0.13), (J0.y - 0.16), y)));
  } else if ((bone == 5u)) {
    bend(p, n, vec2<f32>(0.30, 0.10), ((((0.10 * sin(((TAU * ph) + 0.6))) - 0.10) * amt) * sstep1(0.0, 0.35, dot(((*p).xy - vec2<f32>(0.30, 0.10)), vec2<f32>(0.5, 0.86)))));
  } else if ((bone == 6u)) {
    let k: f32 = (s * s);
    (*p).y += ((((amt * stream) * ((0.62 * s) - 0.05)) * s) + (((0.05 * k) * sin(((TAU * ph) - (4.0 * s)))) * amt));
    (*p).x -= (((amt * stream) * 0.22) * k);
    (*p).z += (((0.10 * k) * sin(((((TAU * 0.5) * ph) - (3.0 * s)) + (9.0 * z)))) * (0.4 + amt));
  } else if ((bone == 7u)) {
    bend(p, n, vec2<f32>(0.30, 0.10), (((0.10 * sin(((TAU * ph) + 0.6))) - 0.10) * amt));
    (*p) += ((((amt * stream) * s) * s) * vec3<f32>((-0.085), (0.030 + (0.030 * sin((((TAU * ph) - (5.0 * s)) + (14.0 * z))))), (0.022 * sin(((TAU * ph) + (11.0 * z))))));
  }
  if ((bone != 8u)) {
    bend(p, n, vec2<f32>(0.0), ((0.085 * sin(((TAU * ph) + 0.9))) * amt));
    (*p).y += ((0.055 * sin(((TAU * ph) - 1.0))) * amt);
  }
}
fn isNose(ex: f32) -> bool {
  return (abs((ex - 5.5)) < 0.1);
}
fn lightNose(o: ptr<function, Target>, k: f32) {
  (*o).col = mix((*o).col, vec3<f32>(1.0, 0.030, 0.016), vec3<f32>(k));
  (*o).em = (k * (1.5 + (0.9 * uF[20].x)));
}
fn bar(b: f32) -> f32 {
  return (b * BAR);
}
fn ease(x_in: f32) -> f32 {
  var x = x_in;
  x = clamp(x, 0.0, 1.0);
  return ((x * x) * (3.0 - (2.0 * x)));
}
fn crystal(id: u32, v: f32) -> Target {
  var o: Target = blank();
  let t: f32 = select(uF[0].x, (uF[0].x - 300.0), (uF[0].x > 150.0));
  let a: vec3<f32> = rnd(id, 21u);
  let b: vec3<f32> = rnd(id, 22u);
  if ((v < 0.82)) {
    let x: Texel = cloudAt(CL_FLAKE, u32((a.x * f32(CL_FLAKE.y))));
    let d: f32 = (x.ex - uF[3].x);
    let wait: f32 = max(d, 0.0);
    let s: u32 = u32((a.y * 12.0));
    var p: vec3<f32> = (x.p + spread(x.n, b, 0.0012));
    var n: vec3<f32> = x.n;
    let along: f32 = p.x;
    if (((s & 1u) == 1u)) {
      p.y = (-p.y);
      n.y = (-n.y);
    }
    let m: mat2x2<f32> = rot(((f32((s >> 1u)) * TAU) / 6.0));
    let q4_ = (m * p.xy);
    p.x = q4_.x;
    p.y = q4_.y;
    let q5_ = (m * n.xy);
    n.x = q5_.x;
    n.y = q5_.y;
    p += ((((normalize((p + 1e-4)) * 0.9) + (ballPoint(b) * 0.8)) * wait) * 1.6);
    let q6_ = (rot((wait * 2.2)) * p.xy);
    p.x = q6_.x;
    p.y = q6_.y;
    let tilt: f32 = (0.42 * sin(((0.21 * t) + 0.4)));
    let spin: f32 = (0.055 * t);
    let q7_ = (rot(spin) * p.xy);
    p.x = q7_.x;
    p.y = q7_.y;
    let q8_ = (rot(spin) * n.xy);
    n.x = q8_.x;
    n.y = q8_.y;
    let q9_ = (rot(tilt) * p.xz);
    p.x = q9_.x;
    p.z = q9_.y;
    let q10_ = (rot(tilt) * n.xz);
    n.x = q10_.x;
    n.z = q10_.y;
    let q11_ = (rot((0.20 * sin((0.17 * t)))) * p.yz);
    p.y = q11_.x;
    p.z = q11_.y;
    let q12_ = (rot((0.20 * sin((0.17 * t)))) * n.yz);
    n.y = q12_.x;
    n.z = q12_.y;
    o.p = (p * 0.96);
    o.n = n;
    o.surf = (1.0 - sstep1(0.0, 0.03, d));
    o.w = mix((((0.05 * sstep1(0.30, 0.0, d)) + (0.25 * sstep1(0.05, 0.0, d))) * sstep1(0.5, 12.0, t)), 1.0, o.surf);
    let thin: f32 = (((1.6 * length(x.p.xy)) + (0.9 * n.x)) + (0.15 * t));
    o.col = mix(mix(vec3<f32>(0.62, 0.80, 1.0), vec3<f32>(0.92, 0.96, 1.0), vec3<f32>(a.z)), (0.62 + (0.38 * cos((TAU * (thin + vec3<f32>(0.0, 0.33, 0.67)))))), vec3<f32>(0.32));
    let k: i32 = i32(clamp((along * 16.0), 0.0, 15.0));
    o.em = (((0.8 * exp((-sq((d / 0.018))))) + ((0.55 * uF[(16 + (k / 4))][(k % 4)]) * o.surf)) + ((7.0 * glint(id, 0.5)) * o.surf));
    o.siz = 1.0;
  } else {
    o.p = ((ballPoint(a) * vec3<f32>(2.6, 1.7, 2.2)) + (0.10 * sin((((vec3<f32>(0.21, 0.17, 0.13) * t) * 2.0) + (TAU * b)))));
    o.w = select((0.5 * sstep1((-10.0), 0.0, t)), 0.0, (b.z > 0.12));
    o.siz = (0.35 + (2.0 * step(0.985, b.x)));
    o.em = (2.0 * glint(id, 0.35));
    if ((b.z > 0.982)) {
      let fall: f32 = clamp(((-t) / 6.4), 0.0, 1.0);
      let s: f32 = (a.y * a.y);
      let sway: f32 = (fall * sin((2.1 * t)));
      let arm: vec2<f32> = (rot((((floor((a.x * 6.0)) * TAU) / 6.0) + (0.5 * t))) * vec2<f32>((0.034 * s), 0.0));
      o.p = ((vec3<f32>((arm + (0.16 * vec2<f32>(sway, 0.0))), 0.0) + (ballPoint(vec3<f32>(a.z, fract((a.x * 97.0)), b.x)) * 0.0022)) + vec3<f32>(0.0, ((0.62 * fall) * (0.35 + (0.65 * fall))), 0.0));
      o.w = (((0.45 * (1.0 - s)) * sstep1((-6.6), (-5.6), t)) * (1.0 - sstep1(1.6, 3.4, t)));
      o.siz = 0.5;
      o.col = vec3<f32>(0.78, 0.90, 1.0);
      o.em = (0.9 + (1.6 * pow((0.5 + (0.5 * sin((3.1 * t)))), 6.0)));
    }
  }
  return o;
}
fn firTree(o: ptr<function, Target>, id: u32, tree: u32, at: vec3<f32>, H: f32, R: f32, snowy: f32, g: f32) {
  let u: vec3<f32> = rnd(id, 41u);
  let w: vec3<f32> = rnd(id, 42u);
  var p: vec3<f32>;
  var n: vec3<f32>;
  var col: vec3<f32>;
  var order: f32;
  var snow: f32;
  fir(u, w, tree, R, snowy, &p, &n, &col, &order, &snow);
  let e: f32 = ease(g);
  let late: f32 = ease(((g * 1.6) - 0.6));
  let q13_ = ((rot((1.7 * (1.0 - e))) * p.xz) * mix(0.25, 1.0, late));
  p.x = q13_.x;
  p.z = q13_.y;
  p.y *= mix(0.10, 1.0, e);
  p.x += ((((0.012 * p.y) * p.y) * sin(((0.9 * uF[0].x) + f32(tree)))) + (((uF[24].x * 0.05) * p.y) * p.y));
  (*o).p = (at + (p * H));
  (*o).n = n;
  (*o).surf = 1.0;
  (*o).col = col;
  (*o).w = sstep1(0.0, 0.10, ((g * 1.25) - order));
  (*o).em = ((snow * 2.2) * glint(id, 0.35));
  (*o).siz = mix(1.15, 1.0, snow);
}
fn forest(id: u32, v: f32) -> Target {
  var o: Target = blank();
  let a: vec3<f32> = rnd(id, 23u);
  let b: vec3<f32> = rnd(id, 24u);
  if ((v < 0.33)) {
    let x: vec2<f32> = vec2<f32>((((2.0 * a.x) - 1.0) * 5.4), (3.6 - (9.4 * a.y)));
    o.p = vec3<f32>(x.x, (forestGround(x) - ((0.03 * a.z) * a.z)), x.y);
    o.n = normalize((normalize(vec3<f32>((forestGround((x - vec2<f32>(0.03, 0.0))) - forestGround((x + vec2<f32>(0.03, 0.0)))), 0.06, (forestGround((x - vec2<f32>(0.0, 0.03))) - forestGround((x + vec2<f32>(0.0, 0.03)))))) + (0.35 * (b - 0.5))));
    o.surf = 1.0;
    o.col = SNOWCOL;
    o.em = (2.6 * glint(id, 0.3));
    o.siz = 1.5;
  } else if ((v < 0.965)) {
    let N: f32 = 46.0;
    let k: f32 = floor((pow(((v - 0.33) / 0.635), 1.30) * N));
    let r: vec3<f32> = rnd((u32(k) + 500u), 31u);
    let side: f32 = select((-1.0), 1.0, (gmod1(k, 2.0) < 0.5));
    let x: vec2<f32> = vec2<f32>((side * ((0.78 + ((3.7 * k) / N)) + (0.5 * r.x))), (2.7 - (8.2 * fract(((k * 0.6180340) + 0.20)))));
    let start: f32 = (16.2 + (9.0 * fract((k * 0.7548777))));
    firTree(&o, id, (u32(k) + 100u), vec3<f32>(x.x, (forestGround(x) - 0.02), x.y), mix(1.05, 2.15, r.y), mix(0.25, 0.33, r.z), 0.62, ((uF[0].x - bar(start)) / bar(3.2)));
  } else {
    let N: f32 = 90.0;
    let k: f32 = floor((((v - 0.965) / 0.035) * N));
    let r: vec3<f32> = rnd((u32(k) + 700u), 32u);
    let q: vec3<f32> = rnd((u32(k) + 700u), 33u);
    let c: vec3<f32> = (vec3<f32>(((r.x - 0.5) * 3.4), (0.16 + ((1.0 * r.y) * r.y)), (3.0 - (8.0 * r.z))) + (0.16 * sin(((vec3<f32>(0.41, 0.53, 0.37) * uF[0].x) + (TAU * q)))));
    o.p = (c + (onSphere(a.xy) * 0.009));
    o.n = onSphere(a.xy);
    o.col = mix(WARM, vec3<f32>(1.0, 0.80, 0.50), vec3<f32>(q.x));
    o.em = ((7.0 * (0.35 + (0.65 * sq(sin(((0.8 * uF[0].x) + (TAU * q.y))))))) * ease(((uF[0].x - bar((18.0 + (8.0 * q.z)))) / 3.0)));
    o.w = select(0.0, 1.0, (o.em > 0.01));
    o.siz = 0.7;
  }
  return o;
}
fn village(id: u32, v: f32, lit: f32) -> Target {
  var o: Target = blank();
  let a: vec3<f32> = rnd(id, 25u);
  let b: vec3<f32> = rnd(id, 26u);
  if ((v < 0.52)) {
    let own: f32 = (f32(CL_CHURCH.y) / f32((CL_CHURCH.y + CL_VILLAGE.y)));
    let want: f32 = select(own, 0.62, ((lit < 0.5) && (uF[0].x >= bar(40.0))));
    let church: bool = (a.x < want);
    let s: f32 = (v / 0.52);
    var q14_: Texel;
    if (church) {
      q14_ = cloudAt(CL_CHURCH, u32((s * f32(CL_CHURCH.y))));
    } else {
      q14_ = cloudAt(CL_VILLAGE, u32((s * f32(CL_VILLAGE.y))));
    }
    let x: Texel = q14_;
    o.p = (x.p + spread(x.n, b, 0.0013));
    o.n = x.n;
    o.surf = 1.0;
    o.col = x.col;
    o.siz = select(((1.0 - own) / (1.0 - want)), (own / want), church);
    let dial: vec2<f32> = ((x.p.xy - vec2<f32>(0.0, 0.48306)) / 0.058);
    if (((dot(dial, dial) < 0.81) && (abs((x.p.z + 0.609)) < 0.004))) {
      let hm: vec2<f32> = (TAU * vec2<f32>((uF[26].w * 2.0), (uF[26].w * 24.0)));
      let h1: vec2<f32> = vec2<f32>(sin(hm.x), cos(hm.x));
      let h2: vec2<f32> = vec2<f32>(sin(hm.y), cos(hm.y));
      let hand: bool = ((((abs(((dial.x * h1.y) - (dial.y * h1.x))) < 0.085) && (dot(dial, h1) > (-0.1))) && (dot(dial, h1) < 0.50)) || (((abs(((dial.x * h2.y) - (dial.y * h2.x))) < 0.060) && (dot(dial, h2) > (-0.1))) && (dot(dial, h2) < 0.80)));
      let on_: f32 = max(lit, ease(((uF[0].x - bar(39.9)) / 0.35)));
      o.col = select(mix(vec3<f32>(0.05, 0.07, 0.11), vec3<f32>(1.0, 0.80, 0.50), vec3<f32>(on_)), vec3<f32>(0.03), hand);
      o.em = select((0.75 * on_), 0.0, hand);
    } else if ((x.em > 0.0)) {
      let on_: f32 = max(lit, ease(((uF[0].x - x.ex) / 0.35)));
      let f: f32 = fract((x.ex * 7.31));
      let flick: f32 = ((0.88 + (0.12 * sin(((TAU * f) + (uF[0].x * (2.0 + (5.0 * f))))))) + ((1.1 * exp((-sq((((uF[0].x - x.ex) - 0.3) / 0.25))))) * (1.0 - lit)));
      o.em = ((x.em * on_) * flick);
      o.col = mix(vec3<f32>(0.05, 0.07, 0.11), x.col, vec3<f32>(on_));
    } else {
      o.em = ((1.6 * glint(id, 0.25)) * step(0.7, x.col.b));
    }
  } else if ((v < 0.78)) {
    let r: f32 = (4.3 * sqrt(a.x));
    let h: f32 = (TAU * a.y);
    let x: vec2<f32> = vec2<f32>(((r * cos(h)) * 1.08), ((r * sin(h)) * 0.92));
    let road: f32 = (sstep1(0.24, 0.12, abs((x.x + (0.05 * sin((3.0 * x.y)))))) * step((-0.6), x.y));
    o.p = vec3<f32>(x.x, ((townGround(x) - (0.012 * road)) - ((0.02 * a.z) * a.z)), x.y);
    o.n = normalize((normalize(vec3<f32>((townGround((x - vec2<f32>(0.03, 0.0))) - townGround((x + vec2<f32>(0.03, 0.0)))), 0.06, (townGround((x - vec2<f32>(0.0, 0.03))) - townGround((x + vec2<f32>(0.0, 0.03)))))) + (0.4 * (b - 0.5))));
    o.surf = 1.0;
    o.col = mix(SNOWCOL, vec3<f32>(0.62, 0.62, 0.66), vec3<f32>((road * 0.7)));
    o.em = (2.2 * glint(id, 0.3));
    o.siz = 1.5;
  } else if ((v < 0.955)) {
    let N: f32 = 64.0;
    let k: f32 = floor((((v - 0.78) / 0.175) * N));
    let r: vec3<f32> = rnd((u32(k) + 800u), 34u);
    let rad: f32 = (2.75 + (1.45 * r.x));
    let h: f32 = (TAU * fract(((k * 0.6180340) + (0.03 * r.y))));
    let x: vec2<f32> = vec2<f32>(((rad * cos(h)) * 1.05), ((rad * sin(h)) * 0.90));
    firTree(&o, id, (u32(k) + 200u), vec3<f32>(x.x, (townGround(x) - 0.01), x.y), (mix(0.42, 0.92, r.z) * select(1.0, 0.55, (x.y > 1.6))), 0.30, 0.62, 1.0);
  } else {
    let k: u32 = (u32((((v - 0.955) / 0.045) * f32(CHIMNEYS))) % CHIMNEYS);
    let age: f32 = fract((a.x + (uF[0].x * 0.085)));
    let s: f32 = (age * age);
    o.p = (((CHIMNEY[k] + vec3<f32>(((0.30 * age) + ((0.10 * s) * sin((((3.0 * age) + (uF[0].x * 0.5)) + f32(k))))), (0.62 * age), ((0.10 * age) + (0.06 * sin(((5.0 * age) + f32(k))))))) + (ballPoint(b) * (0.012 + (0.10 * age)))) + ((uF[24].xyz * 0.25) * s));
    o.w = ((sstep1(0.0, 0.08, age) * sq((1.0 - age))) * 0.8);
    o.col = vec3<f32>(0.60, 0.66, 0.78);
    o.siz = 0.7;
  }
  return o;
}
fn carousel(id: u32, v: f32) -> Target {
  var o: Target = blank();
  let a: vec3<f32> = rnd(id, 27u);
  let b: vec3<f32> = rnd(id, 28u);
  if ((v < 0.40)) {
    let x: Texel = cloudAt(CL_CAROUSEL, u32(((v / 0.40) * f32(CL_CAROUSEL.y))));
    o.p = (x.p + spread(x.n, b, 0.0020));
    o.n = x.n;
    o.surf = 1.0;
    o.col = x.col;
    o.em = x.em;
    if (((x.ex < 0.5) || (x.ex > 1.5))) {
      let q15_ = (rot(uF[3].y) * o.p.xz);
      o.p.x = q15_.x;
      o.p.z = q15_.y;
      let q16_ = (rot(uF[3].y) * o.n.xz);
      o.n.x = q16_.x;
      o.n.z = q16_.y;
    }
    if ((x.ex > 1.5)) {
      let i: f32 = ((x.ex - 2.0) * 64.0);
      let wave: f32 = pow((0.5 + (0.5 * cos((TAU * ((i / 6.0) - (uF[0].x * 1.0667)))))), 3.0);
      o.em *= ((ease(((uF[0].x - bar((47.9 + ((i / 48.0) * 0.9)))) / 0.3)) * ((0.40 + (0.75 * wave)) + (0.9 * uF[(16 + ((i32(i) % 16) / 4))][((i32(i) % 16) % 4)]))) * (1.0 - ((0.75 * uF[23].w) * step(0.5, fract(((uF[0].x * 7.3) + (i * 0.37)))))));
    }
  } else if ((v < 0.84)) {
    let j: f32 = floor((((v - 0.40) / 0.44) * 8.0));
    let x: Texel = cloudAt(CL_REINDEER, u32((a.x * f32(CL_REINDEER.y))));
    let hero: f32 = select(0.0, uF[23].w, (j < 0.5));
    let S: f32 = 0.375;
    let h: f32 = select((uF[3].y + ((j * TAU) / 8.0)), 0.0, (hero > 0.0));
    var p: vec3<f32> = (x.p + spread(x.n, b, 0.0020));
    var n: vec3<f32> = x.n;
    let pole: bool = (x.ex > 7.99);
    if ((!pole)) {
      deerPose(&p, &n, x.ex, mix((0.60 + (0.09 * j)), uF[3].z, ease((hero * 3.0))), mix(0.72, 1.0, hero), (0.25 + (0.75 * hero)));
    }
    let fwd: vec3<f32> = vec3<f32>((-sin(h)), 0.0, cos(h));
    let lat: vec3<f32> = cross(fwd, vec3<f32>(0.0, 1.0, 0.0));
    let rad: vec3<f32> = vec3<f32>(cos(h), 0.0, sin(h));
    let bob: f32 = (0.075 * sin(((uF[3].y * 3.0) + (j * 2.4))));
    o.p = (((rad * 0.76) + select(vec3<f32>(0.0, ((((0.08 + (0.90 * S)) + 0.055) + bob) + (S * p.y)), 0.0), vec3<f32>(0.0, (0.08 + ((1.13 * (p.y + 1.0)) / 2.6)), 0.0), pole)) + (((fwd * p.x) + (lat * p.z)) * S));
    o.n = (((fwd * n.x) + vec3<f32>(0.0, n.y, 0.0)) + (lat * n.z));
    o.surf = 1.0;
    o.em = (max(x.em, 0.0) * (0.5 + (1.2 * uF[(16 + ((i32(j) * 2) / 4))][((i32(j) * 2) % 4)])));
    o.siz = 0.8;
    o.col = x.col;
    if ((x.em < (-0.5))) {
      o.col = min((mix(x.col, vec3<f32>(0.90, 0.88, 0.84), vec3<f32>(k_coat_1[i32(j)].a)) * k_coat_1[i32(j)].rgb), vec3<f32>(0.95));
    }
    if (((j < 0.5) && isNose(x.ex))) {
      lightNose(&o, ease(((uF[0].x - bar(62.6)) / 0.7)));
      o.em *= 2.0;
    }
    if ((j < 0.5)) {
      var q17_: f32;
      if (pole) {
        q17_ = (1.0 - ease((uF[23].w * 4.0)));
      } else {
        q17_ = 1.0;
      }
      o.w = q17_;
      o.p += (((((fwd * 1.5) * hero) + ((rad * 1.0) * ease(hero))) * step(0.0, hero)) + (vec3<f32>(0.0, (((0.75 * hero) - ((0.55 * hero) * hero)) * step(1e-4, hero)), 0.0) * select(1.0, 0.0, pole)));
    }
  } else if ((v < 0.975)) {
    let r: f32 = (1.12 + (1.9 * sqrt(a.x)));
    let h: f32 = (TAU * a.y);
    let x: vec2<f32> = (vec2<f32>(cos(h), sin(h)) * r);
    o.p = vec3<f32>(x.x, (((-0.03) + (0.035 * (vnoise(vec3<f32>((x * 2.2), 3.0)) - 0.5))) + (0.02 * sstep1(1.2, 2.6, r))), x.y);
    o.n = normalize((vec3<f32>(0.0, 1.0, 0.0) + (0.45 * (b - 0.5))));
    o.surf = 1.0;
    o.col = SNOWCOL;
    o.em = (2.0 * glint(id, 0.3));
    o.siz = 1.4;
  } else {
    let age: f32 = fract((a.x + (uF[0].x * 0.10)));
    let h: f32 = ((TAU * (a.y + (0.55 * age))) + (uF[3].y * 0.7));
    o.p = ((vec3<f32>(cos(h), 0.0, sin(h)) * ((1.15 + (0.5 * a.z)) + (0.15 * sin((TAU * age))))) + vec3<f32>(0.0, (0.05 + (1.9 * age)), 0.0));
    o.col = GOLDCOL;
    o.em = ((3.0 * sq(sin((TAU * (b.x + (uF[0].x * (0.4 + b.y))))))) * ease(((uF[0].x - bar(49.0)) / 3.0)));
    o.w = (sin((3.14159 * age)) * step(0.94, b.z));
    o.siz = 0.8;
  }
  return o;
}
const TEAM: f32 = 0.50;
fn flyRig(p_in: vec3<f32>, isDir: bool) -> vec3<f32> {
  var p = p_in;
  let q18_ = (rot(uF[21].x) * p.xy);
  p.x = q18_.x;
  p.y = q18_.y;
  let q19_ = (rot(uF[21].y) * p.yz);
  p.y = q19_.x;
  p.z = q19_.y;
  return select((p + vec3<f32>(uF[21].w, uF[21].z, 0.0)), p, isDir);
}
fn team(id: u32, v: f32) -> Target {
  var o: Target = blank();
  let a: vec3<f32> = rnd(id, 29u);
  let b: vec3<f32> = rnd(id, 30u);
  var p: vec3<f32>;
  var n: vec3<f32>;
  let bounce: f32 = (0.012 * sin(((TAU * uF[3].z) + 0.5)));
  if ((v < 0.57)) {
    let x: Texel = cloudAt(CL_REINDEER, u32((a.x * f32(CL_REINDEER.y))));
    p = (x.p + spread(x.n, b, 0.0016));
    n = x.n;
    deerPose(&p, &n, x.ex, uF[3].z, 1.0, 1.0);
    o.w = select(1.0, 0.0, (x.ex > 7.99));
    p = ((p + vec3<f32>(1.12, 0.835, 0.0)) * TEAM);
    o.col = x.col;
    o.em = ((max(x.em, 0.0) * (0.6 + (1.4 * uF[20].x))) * select(1.0, 0.6, (x.ex > 4.5)));
    if (isNose(x.ex)) {
      lightNose(&o, 1.0);
    }
  } else if ((v < 0.96)) {
    let x: Texel = cloudAt(CL_SLEIGH, u32((a.x * f32(CL_SLEIGH.y))));
    p = (x.p + spread(x.n, b, 0.0016));
    n = x.n;
    if ((x.ex >= 1.0)) {
      let s: f32 = fract(x.ex);
      bend(&p, &n, vec2<f32>(0.05, 0.13), ((0.05 * sin((TAU * uF[3].z))) - 0.03));
      p.y += (0.014 * sin(((TAU * uF[3].z) - 0.7)));
      if ((x.ex >= 2.0)) {
        p += (s * vec3<f32>((-0.04), (0.045 * sin((((TAU * uF[3].z) * 1.0) - (7.0 * s)))), (0.05 * sin((((TAU * uF[3].z) * 0.5) - (6.0 * s))))));
      }
    }
    p = ((p + vec3<f32>((-0.92), 0.835, 0.0)) * TEAM);
    p.y += bounce;
    o.col = x.col;
    o.em = (x.em * (0.55 + (0.9 * sq(sin((3.14159 * ((p.x * 9.0) - (uF[0].x * 2.133))))))));
  } else {
    let s: f32 = b.x;
    let z: f32 = select(1.0, (-1.0), (b.y < 0.5));
    if ((b.z < 0.5)) {
      p = mix(vec3<f32>((-0.51), (0.35 + 0.835), (0.095 * z)), vec3<f32>((1.12 + 0.836), (1.06 + (0.06 * sin(((TAU * uF[3].z) + 0.6)))), (0.05 * z)), vec3<f32>(s));
      p.y -= (((0.30 * s) * (1.0 - s)) + ((((0.03 * sin((TAU * (uF[3].z - (1.5 * s))))) * s) * (1.0 - s)) * 4.0));
    } else {
      p = mix(vec3<f32>((-0.30), 0.42, (0.25 * z)), vec3<f32>(1.30, (0.80 + (0.05 * sin(((TAU * uF[3].z) - 1.0)))), (0.19 * z)), vec3<f32>(s));
      p.y -= (0.05 * sin((3.14159 * s)));
    }
    n = onSphere(a.xy);
    p = ((p + (n * 0.010)) * TEAM);
    o.col = select(vec3<f32>(0.85, 0.55, 0.18), vec3<f32>(0.20, 0.08, 0.04), (b.z < 0.5));
  }
  o.surf = 1.0;
  o.siz = 0.62;
  o.p = flyRig(p, false);
  o.n = flyRig(n, true);
  return o;
}
fn wrapX(x_in: f32, edge: ptr<function, f32>) -> f32 {
  var x = x_in;
  x = (gmod1((x + 6.0), 12.0) - 6.0);
  (*edge) = sstep1(6.0, 5.2, abs(x));
  return x;
}
fn ride(id: u32, v: f32) -> Target {
  var o: Target = blank();
  let a: vec3<f32> = rnd(id, 35u);
  let b: vec3<f32> = rnd(id, 36u);
  var edge: f32;
  if ((v < 0.33)) {
    o = team(id, (v / 0.33));
    o.p.y += rideGround(vec2<f32>((uF[3].w + 0.2), 0.0));
  } else if ((v < 0.42)) {
    let age: f32 = fract((a.x + (uF[0].x * 1.35)));
    let z: f32 = select(1.0, (-1.0), (b.y < 0.5));
    let hoof: bool = (v < 0.375);
    let from_: vec3<f32> = select(vec3<f32>(mix((-0.85), (-0.25), b.x), 0.02, (0.135 * z)), vec3<f32>(mix(0.32, 0.72, b.x), 0.03, (0.05 * z)), hoof);
    let vel: vec3<f32> = (vec3<f32>(((-2.6) - (0.9 * a.y)), (0.45 + ((1.1 * a.z) * a.y)), (z * (0.15 + (0.75 * a.z)))) * vec3<f32>(1.0, select(0.72, 1.0, hoof), 1.0));
    o.p = (((from_ + ((vel * age) * 0.55)) + vec3<f32>(0.0, ((((-0.75) * age) * age) * 0.55), 0.0)) + ((ballPoint(b) * 0.10) * age));
    o.p.y = (max(o.p.y, 0.0) + rideGround(vec2<f32>((o.p.x + uF[3].w), o.p.z)));
    o.w = (sq((1.0 - age)) * sstep1(0.0, 0.05, age));
    o.siz = 1.3;
    o.col = vec3<f32>(0.90, 0.94, 1.0);
    o.em = (2.0 * glint(id, 1.5));
  } else if ((v < 0.68)) {
    let x: f32 = wrapX(((a.x * 12.0) - uF[3].w), &edge);
    let s: f32 = ((2.0 * a.y) - 1.0);
    let z: f32 = select(((2.3 * s) * s), ((4.4 * s) * abs(s)), (s < 0.0));
    let rut: f32 = (sstep1(0.022, 0.010, abs((abs(z) - 0.135))) * sstep1((-0.2), (-0.45), x));
    o.p = vec3<f32>(x, ((rideGround(vec2<f32>((x + uF[3].w), z)) - (0.02 * rut)) - ((0.02 * a.z) * a.z)), z);
    let q: vec2<f32> = vec2<f32>((x + uF[3].w), z);
    o.n = normalize((normalize(vec3<f32>((rideGround((q - vec2<f32>(0.03, 0.0))) - rideGround((q + vec2<f32>(0.03, 0.0)))), 0.06, (rideGround((q - vec2<f32>(0.0, 0.03))) - rideGround((q + vec2<f32>(0.0, 0.03)))))) + (0.4 * (b - 0.5))));
    o.surf = 1.0;
    o.col = (SNOWCOL * (1.0 - (0.3 * rut)));
    o.em = (2.4 * glint(id, 0.4));
    o.siz = 1.6;
    o.w = edge;
  } else if ((v < 0.975)) {
    let N: f32 = 40.0;
    let k: f32 = floor((((v - 0.68) / 0.295) * N));
    let r: vec3<f32> = rnd((u32(k) + 900u), 37u);
    let x: f32 = wrapX(((((k + (0.7 * r.x)) * 12.0) / N) - uF[3].w), &edge);
    let z: f32 = select((-(0.80 + (3.2 * pow(r.y, 1.2)))), (1.35 + (0.65 * r.y)), (gmod1(k, 5.0) < 0.5));
    let H: f32 = select(mix(1.0, 2.1, r.z), mix(0.22, 0.42, r.z), (z > 0.0));
    firTree(&o, id, (u32(k) + 300u), vec3<f32>(x, (rideGround(vec2<f32>((x + uF[3].w), z)) - 0.02), z), H, 0.27, 0.60, 1.0);
    o.w *= edge;
  } else {
    let N: f32 = 12.0;
    let k: f32 = floor((((v - 0.975) / 0.025) * N));
    let x: f32 = wrapX((k - uF[3].w), &edge);
    let z: f32 = select(0.72, (-0.55), (gmod1(k, 2.0) < 0.5));
    let y: f32 = rideGround(vec2<f32>((x + uF[3].w), z));
    if ((b.z < 0.45)) {
      o.p = (vec3<f32>(x, (y + (0.30 * b.x)), z) + (onSphere(a.xy) * 0.008));
      o.col = vec3<f32>(0.10, 0.06, 0.05);
      o.surf = 1.0;
      o.n = onSphere(a.xy);
    } else {
      o.p = (vec3<f32>(x, (y + 0.325), z) + (onSphere(a.xy) * 0.026));
      o.col = WARM;
      o.em = 3.4;
      o.n = normalize((o.p - vec3<f32>(x, (y + 0.325), z)));
      o.surf = 1.0;
    }
    o.w = edge;
  }
  return o;
}
fn clouds(id: u32, base: f32, churn: f32) -> Target {
  var o: Target = blank();
  let a: vec3<f32> = rnd(id, 38u);
  let b: vec3<f32> = rnd(id, 39u);
  var edge: f32;
  let x: f32 = wrapX(((a.x * 12.0) - (uF[3].w * 0.5)), &edge);
  let z: f32 = (2.6 - (8.0 * a.y));
  let q: vec3<f32> = vec3<f32>((a.x * 12.0), 0.0, z);
  let k: f32 = (TAU / 12.0);
  let c: vec3<f32> = ((vec3<f32>((1.9 * cos((k * q.x))), (1.9 * sin((k * q.x))), 0.0) * 1.35) + vec3<f32>(0.0, 0.0, (0.85 * z)));
  let h: f32 = fbm((c + vec3<f32>(0.0, 0.0, ((0.05 * uF[0].x) * churn))));
  let puff: f32 = sstep1(0.34, 0.68, h);
  let up: f32 = pow(b.x, 0.6);
  let wisp: f32 = vnoise(((c * 5.0) + vec3<f32>(0.0, 0.0, (0.2 * uF[0].x))));
  o.p = (vec3<f32>(x, (base + ((((0.95 * puff) + 0.10) * up) * (0.72 + (0.55 * wisp)))), z) + ((0.05 + ((0.20 * up) * up)) * (b.zxy - 0.5)));
  o.p.y += (((churn * 0.35) * puff) * sin((((1.3 * x) + (0.8 * z)) + (0.9 * uF[0].x))));
  o.n = normalize(vec3<f32>((b.y - 0.5), (0.6 + up), (b.z - 0.5)));
  o.surf = (0.25 * up);
  o.w = (((0.25 + (0.75 * puff)) * edge) * (1.0 - ((0.55 * up) * up)));
  o.siz = 2.4;
  o.col = vec3<f32>(0.80, 0.87, 1.0);
  return o;
}
fn trail(id: u32, len: f32) -> Target {
  var o: Target = blank();
  let a: vec3<f32> = rnd(id, 45u);
  let b: vec3<f32> = rnd(id, 46u);
  let age: f32 = fract((a.x + (uF[0].x * 0.42)));
  let s: f32 = (age * len);
  o.p = (vec3<f32>(((-0.62) - s), ((0.16 + (0.10 * a.y)) - ((0.32 * age) * age)), 0.0) + (ballPoint(b) * vec3<f32>(0.15, (0.05 + (0.42 * age)), (0.12 + (0.42 * age)))));
  o.p.y += ((0.10 * sin(((2.4 * s) - (3.0 * uF[0].x)))) * age);
  o.p.z += ((0.12 * sin(((1.9 * s) - (2.3 * uF[0].x)))) * age);
  o.p = flyRig(o.p, false);
  o.col = mix(vec3<f32>(1.0, 0.86, 0.60), vec3<f32>(1.0, 0.50, 0.16), vec3<f32>(age));
  o.em = ((0.12 + (9.0 * pow(max(sin((TAU * (b.x + (uF[0].x * (0.8 + b.y))))), 0.0), 10.0))) * (1.0 - age));
  o.w = ((sstep1(0.0, 0.04, age) * sq((1.0 - age))) * step(0.80, b.z));
  o.siz = 0.8;
  return o;
}
fn sky(id: u32, v: f32) -> Target {
  if ((v < 0.30)) {
    return team(id, (v / 0.30));
  }
  if ((v < 0.42)) {
    return trail(id, 3.2);
  }
  return clouds(id, (-1.35), 0.4);
}
fn storm(id: u32, v: f32) -> Target {
  var o: Target = blank();
  let a: vec3<f32> = rnd(id, 47u);
  let b: vec3<f32> = rnd(id, 48u);
  if ((v < 0.60)) {
    let x: Texel = cloudAt(CL_REINDEER, u32((a.x * f32(CL_REINDEER.y))));
    var p: vec3<f32> = x.p;
    var n: vec3<f32> = x.n;
    deerPose(&p, &n, x.ex, (uF[3].z * 0.5), 1.0, 1.35);
    let age: f32 = fract((a.y + (uF[0].x * 0.55)));
    let go: f32 = (max((age - 0.42), 0.0) / 0.58);
    let q: vec3<f32> = ((p * 3.1) + vec3<f32>((1.7 * uF[0].x), 0.0, (0.6 * uF[0].x)));
    let swirl: vec3<f32> = vec3<f32>(sin(((q.y * 1.9) + q.z)), sin(((q.z * 1.7) + q.x)), sin(((q.x * 2.1) + q.y)));
    p += ((n * 0.030) * (vnoise(((p * 9.0) + vec3<f32>((3.0 * uF[0].x), 0.0, 0.0))) - 0.3));
    p += ((((go * go) * vec3<f32>(((-1.35) - (0.8 * b.x)), (0.18 + (0.25 * b.y)), 0.0)) + ((go * swirl) * 0.20)) + ((ballPoint(b) * 0.05) * go));
    o.p = ((p * 1.55) + vec3<f32>((-0.35), 0.50, (-1.45)));
    o.n = n;
    o.surf = (0.85 * (1.0 - sstep1(0.0, 0.25, go)));
    var q20_: f32;
    if ((x.ex > 7.99)) {
      q20_ = 0.0;
    } else {
      q20_ = (sstep1(0.0, 0.10, age) * sq((1.0 - go)));
    }
    o.w = q20_;
    o.col = mix(vec3<f32>(0.78, 0.88, 1.0), vec3<f32>(1.0), vec3<f32>(b.z));
    let eye: bool = (length((x.p - vec3<f32>(0.738, 0.406, (0.062 * sign(x.p.z))))) < 0.018);
    var q21_: f32;
    if (eye) {
      q21_ = 14.0;
    } else {
      q21_ = ((4.0 * glint(id, 1.2)) + (0.10 * uF[20].x));
    }
    o.em = q21_;
    o.siz = 1.3;
    if (isNose(x.ex)) {
      lightNose(&o, 1.0);
      o.em *= 1.6;
    }
  } else if ((v < 0.74)) {
    o = team(id, ((v - 0.60) / 0.14));
    o.siz = 0.9;
  } else if ((v < 0.79)) {
    o = trail(id, 2.6);
  } else {
    o = clouds(id, (-1.45), 1.4);
    let r: f32 = (1.6 + (2.6 * a.x));
    let h: f32 = (TAU * (a.y + ((uF[0].x * 0.16) / r)));
    if ((b.z < 0.45)) {
      o.p = (vec3<f32>((r * cos(h)), ((-1.2) + ((3.2 * pow(a.z, 1.5)) * (r / 4.2))), ((-1.2) + ((r * 0.72) * sin(h)))) + (0.18 * ballPoint(b)));
      o.w = 0.28;
      o.surf = 0.0;
    }
    o.col *= 0.55;
  }
  if ((uF[22].x > 0.0)) {
    let late: f32 = clamp(((uF[22].x * 1.45) - (0.45 * a.x)), 0.0, 1.0);
    let k: f32 = ((late * late) * late);
    let c: vec3<f32> = vec3<f32>(0.0, 0.10, 0.0);
    var d: vec3<f32> = (o.p - c);
    let q22_ = (rot((5.5 * k)) * d.xz);
    d.x = q22_.x;
    d.z = q22_.y;
    o.p = ((c + (d * (1.0 - k))) + ((onSphere(b.xy) * 0.022) * k));
    o.em += ((2.6 * k) * k);
    o.col = mix(o.col, vec3<f32>(1.0, 0.80, 0.50), vec3<f32>(k));
    o.siz *= mix(1.0, 0.30, k);
    o.w *= mix(1.0, 0.012, (k * k));
  }
  return o;
}
const TREE_H: f32 = 2.45;
const TREE_R: f32 = 0.37;
const TREE_Y: f32 = (-1.22);
fn bigTree(id: u32, v: f32) -> Target {
  var o: Target = blank();
  let a: vec3<f32> = rnd(id, 51u);
  let b: vec3<f32> = rnd(id, 52u);
  let root: vec3<f32> = vec3<f32>(0.0, TREE_Y, 0.0);
  var order: f32 = 0.0;
  var out3: vec3<f32>;
  if ((v < 0.52)) {
    firTree(&o, id, 7u, root, TREE_H, TREE_R, 0.17, 1.0);
    order = clamp(((o.p.y - TREE_Y) / TREE_H), 0.0, 1.0);
    o.em = 0.0;
  } else if ((v < 0.665)) {
    let N: f32 = 150.0;
    let pick: f32 = ((v - 0.52) / 0.145);
    var k: f32 = floor((pick * N));
    var boost: f32 = 1.0;
    if ((uF[0].x >= bar(128.0))) {
      let shot: i32 = select(NEARBALLS, 0, (uF[0].x < bar(132.0)));
      boost = 0.3;
      if ((pick < 0.7)) {
        k = f32(NEARBALL[(shot + i32(((pick / 0.7) * f32(NEARBALLS))))]);
      } else {
        k = floor((((pick - 0.7) / 0.3) * N));
      }
      for (var i: i32 = 0; (i < NEARBALLS); i++) {
        if ((NEARBALL[(shot + i)] == i32(k))) {
          boost = (0.3 + ((0.7 * N) / f32(NEARBALLS)));
        }
      }
    }
    let r: vec3<f32> = rnd(u32(k), 53u);
    let h: f32 = (1.0 - pow((1.0 - (((k + 0.5) / N) * 0.97)), 0.58));
    let i: f32 = floor((h * FIR_BRANCHES));
    let R: f32 = (mix(0.032, 0.019, h) * mix(0.8, 1.15, r.x));
    let s: vec3<f32> = onSphere(a.xy);
    let tip: vec3<f32> = branchAt(7u, i, mix(0.80, 0.97, r.y), (0.12 * (r.z - 0.5)), TREE_R, &out3);
    let sway: f32 = (0.05 * sin(((1.1 * uF[0].x) + k)));
    var q: vec3<f32> = (vec3<f32>((sway * R), ((-R) - 0.010), 0.0) + (s * R));
    if ((a.z < 0.03)) {
      q = (vec3<f32>(0.0, ((-0.008) * b.x), 0.0) + (s * 0.004));
    }
    o.p = (root + ((tip + q) * TREE_H));
    o.n = s;
    o.surf = 1.0;
    let c: i32 = (i32(k) % 6);
    let band: f32 = select((sstep1(0.10, 0.04, abs(s.y)) * step(0.5, r.z)), 0.0, (c == 2));
    o.col = mix(k_pal_2[c], vec3<f32>(0.95, 0.90, 0.80), vec3<f32>(band));
    o.em = (0.25 * uF[(16 + ((i32(k) % 16) / 4))][((i32(k) % 16) % 4)]);
    o.siz = (2.2 / boost);
    order = h;
  } else if ((v < 0.735)) {
    let N: f32 = 640.0;
    let k: f32 = floor((((v - 0.665) / 0.07) * N));
    let h: f32 = (1.0 - pow((1.0 - (((k + 0.5) / N) * 0.975)), 0.62));
    let r: vec3<f32> = rnd(u32(k), 54u);
    let R: f32 = (((TREE_R * pow((1.0 - h), 0.82)) * 0.90) + 0.012);
    let w: f32 = (((TAU * 12.0) * h) + (0.4 * r.x));
    let c: vec3<f32> = vec3<f32>((R * cos(w)), (((0.075 + (0.905 * h)) - (0.10 * R)) - (0.012 * sin((((TAU * 12.0) * h) * 9.0)))), (R * sin(w)));
    let s: vec3<f32> = onSphere(a.xy);
    o.p = (root + ((c + (s * 0.0042)) * TREE_H));
    o.n = s;
    o.col = k_pal_3[(i32(k) % 5)];
    let on_: f32 = ease((((uF[22].z * 1.15) - h) / 0.08));
    o.em = ((9.0 * on_) * ((0.42 + (0.35 * sq(sin(((0.7 * uF[0].x) + (TAU * r.y)))))) + (1.1 * uF[(16 + (i32((r.z * 16.0)) / 4))][(i32((r.z * 16.0)) % 4)])));
    o.siz = 0.9;
    order = h;
  } else if ((v < 0.775)) {
    let h: f32 = (1.0 - pow((1.0 - (a.x * 0.96)), 0.6));
    let R: f32 = (((TREE_R * pow((1.0 - h), 0.82)) * 0.97) + 0.012);
    let w: f32 = ((((-TAU) * 5.5) * h) + 1.0);
    o.p = (root + (vec3<f32>((R * cos(w)), ((((0.075 + (0.905 * h)) - (0.10 * R)) + (0.020 * (a.y - 0.5))) + (0.006 * sin((60.0 * h)))), (R * sin(w))) * TREE_H));
    o.n = normalize(vec3<f32>(cos(w), (0.5 * sin((80.0 * h))), sin(w)));
    o.surf = 1.0;
    o.col = GOLDCOL;
    o.em = (3.0 * glint(id, 0.8));
    o.siz = 0.8;
    order = h;
  } else if ((v < 0.80)) {
    let k: f32 = floor((a.x * 10.0));
    let h0: f32 = ((k * TAU) / 10.0);
    let h1: f32 = (h0 + (TAU / 10.0));
    let r0: f32 = select(0.42, 1.0, (gmod1(k, 2.0) < 0.5));
    let r1: f32 = select(1.0, 0.42, (gmod1(k, 2.0) < 0.5));
    var u: vec2<f32> = b.xy;
    if (((u.x + u.y) > 1.0)) {
      u = (1.0 - u);
    }
    let zs: f32 = select(1.0, (-1.0), (b.z < 0.5));
    let A: vec3<f32> = vec3<f32>((sin(h0) * r0), (cos(h0) * r0), 0.0);
    let B: vec3<f32> = vec3<f32>((sin(h1) * r1), (cos(h1) * r1), 0.0);
    let C: vec3<f32> = vec3<f32>(0.0, 0.0, (0.30 * zs));
    var p: vec3<f32> = ((C + ((A - C) * u.x)) + ((B - C) * u.y));
    var n: vec3<f32> = (normalize(cross((A - C), (B - C))) * zs);
    let w: f32 = (0.55 * sin((0.45 * uF[0].x)));
    let q23_ = (rot(w) * p.xz);
    p.x = q23_.x;
    p.z = q23_.y;
    let q24_ = (rot(w) * n.xz);
    n.x = q24_.x;
    n.z = q24_.y;
    o.p = ((root + vec3<f32>(0.0, (TREE_H * 1.045), 0.0)) + ((p * 0.145) * mix(0.35, 1.0, ease(uF[22].w))));
    o.n = n;
    o.surf = 0.0;
    o.col = vec3<f32>(1.0, 0.72, 0.32);
    o.em = (0.12 + ((2.8 * uF[22].w) * (1.0 + (0.5 * uF[20].y))));
    o.siz = 0.6;
    order = 0.97;
  } else if ((v < 0.88)) {
    let N: f32 = 17.0;
    let k: f32 = floor((((v - 0.80) / 0.08) * N));
    let r: vec3<f32> = rnd(u32(k), 55u);
    let q: vec3<f32> = rnd(u32(k), 56u);
    let h: f32 = (k * 2.399963);
    let R: f32 = (0.86 + (0.42 * r.x));
    let size: vec3<f32> = (vec3<f32>(0.085, 0.06, 0.085) * mix(vec3<f32>(0.75), vec3<f32>(1.5), q));
    let f: i32 = i32((a.x * 5.0));
    var p: vec3<f32> = vec3<f32>(((2.0 * b.x) - 1.0), ((2.0 * b.y) - 1.0), 1.0);
    var n: vec3<f32> = vec3<f32>(0.0, 0.0, 1.0);
    let rib: f32 = min(abs(p.x), select(1.0, abs(p.y), (f == 0)));
    if ((f == 0)) {
      p = p.xzy;
      n = n.xzy;
    } else {
      let q25_ = (rot(((f32(f) * TAU) / 4.0)) * p.xz);
      p.x = q25_.x;
      p.z = q25_.y;
      let q26_ = (rot(((f32(f) * TAU) / 4.0)) * n.xz);
      n.x = q26_.x;
      n.z = q26_.y;
    }
    let bow: bool = (a.z < 0.12);
    let t: f32 = (TAU * b.x);
    if (bow) {
      p = vec3<f32>(((0.55 * sin(t)) * cos(((t * 0.5) + 0.8))), 0.0, ((0.55 * sin((2.0 * t))) * 0.6));
      n = vec3<f32>(0.0, 1.0, 0.0);
    }
    var l: vec3<f32> = (p * size);
    l.y += (size.y + select(0.0, (size.y + (0.03 * abs(sin(t)))), bow));
    let yaw: f32 = (TAU * q.y);
    let q27_ = (rot(yaw) * l.xz);
    l.x = q27_.x;
    l.z = q27_.y;
    let q28_ = (rot(yaw) * n.xz);
    n.x = q28_.x;
    n.z = q28_.y;
    let pop: f32 = ease(((uF[0].x - bar((116.0 + (0.22 * k)))) / 0.5));
    o.p = ((vec3<f32>((R * cos(h)), (TREE_Y + 0.01), (R * sin(h))) + (l * pop)) + vec3<f32>(0.0, (0.25 * sin((3.14159 * pop))), 0.0));
    o.n = n;
    o.surf = 1.0;
    let c: i32 = i32((q.z * 5.0));
    o.col = select(k_pal_4[c], select(GOLDCOL, vec3<f32>(0.7, 0.03, 0.03), (c == 4)), ((rib < 0.13) || bow));
    o.w = step(0.01, pop);
    o.siz = 0.8;
  } else if ((v < 0.92)) {
    let N: f32 = 30.0;
    let k: f32 = floor((((v - 0.88) / 0.04) * N));
    let h: f32 = ((TAU * (k + (0.6 * fract((k * 0.618))))) / N);
    let r: f32 = (3.0 + (1.9 * fract((k * 0.755))));
    firTree(&o, id, (u32(k) + 400u), vec3<f32>((r * cos(h)), (TREE_Y + 0.06), (r * sin(h))), (1.1 + (1.0 * fract((k * 0.417)))), 0.27, 0.5, (((uF[0].x - bar(112.0)) / 4.0) - 0.2));
    o.siz = 2.6;
  } else if ((v < 0.975)) {
    let r: f32 = (2.35 * sqrt(a.x));
    let h: f32 = (TAU * a.y);
    let x: vec2<f32> = (vec2<f32>(cos(h), sin(h)) * r);
    o.p = vec3<f32>(x.x, (((TREE_Y + (0.045 * (vnoise(vec3<f32>((x * 1.7), 1.0)) - 0.3))) + (0.05 * exp((((-r) * r) * 6.0)))) + (0.10 * sstep1(1.4, 2.4, r))), x.y);
    o.n = normalize((vec3<f32>(0.0, 1.0, 0.0) + (0.45 * (b - 0.5))));
    o.surf = 1.0;
    o.col = SNOWCOL;
    o.em = (2.2 * glint(id, 0.3));
    o.siz = 1.5;
    o.w = (sstep1(2.35, 1.7, r) * ease((((uF[0].x - bar(112.0)) - (0.8 * r)) / 1.2)));
  } else {
    let age: f32 = fract((a.x + (uF[0].x * 0.13)));
    let h: f32 = (TAU * (a.y + (2.2 * age)));
    let R: f32 = ((TREE_H * ((TREE_R * (1.0 - age)) + 0.10)) * (0.95 + ((0.9 * a.z) * a.z)));
    o.p = (root + vec3<f32>((R * cos(h)), ((TREE_H * 1.05) * age), (R * sin(h))));
    o.col = GOLDCOL;
    o.em = (4.0 * pow(max(sin((TAU * (b.x + (uF[0].x * (0.5 + b.y))))), 0.0), 6.0));
    o.w = ((sin((3.14159 * age)) * step(0.90, b.z)) * ease(((uF[0].x - bar(119.5)) / 3.0)));
    o.siz = 0.8;
  }
  if ((order > 0.0)) {
    let d: f32 = (max((order - (uF[22].y * 1.12)), 0.0) / 1.12);
    if ((d > 0.0)) {
      let k: f32 = sstep1(0.0, 0.10, d);
      let front: f32 = min((uF[22].y * 1.12), 1.0);
      let s: f32 = (b.x * b.x);
      let arm: f32 = (floor((a.x * 3.0)) / 3.0);
      let turn: f32 = ((TAU * (arm + (1.5 * s))) - (4.0 * uF[0].x));
      let R: f32 = ((TREE_H * ((TREE_R * pow((1.0 - front), 0.82)) + 0.05)) * (1.0 - (0.85 * s)));
      o.p = mix(o.p, ((root + vec3<f32>((R * cos(turn)), (TREE_H * ((front + 0.02) + ((0.55 * s) * (1.05 - front)))), (R * sin(turn)))) + ((0.13 * ballPoint(a.zxy)) * (0.35 + s))), vec3<f32>(k));
      o.surf *= (1.0 - k);
      o.col = mix(o.col, GOLDCOL, vec3<f32>(k));
      o.em = mix(o.em, 1.6, k);
      o.w *= mix(1.0, ((0.5 * (1.0 - s)) * step(0.955, b.y)), k);
    } else {
      o.em += ((1.6 * exp((-sq((((uF[22].y * 1.12) - order) / 0.03))))) * step(uF[22].y, 0.999));
    }
  }
  return o;
}
fn fireworks(id: u32, v: f32) -> Target {
  var o: Target = blank();
  let a: vec3<f32> = rnd(id, 57u);
  let b: vec3<f32> = rnd(id, 58u);
  o.w = 0.0;
  o.p = vec3<f32>(0.0, 1.5, (-2.0));
  let guest: bool = (v > 0.80);
  let group: u32 = select(u32((v * 6.2499)), u32(((v - 0.80) * 19.99)), guest);
  for (var k: u32 = group; (k < select(u32(FIREWORKS), (group + 1u), guest)); k += 5u) {
    let t: f32 = select((uF[0].x - (FIRE[k].x * BAR)), uF[(12u + group)].w, guest);
    if (((t < select((-1.0), 0.0, guest)) || (t > 3.4))) {
      continue;
    }
    let c: vec3<f32> = select(FIRE[k].yzw, uF[(12u + group)].xyz, guest);
    let kind: i32 = select(i32(FIRE2[k].x), i32((fract(dot(c, vec3<f32>(37.7, 91.3, 0.0))) * 4.0)), guest);
    let size: f32 = select(FIRE2[k].y, 1.0, guest);
    if ((t < 0.0)) {
      let age: f32 = (b.x * 0.35);
      let s: f32 = ((t + 1.0) - age);
      let e: f32 = (1.0 - sq((1.0 - clamp(s, 0.0, 1.0))));
      o.p = (mix(vec3<f32>((c.x * 0.8), 0.1, c.z), c, vec3<f32>(e)) + ((ballPoint(a) * 0.012) * (1.0 + (4.0 * age))));
      o.w = select(0.0, (1.0 - (age / 0.35)), ((s > 0.0) && (a.x < 0.10)));
      o.col = vec3<f32>(1.0, 0.70, 0.35);
      o.em = 4.0;
      o.siz = 0.6;
      continue;
    }
    let N: f32 = 230.0;
    let i: f32 = floor((a.x * N));
    let lag: f32 = ((b.x * b.x) * select(0.28, 0.55, (kind == 0)));
    let r: vec3<f32> = rnd((u32(i) + (k * 311u)), 59u);
    var d: vec3<f32> = (onSphere(r.xy) * mix(0.82, 1.0, r.z));
    if ((kind == 3)) {
      let arm: f32 = ((floor((r.x * 6.0)) * TAU) / 6.0);
      let s: f32 = (0.15 + (0.85 * r.y));
      let br: f32 = select(select((-1.0), 1.0, (r.z < 0.72)), 0.0, (r.z < 0.45));
      let at: f32 = select(((floor((r.y * 3.0)) + 1.0) / 3.6), s, (br == 0.0));
      let l: f32 = select(((0.34 * fract((r.y * 3.0))) * (1.15 - at)), 0.0, (br == 0.0));
      d = vec3<f32>((rot(arm) * vec2<f32>((at + (0.5 * l)), ((br * 0.866) * l))), 0.0);
    }
    let s: f32 = max((t - lag), 0.0);
    let reach: f32 = (((size * 0.80) * (1.0 - exp(((-2.6) * s)))) / 1.0);
    o.p = (((c + (d * reach)) + vec3<f32>(0.0, (((-select(0.07, 0.13, (kind == 0))) * s) * s), 0.0)) + (ballPoint(b.yzx) * (0.006 + (0.012 * lag))));
    let life: f32 = select(2.5, 3.2, (kind == 0));
    o.col = mix(vec3<f32>(1.0, 0.92, 0.80), k_pal_5[kind], vec3<f32>(sstep1(0.0, 0.35, t)));
    o.em = ((((12.0 * exp(((-3.5) * t))) + 4.6) * (1.0 - ((0.6 * lag) / 0.55))) * select(1.0, (0.45 + (1.1 * step(0.55, fract(((r.z * 17.0) + (uF[0].x * (6.0 + (5.0 * r.x)))))))), (t > 1.1)));
    o.w = (sstep1(life, (life * 0.45), t) * (1.0 - lag));
    o.siz = select(0.8, 1.3, guest);
    break;
  }
  return o;
}
fn finale(id: u32, v: f32) -> Target {
  if ((v < 0.60)) {
    return village(id, (v / 0.60), 1.0);
  }
  if ((v > 0.80)) {
    return fireworks(id, ((v - 0.80) / 0.20001));
  }
  var o: Target = blank();
  let a: vec3<f32> = rnd(id, 61u);
  let b: vec3<f32> = rnd(id, 62u);
  var p: vec3<f32>;
  var n: vec3<f32> = normalize(vec3<f32>((a.xy - 0.5), 1.0));
  var ex: f32;
  let x: Texel = cloudAt(CL_TEXT, u32((a.x * f32(CL_TEXT.y))));
  if (((uF[26].x > 0.5) && (x.p.y > (-0.40)))) {
    let i: u32 = u32((b.y * uF[26].x));
    let q: vec4<f32> = textureLoad(sWish, vec2<i32>(i32((i % 512u)), i32((i / 512u))), 0);
    p = vec3<f32>(q.xy, (0.05 * (b.x - 0.5)));
    ex = q.z;
  } else {
    p = x.p;
    n = x.n;
    ex = x.ex;
    if (((uF[4].z > 0.5) && (p.y > (-0.40)))) {
      let q29_ = p.xy + select(vec2<f32>((-0.90), 0.0), vec2<f32>(0.98, 0.80), (p.x < (-0.275)));
      p.x = q29_.x;
      p.y = q29_.y;
    }
  }
  let d: f32 = (ex - uF[23].x);
  p += ((b - 0.5) * select(0.0016, 0.006, (uF[26].x > 0.5)));
  p.z += (0.05 * sin(((1.7 * p.x) + (0.8 * uF[0].x))));
  p.y += (0.020 * sin(((1.1 * p.x) - (0.6 * uF[0].x))));
  o.p = ((p * 0.92) + vec3<f32>(0.0, 1.62, (-0.55)));
  o.n = n;
  o.surf = 0.6;
  o.col = mix(vec3<f32>(1.0, 0.70, 0.32), vec3<f32>(1.0, 0.90, 0.70), vec3<f32>(a.z));
  let sheen: f32 = pow((0.5 + (0.5 * cos((TAU * ((0.35 * p.x) - (0.16 * uF[0].x)))))), 24.0);
  o.em = ((((0.16 + (0.55 * sheen)) + (2.4 * glint(id, 1.0))) + (0.20 * uF[20].y)) + (7.0 * exp((-sq((d / 0.012))))));
  o.w = sstep1(0.004, (-0.004), d);
  o.siz = 0.8;
  if (((d > 0.0) && (d < 0.10))) {
    let s: f32 = (d / 0.10);
    o.p.x -= (d * 3.6);
    o.p += (((ballPoint(b) * 0.22) + vec3<f32>(0.0, ((-0.25) * s), 0.10)) * s);
    o.w = (sq((1.0 - s)) * step(0.55, a.y));
    o.em = 5.0;
  }
  if ((uF[23].y > 0.0)) {
    let s: f32 = clamp(((uF[23].y * 1.7) - (0.7 * b.y)), 0.0, 1.0);
    o.p += vec3<f32>((0.30 * (sin(((2.0 * s) + (TAU * a.y))) - sin((TAU * a.y)))), ((((-1.5) * s) * s) * (0.6 + (0.7 * a.z))), ((0.35 * s) * cos(((3.0 * s) + (TAU * b.z)))));
    o.col = mix(o.col, vec3<f32>(0.85, 0.92, 1.0), vec3<f32>(sstep1(0.0, 0.5, s)));
    o.em *= sq((1.0 - s));
    o.surf *= (1.0 - s);
    o.w *= (1.0 - sstep1(0.55, 1.0, s));
  }
  return o;
}
fn sceneTarget(scene: u32, id: u32, v: f32) -> Target {
  if ((scene == 0u)) {
    return crystal(id, v);
  }
  if ((scene == 1u)) {
    return forest(id, v);
  }
  if ((scene == 2u)) {
    return village(id, v, uF[23].z);
  }
  if ((scene == 3u)) {
    return carousel(id, v);
  }
  if ((scene == 4u)) {
    return ride(id, v);
  }
  if ((scene == 5u)) {
    return sky(id, v);
  }
  if ((scene == 6u)) {
    return storm(id, v);
  }
  if ((scene == 7u)) {
    return bigTree(id, v);
  }
  return finale(id, v);
}
const STARS: f32 = 0.004;
const FLAKES: f32 = 0.022;
fn remain(x_in: f32) -> f32 {
  var x = x_in;
  x = clamp(x, 0.0, 1.0);
  return (1.0 - ((x * x) * (3.0 - (2.0 * x))));
}
fn simulate(id: u32) {
  let have: bool = (!fresh);
  let last: u32 = 0u;
  let snap: bool = ((!have) || (uF[1].w > 0.5));
  let dt: f32 = select(uF[0].y, 0.0, (last == 1u));
  var p: vec3<f32> = select(vec3<f32>(0.0), i_P, have);
  var v: vec3<f32> = select(vec3<f32>(0.0), i_Vel, have);
  var prev: vec3<f32> = p;
  var loose: f32 = select(0.0, i_Life, have);
  var col: vec4<f32> = select(vec4<f32>(0.0), i_Col, have);
  var nrm: vec4<f32> = select(vec4<f32>(0.0), i_Nrm, have);
  var w: f32 = select(0.0, i_Weight, have);
  var siz: f32 = select(1.0, i_Siz, have);
  if ((grBad(p) || grBad(v))) {
    prev = vec3<f32>(0.0);
    p = prev;
    v = vec3<f32>(0.0);
    w = 0.0;
    loose = 0.0;
  }
  let h: vec3<f32> = rnd(id, 1u);
  if ((h.x < STARS)) {
    let k: u32 = (u32(((h.x / STARS) * f32(STARCOUNT))) % STARCOUNT);
    var s: vec4<f32> = textureLoad(sStars, vec2<i32>(i32(k), 0), 0);
    let c: vec4<f32> = textureLoad(sStars, vec2<i32>(i32(k), 1), 0);
    let q30_ = vec3<f32>(dot(uF[27].xyz, s.xyz), dot(uF[28].xyz, s.xyz), dot(uF[29].xyz, s.xyz));
    s.x = q30_.x;
    s.y = q30_.y;
    s.z = q30_.z;
    let r: vec3<f32> = rnd(id, 2u);
    p = ((uF[6].xyz + (s.xyz * 40.0)) + ((onSphere(r.xy) * 0.030) * sqrt(s.w)));
    let behind: f32 = sstep1(cos((uF[25].w * 1.05)), cos((uF[25].w * 1.35)), dot(s.xyz, uF[25].xyz));
    let tw: f32 = (0.75 + (0.25 * sin(((uF[0].x * (2.0 + (5.0 * c.a))) + (TAU * fract((f32(k) * 0.618)))))));
    o_P = p;
    o_PrevP = p;
    o_Vel = vec3<f32>(0.0);
    o_Life = 0.0;
    o_Weight = ((uF[4].w * behind) * sstep1(0.0, 0.12, s.y));
    o_Col = vec4<f32>(c.rgb, ((70.0 * s.w) * tw));
    o_Nrm = vec4<f32>(0.0, 1.0, 0.0, 0.0);
    o_Siz = 1.0;
    return;
  }
  let ray: vec3<f32> = normalize((p - uF[6].xyz));
  if ((h.x < FLAKES)) {
    let r: vec3<f32> = rnd(id, 3u);
    let q: vec3<f32> = rnd(id, 4u);
    let L: vec3<f32> = vec3<f32>(uF[5].w, (uF[5].w * 0.7), uF[5].w);
    let rate: f32 = ((2.0 + floor((3.0 * q.x))) / 3.0);
    let c: vec3<f32> = (uF[6].xyz + ((uF[7].xyz * uF[5].w) * 0.42));
    var x: vec3<f32> = (((r * L) + (uF[5].xyz * rate)) + (0.05 * sin(((vec3<f32>(whole((1.3 * (0.6 + q.y))), whole((0.9 * (0.6 + q.y))), whole((1.1 * (0.6 + q.y)))) * uF[0].x) + (TAU * q)))));
    x = ((c + gmod3(((x - c) + (0.5 * L)), L)) - (0.5 * L));
    var off: vec3<f32> = select(nrm.xyz, vec3<f32>(0.0), snap);
    var vel: vec3<f32> = select(v, vec3<f32>(0.0), snap);
    if ((uF[11].w > 0.0)) {
      let d: vec3<f32> = ((x + off) - uF[10].xyz);
      let e: vec3<f32> = (d - (uF[7].xyz * dot(d, uF[7].xyz)));
      vel += ((((((uF[11].xyz * 1.4) + ((normalize((e + 1e-4)) * 2.0) * uF[10].w)) * exp(((-dot(e, e)) / sq((uF[10].w * 1.3))))) * uF[11].w) * dt) * 7.0);
    }
    for (var i: i32 = 0; (i < 4); i++) {
      let k: vec4<f32> = uF[(12 + i)];
      let d: vec3<f32> = (((x + off) - k.xyz) / uF[31][i]);
      let R: f32 = length(d);
      if (((k.w >= 0.0) && (k.w < 1.2))) {
        vel += (((((((d / max(R, 0.05)) * exp((-sq(((R - (2.6 * k.w)) / 0.25))))) * dt) * 26.0) * (1.2 - k.w)) * uF[30][i]) * uF[31][i]);
      }
    }
    if ((uF[24].w > 0.01)) {
      let d: vec3<f32> = ((x + off) - uF[10].xyz);
      let R: f32 = (length(d) / uF[10].w);
      vel += ((((((((cross(uF[7].xyz, d) * 1.2) - d) / max(length(d), 0.02)) * uF[10].w) * exp((-sq((R / 4.5))))) * uF[24].w) * dt) * 16.0);
    }
    vel += (((uF[24].xyz * dt) * 1.5) + (((((rnd(id, 6u) - vec3<f32>(0.5, 0.25, 0.5)) * uF[26].y) * uF[5].w) * dt) * 5.0));
    vel *= exp(((-1.6) * dt));
    off += (vel * dt);
    off *= exp(((-0.5) * dt));
    let at: vec3<f32> = (x + off);
    let half3: vec3<f32> = (0.5 * L);
    let e: vec3<f32> = ((half3 - abs((x - c))) / (0.14 * L));
    o_P = at;
    o_PrevP = select(p, at, ((snap || (!have)) || (distance(at, p) > 0.6)));
    o_Vel = vel;
    o_Life = 0.0;
    o_Weight = ((sstep1(uF[4].x, (uF[4].x - 0.06), q.z) * clamp(min(e.x, min(e.y, e.z)), 0.0, 1.0)) * sstep1(0.12, 0.45, dot((at - uF[6].xyz), uF[7].xyz)));
    let big: f32 = pow(rnd(id, 5u).x, 5.0);
    o_Col = vec4<f32>(vec3<f32>(0.88, 0.93, 1.0), 0.0);
    o_Nrm = vec4<f32>(off, 0.0);
    o_Siz = (uF[4].y * (0.10 + (1.5 * big)));
    return;
  }
  let share: f32 = ((h.x - FLAKES) / (1.0 - FLAKES));
  let began: f32 = (uF[1].x + (uF[1].y * pow(h.y, 1.4)));
  let x1: f32 = (((uF[0].x - began) + select(0.0, 300.0, ((uF[0].x - uF[1].x) < (-150.0)))) / max(uF[1].z, 1e-3));
  let x0: f32 = (x1 - (dt / max(uF[1].z, 1e-3)));
  let scene: u32 = select(u32((uF[0].z + 0.5)), u32((uF[0].w + 0.5)), (x1 > 0.0));
  let g: Target = sceneTarget(scene, id, share);
  let gc: vec4<f32> = vec4<f32>(g.col, g.em);
  let gn: vec4<f32> = vec4<f32>(normalize((g.n + 1e-6)), g.surf);
  let flying: bool = ((x1 > 0.0) && (x1 < 1.0));
  var touch: f32 = 0.0;
  if (snap) {
    prev = g.p;
    p = prev;
    v = vec3<f32>(0.0);
    loose = 0.0;
    col = gc;
    nrm = gn;
    w = g.w;
    siz = g.siz;
  } else {
    var kick: vec3<f32> = vec3<f32>(0.0);
    if ((uF[11].w > 0.0)) {
      let d: vec3<f32> = (p - uF[10].xyz);
      let e: vec3<f32> = (d - (uF[7].xyz * dot(d, uF[7].xyz)));
      let k: f32 = ((exp(((-dot(e, e)) / sq(uF[10].w))) * exp((-sq((dot(d, uF[7].xyz) / 1.6))))) * uF[11].w);
      kick += (((((uF[11].xyz * 0.8) + (cross(uF[7].xyz, e) * 3.0)) + (((normalize((e + 1e-4)) * 1.2) + vec3<f32>(0.0, 0.8, 0.0)) * uF[10].w)) * k) * 5.0);
      touch = max(touch, (k * step(0.35, h.z)));
    }
    for (var i: i32 = 0; (i < 4); i++) {
      let k: vec4<f32> = uF[(12 + i)];
      let d: vec3<f32> = ((p - k.xyz) / uF[31][i]);
      let R: f32 = length(d);
      if (((k.w >= 0.0) && (k.w < 0.9))) {
        let f: f32 = ((exp((-sq(((R - (2.4 * k.w)) / 0.16)))) * (1.0 - (k.w / 0.9))) * min(uF[30][i], 1.8));
        kick += (((((d / max(R, 0.03)) + (0.7 * (rnd(id, 6u) - 0.5))) * f) * 11.0) * uF[31][i]);
        touch = max(touch, (f * step(0.45, h.z)));
      }
    }
    if ((uF[24].w > 0.01)) {
      let d: vec3<f32> = (p - uF[10].xyz);
      let R: f32 = (length(d) / uF[10].w);
      let k: f32 = (exp((-sq((R / 2.4)))) * uF[24].w);
      kick += ((((((cross(uF[7].xyz, d) * 1.1) - (d * select((-0.6), 1.0, (R > 0.45)))) / max(length(d), 0.01)) * uF[10].w) * k) * 26.0);
      touch = max(touch, (k * step(0.50, h.z)));
    }
    if ((uF[26].y > 0.0)) {
      kick += ((((vec3<f32>((-p.z), 0.0, p.x) * 1.6) + ((rnd(id, 6u) - vec3<f32>(0.5, 0.15, 0.5)) * 3.4)) * uF[26].y) * 2.1);
      touch = max(touch, (uF[26].y * step(0.12, h.z)));
    }
    if ((touch > 0.12)) {
      loose = max(loose, min((touch * 1.6), 1.0));
    }
    let still: f32 = max(loose, 0.0);
    let next: f32 = max((still - (dt / 2.4)), 0.0);
    let fly: f32 = select(0.0, ((4.0 * x1) * (1.0 - x1)), flying);
    if ((flying || (still > 0.0))) {
      let u: vec3<f32> = grFlow(p, uF[2].y, 2u, 0.55, S.phase, SEED, 1.0, vec3<f32>(0.0));
      let want: vec3<f32> = ((((u * ((uF[2].x * fly) + (0.35 * still))) + vec3<f32>(0.0, (uF[2].z * fly), 0.0)) + ((vec3<f32>((-p.z), 0.0, p.x) * uF[2].w) * fly)) + (uF[24].xyz * still));
      v += (((want - v) * (1.0 - exp(((-select(1.8, 3.5, flying)) * dt)))) + (kick * dt));
      v *= min(1.0, (9.0 / max(length(v), 1e-4)));
      p += (v * dt);
    }
    var q31_: f32;
    if (flying) {
      q31_ = (1.0 - (remain(x1) / max(remain(max(x0, 0.0)), 1e-5)));
    } else {
      q31_ = 1.0;
    }
    let a: f32 = q31_;
    let b: f32 = select(1.0, (1.0 - pow((next / still), 2.6)), (still > 0.0));
    let k: f32 = min(a, b);
    p = mix(p, g.p, vec3<f32>(k));
    if ((k >= 1.0)) {
      v = select(vec3<f32>(0.0), (((g.p - prev) / dt) * 0.5), ((dt > 0.0) && (distance(g.p, prev) < 0.5)));
    }
    var q32_: f32;
    if (flying) {
      q32_ = (1.0 - (remain(x1) / max(remain(max(x0, 0.0)), 1e-5)));
    } else {
      q32_ = 1.0;
    }
    let c: f32 = q32_;
    col = mix(col, gc, vec4<f32>(c));
    nrm = mix(nrm, gn, vec4<f32>(c));
    w = mix(w, g.w, c);
    siz = mix(siz, g.siz, c);
    if (((still > 0.0) && (!flying))) {
      col = mix(gc, vec4<f32>(1.0, 0.70, 0.34, 0.0), vec4<f32>(((0.75 * next) * (1.0 - uF[26].z))));
      nrm.w = (g.surf * (1.0 - next));
      col.a = ((g.em * (1.0 - next)) + (((1.8 * next) * next) * (1.0 - uF[26].z)));
    }
    loose = next;
    if ((distance(p, prev) > 0.6)) {
      prev = p;
    }
  }
  if (grBad(p)) {
    prev = vec3<f32>(0.0);
    p = prev;
    w = 0.0;
  }
  o_P = p;
  o_PrevP = prev;
  o_Vel = v;
  o_Life = loose;
  o_Weight = clamp(w, 0.0, 1.0);
  o_Col = clamp(col, vec4<f32>(0.0), vec4<f32>(2.0, 2.0, 2.0, 2000.0));
  o_Nrm = nrm;
  o_Siz = clamp(siz, 0.0, 60.0);
}
