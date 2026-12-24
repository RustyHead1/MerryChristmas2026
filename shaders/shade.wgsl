// 由 build/shaders.py 从 shaders/particle.vert 生成，不要直接修改
// uniforms: uHalf uCenter uCamPos uCamFwd uAmbient uLight0 uLight1 uLight2 uColor0 uColor1 uColor2 uAlbedo uSurface uLens uMotion uPrevX uPrevY uPrevW uRes uKeep uFilm uGrain uCamRight uCamUp
struct Uniforms { uHalf: vec4<f32>, uCenter: vec4<f32>, uCamPos: vec4<f32>, uCamFwd: vec4<f32>, uAmbient: vec4<f32>, uLight0: vec4<f32>, uLight1: vec4<f32>, uLight2: vec4<f32>, uColor0: vec4<f32>, uColor1: vec4<f32>, uColor2: vec4<f32>, uAlbedo: vec4<f32>, uSurface: vec4<f32>, uLens: vec4<f32>, uMotion: vec4<f32>, uPrevX: vec4<f32>, uPrevY: vec4<f32>, uPrevW: vec4<f32>, uRes: vec4<f32>, uKeep: vec4<f32>, uFilm: vec4<f32>, uGrain: vec4<f32>, uCamRight: vec4<f32>, uCamUp: vec4<f32> }
struct Draw { count: u32, pad0: u32, pad1: u32, pad2: u32 }
@group(0) @binding(0) var<uniform> U: Uniforms;
@group(0) @binding(1) var<uniform> D: Draw;
@group(0) @binding(2) var<storage, read> stA: array<vec4<u32>>;
@group(0) @binding(3) var<storage, read> stB: array<vec4<u32>>;
@group(0) @binding(4) var<storage, read> stC: array<vec4<u32>>;
@group(0) @binding(5) var<storage, read_write> sprites: array<vec4<u32>>;     // 每个精灵两个 vec4，读法见 draw.wgsl
@group(0) @binding(6) var<storage, read_write> total: atomic<u32>;
@group(0) @binding(7) var sLight: texture_3d<f32>;
@group(0) @binding(8) var sTau: texture_3d<f32>;
@group(0) @binding(9) var sGlow: texture_3d<f32>;
@group(0) @binding(10) var samp: sampler;

var<private> vid: i32;
var<private> i_P: vec3<f32>; var<private> i_PrevP: vec3<f32>; var<private> i_Weight: f32; var<private> i_Siz: f32;
var<private> i_Col: vec4<f32>; var<private> i_Nrm: vec4<f32>;
var<workgroup> found: atomic<u32>;
var<workgroup> base: u32;

fn exponent(x: f32) -> u32 { return select(0u, u32(clamp(round(log2(x)) + 32.0, 1.0, 63.0)), x > 0.0); }

// 逐粒子算好光照和形状，看得见的紧凑地排进 sprites。先在组内编号，每组只碰一次总计数
@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) g: vec3<u32>, @builtin(num_workgroups) w: vec3<u32>, @builtin(local_invocation_index) li: u32) {
  let id = g.x + g.y * w.x * 64u;
  if (id < D.count) {
    let a = stA[id]; let ws = unpack2x16float(a.w);
    i_Weight = ws.x; i_Siz = ws.y;
    if (i_Weight > 0.002) {
      let b = stB[id]; let c = stC[id];
      vid = i32(id);
      i_P = bitcast<vec3<f32>>(a.xyz);
      i_PrevP = i_P - vec3(unpack2x16float(b.x), unpack2x16float(b.y).x);
      i_Col = vec4(unpack2x16float(c.x), unpack2x16float(c.y)); i_Nrm = vec4(unpack2x16float(c.z), unpack2x16float(c.w));
      sprite();
    }
  }
  let show = o_pos.x < 1.9 && o_pos.w > 0.0 && (o_color.r + o_color.g + o_color.b + o_depth.x) > 0.0;
  var slot = 0u;
  if (show) { slot = atomicAdd(&found, 1u); }
  workgroupBarrier();
  if (li == 0u) { base = atomicAdd(&total, atomicLoad(&found)); }
  let start = workgroupUniformLoad(&base);
  if (!show) { return; }
  let k = 2u * (start + slot);
  let at = (o_pos.xy * vec2(0.5, 0.5) + 0.5) * U.uRes.xy;
  sprites[k] = vec4(bitcast<u32>(at.x), bitcast<u32>(at.y), pack2x16float(min(o_color.rg, vec2(60000.0))), pack2x16float(min(vec2(o_color.b, o_depth.x), vec2(60000.0))));
  let q = select(0u, exponent(o_quant.x) | (exponent(o_quant.y) << 6u) | (exponent(o_quant.z) << 12u) | (exponent(o_depth.y) << 18u) | (exponent(o_depth.w) << 24u), o_quant.x > 0.0);
  sprites[k + 1u] = vec4(pack2x16float(vec2(o_depth.z, o_edge.x)), pack2x16float(vec2(o_shape.z, atan2(o_shape.y, o_shape.x))), pack2x16float(vec2(o_core.x, o_shape.w)), q);
}

fn sstep1(a: f32, b: f32, x: f32) -> f32 { let t = clamp((x - a) / (b - a), f32(0.0), f32(1.0)); return t * t * (3.0 - 2.0 * t); }
fn nonfinite3(x: vec3<f32>) -> vec3<bool> { return (bitcast<vec3<u32>>(x) & vec3<u32>(0x7f800000u)) == vec3<u32>(0x7f800000u); }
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
fn grExit(p: vec3<f32>, dir: vec3<f32>, h: vec3<f32>) -> f32 {
  let d: vec3<f32> = select(dir, vec3<f32>(1e-6), (abs(dir) < vec3<f32>(1e-6)));
  let t: vec3<f32> = (((sign(d) * h) - p) / d);
  return max(min(t.x, min(t.y, t.z)), 0.0);
}
fn grDepthRange(center: vec3<f32>, h: vec3<f32>, camPos: vec3<f32>, fwd: vec3<f32>, near: f32) -> vec2<f32> {
  let c: f32 = dot((center - camPos), fwd);
  let r: f32 = dot(abs(fwd), h);
  let a: f32 = max((c - r), near);
  return vec2<f32>(a, max((c + r), (a + 1e-3)));
}
fn grDepthToW(z: f32, range: vec2<f32>, layers: f32) -> f32 {
  let t: f32 = clamp(((z - range.x) / (range.y - range.x)), 0.0, 1.0);
  return (((t * (layers - 1.0)) + 0.5) / layers);
}
var<private> gAlb: vec3<f32>;
fn TDWorldToProj(p: vec3<f32>) -> vec4<f32> {
  let q: vec3<f32> = (p - U.uCamPos.xyz);
  return vec4<f32>((dot(q, U.uCamRight.xyz) / U.uCamRight.w), (dot(q, U.uCamUp.xyz) / U.uCamUp.w), 0.0, dot(q, U.uCamFwd.xyz));
}
var<private> o_color: vec4<f32>;
var<private> o_shape: vec4<f32>;
var<private> o_edge: vec4<f32>;
var<private> o_quant: vec4<f32>;
var<private> o_core: vec4<f32>;
var<private> o_depth: vec4<f32>;
var<private> o_pos: vec4<f32>;
var<private> o_size: f32;
fn shade(p: vec3<f32>, v: vec3<f32>, n: vec3<f32>, surf: f32, light: vec4<f32>, color: vec4<f32>, t: f32) -> vec3<f32> {
  if ((light.w < (-0.5))) {
    return vec3<f32>(0.0);
  }
  var l: vec3<f32> = select(light.xyz, (light.xyz - p), (light.w > 0.5));
  let d2: f32 = max(dot(l, l), 1e-8);
  l /= sqrt(d2);
  let power: vec3<f32> = (color.rgb * (t * select(1.0, (1.0 / (d2 + 0.01)), (light.w > 0.5))));
  let g: f32 = clamp(U.uAlbedo.w, (-0.95), 0.95);
  let hg: f32 = ((1.0 - (g * g)) / pow(max(((1.0 + (g * g)) + ((2.0 * g) * dot(l, v))), 1e-4), 1.5));
  var j: vec3<f32> = (gAlb * hg);
  if ((surf > 0.0)) {
    let nl: f32 = max(dot(n, l), 0.0);
    let nv: f32 = max(abs(dot(n, v)), 1e-3);
    let h: vec3<f32> = normalize(((l + v) + 1e-6));
    let nh: f32 = max(dot(n, h), 0.0);
    let a: f32 = (U.uSurface.x * U.uSurface.x);
    let a2: f32 = (a * a);
    let q: f32 = (((nh * nh) * (a2 - 1.0)) + 1.0);
    let D: f32 = (a2 / ((GR_PI * q) * q));
    let G: f32 = (0.5 / max(((nl * sqrt((((nv * nv) * (1.0 - a2)) + a2))) + (nv * sqrt((((nl * nl) * (1.0 - a2)) + a2)))), 1e-4));
    let F: f32 = (U.uSurface.y + ((1.0 - U.uSurface.y) * pow((1.0 - max(dot(l, h), 0.0)), 5.0)));
    j = mix(j, (((gAlb * (1.0 - F)) + (((GR_PI * D) * G) * F)) * nl), vec3<f32>(surf));
  }
  return (power * j);
}
fn sprite() {
  o_pos = vec4<f32>(2.0, 2.0, 0.5, 1.0);
  o_size = 1.0;
  o_shape = vec4<f32>(0.0);
  o_color = o_shape;
  o_edge = vec4<f32>(1.0, 1.0, 0.0, 0.0);
  o_quant = vec4<f32>(0.0);
  o_depth = vec4<f32>(0.0);
  o_core = vec4<f32>(1.0, 1.0, 0.0, 1.0);
  let rank: f32 = (f32(((u32(vid) * 2654435769u) >> 8u)) / 16777216.0);
  var share: f32 = (clamp((((U.uKeep.x - rank) * 20.0) + 1.0), 0.0, 1.0) * U.uKeep.y);
  if ((!(share > 0.0))) {
    return;
  }
  let p: vec3<f32> = i_P;
  let z: f32 = dot((p - U.uCamPos.xyz), U.uCamFwd.xyz);
  let near: f32 = U.uCamPos.w;
  if ((!(z > near))) {
    return;
  }
  let tint: vec4<f32> = i_Col;
  let nrm: vec4<f32> = i_Nrm;
  let bulk: f32 = i_Siz;
  gAlb = (U.uAlbedo.rgb * tint.rgb);
  let clip: vec4<f32> = TDWorldToProj(p);
  let ndc: vec2<f32> = (clip.xy / clip.w);
  let range: vec2<f32> = grDepthRange(U.uCenter.xyz, U.uHalf.xyz, U.uCamPos.xyz, U.uCamFwd.xyz, near);
  let level: f32 = grDepthToW((z - (U.uFilm.z * nrm.w)), range, f32(vec3<i32>(textureDimensions(sTau)).z));
  var thick: f32 = textureSampleLevel(sTau, samp, vec3<f32>(((ndc * 0.5) + 0.5), level), 0.0).r;
  if ((U.uMotion.w > 0.0)) {
    let reach: vec2<f32> = (((((((U.uMotion.w * 2.0) * max(U.uHalf.x, max(U.uHalf.y, U.uHalf.z))) / U.uSurface.z) * U.uHalf.w) / min(z, max(U.uLens.x, near))) + 4.0) / U.uRes.xy);
    for (var i: i32 = 0; (i < 6); i++) {
      thick = min(thick, textureSampleLevel(sTau, samp, vec3<f32>((((ndc * 0.5) + 0.5) + (reach * vec2<f32>(cos((1.0472 * f32(i))), sin((1.0472 * f32(i)))))), level), 0.0).r);
    }
  }
  let view: f32 = max(exp((-thick)), 0.02);
  let face: f32 = mix(1.0, sstep1((-0.30), 0.10, dot(nrm.xyz, normalize((U.uCamPos.xyz - p)))), clamp(nrm.w, 0.0, 1.0));
  let weight: f32 = (i_Weight * sstep1(near, (near * 3.0), z));
  let alpha: f32 = ((view * face) * weight);
  if ((!(weight > 0.002))) {
    return;
  }
  let blur: f32 = min(((((U.uLens.y * abs((z - U.uLens.x))) / max(U.uLens.x, 1e-3)) * U.uHalf.w) / z), U.uLens.z);
  let some: f32 = clamp((alpha / 0.2), (0.25 / (1.0 + ((0.25 * blur) * blur))), 1.0);
  let pick: f32 = (f32(((u32(vid) * 3812015801u) >> 8u)) / 16777216.0);
  if ((some < 1.0)) {
    share *= (clamp((0.5 + ((some - pick) / min(some, ((1.0 - some) + 1e-4)))), 0.0, 1.0) / some);
  }
  if ((!(share > 0.0))) {
    return;
  }
  let uvw: vec3<f32> = (((((p + (nrm.xyz * (nrm.w * U.uFilm.w))) - U.uCenter.xyz) / U.uHalf.xyz) * 0.5) + 0.5);
  let v: vec3<f32> = normalize((U.uCamPos.xyz - p));
  let t: vec4<f32> = textureSampleLevel(sLight, samp, uvw, 0.0);
  let ao: f32 = mix(1.0, t.w, U.uAmbient.w);
  let surf: f32 = clamp(nrm.w, 0.0, 1.0);
  let d: f32 = U.uFilm.w;
  let n: vec3<f32> = select(v, normalize((nrm.xyz + 1e-6)), (nrm.w > 0.0));
  let du: vec3<f32> = ((n * (0.5 * d)) / U.uHalf.xyz);
  var col: vec3<f32> = (((shade(p, v, n, surf, U.uLight0, U.uColor0, t.x) + shade(p, v, n, surf, U.uLight1, U.uColor1, t.y)) + shade(p, v, n, surf, U.uLight2, U.uColor2, t.z)) + (((gAlb * U.uAmbient.rgb) * ao) * mix(1.0, (0.65 + (0.35 * n.y)), surf)));
  var near3: vec3<f32> = textureSampleLevel(sGlow, samp, (uvw + du), 0.0).rgb;
  if ((surf > 0.0)) {
    near3 *= max((1.0 + ((1.5 * surf) * (1.0 - (dot(textureSampleLevel(sGlow, samp, (uvw - du), 0.0).rgb, vec3<f32>(1.0)) / max(dot(near3, vec3<f32>(1.0)), 1e-6))))), 0.0);
  }
  col += (((gAlb * near3) * (U.uFilm.y * mix(1.0, ao, 0.6))) + (tint.rgb * ((tint.a * U.uFilm.x) * min((exp((-thick)) / view), 1.0))));
  if ((U.uSurface.w > 0.5)) {
    col = mix(vec3<f32>(0.05, 0.25, 0.9), vec3<f32>(1.0, 0.45, 0.05), vec3<f32>(surf));
  }
  var thin: f32 = 1.0;
  let sigma: f32 = ((U.uCenter.w * 1e-6) * bulk);
  let scale: f32 = (U.uHalf.w / z);
  let phys: f32 = min(((sqrt((sigma / GR_PI)) * scale) * U.uGrain.x), 48.0);
  let coc: f32 = (min((((U.uLens.y * abs((z - U.uLens.x))) / max(U.uLens.x, 1e-3)) * scale), U.uLens.z) * select(1.0, 0.05, (z > 30.0)));
  let m: f32 = sqrt((((U.uLens.w * U.uLens.w) + (phys * phys)) + (coc * coc)));
  let w: f32 = min((2.0 * m), 2.5);
  let pp: vec3<f32> = i_PrevP;
  var prev: vec3<f32> = TDWorldToProj(pp).xyw;
  if ((U.uMotion.z < 0.5)) {
    let q: vec3<f32> = vec3<f32>(dot(U.uPrevX, vec4<f32>(pp, 1.0)), dot(U.uPrevY, vec4<f32>(pp, 1.0)), dot(U.uPrevW, vec4<f32>(pp, 1.0)));
    if (((!(min(q.z, prev.z) > near)) || any(((abs(((q.xy / q.z) - (prev.xy / prev.z))) * U.uRes.xy) > vec2<f32>(0.02))))) {
      prev = q;
    }
  }
  var move_: vec2<f32> = select(vec2<f32>(0.0), ((((ndc - (prev.xy / prev.z)) * 0.5) * U.uRes.xy) * U.uMotion.x), (prev.z > near));
  let len: f32 = length(move_);
  let dir: vec2<f32> = select(vec2<f32>(1.0, 0.0), (move_ / len), (len > 1e-4));
  let L: f32 = min(len, U.uMotion.y);
  move_ = (dir * L);
  let kind: vec3<f32> = grRand3(vec3<u32>(u32(vid), 1u, 1224u));
  if (((kind.x > 0.022) && (m > 7.0))) {
    let keep: f32 = max((7.0 / m), 0.45);
    thin = (clamp((((keep - kind.z) * 16.0) + 1.0), 0.0, 1.0) / min((keep + 0.03125), 1.0));
    if ((!(thin > 0.0))) {
      return;
    }
  }
  let norm: f32 = (((2.0 * m) * L) + (GR_PI * ((m * m) + ((w * w) / 20.0))));
  let mid: vec2<f32> = (ndc - (move_ / U.uRes.xy));
  var size: f32 = ((max(abs(move_.x), abs(move_.y)) + (2.0 * m)) + w);
  let at: vec2<f32> = clamp(mid, vec2<f32>((-0.9999)), vec2<f32>(0.9999));
  let shift: vec2<f32> = (((at - mid) * 0.5) * U.uRes.xy);
  let over: f32 = max(abs(shift.x), abs(shift.y));
  if ((over > (0.5 * size))) {
    return;
  }
  o_pos = vec4<f32>(mid, 0.5, 1.0);
  o_size = size;
  o_color = vec4<f32>((col * ((((((alpha * sigma) * scale) * scale) / norm) * share) * thin)), size);
  o_shape = vec4<f32>(dir, (0.5 * L), 0.0);
  o_depth.x = ((((((weight * sigma) * scale) * scale) / norm) * share) * thin);
  o_depth.z = ((o_depth.x * view) * face);
  o_edge = vec4<f32>(m, w, shift);
  let mc: f32 = max(sqrt((((U.uLens.w * U.uLens.w) * 0.55) + (coc * coc))), (0.36 * m));
  let wc: f32 = min((2.0 * mc), 2.0);
  o_core = vec4<f32>(mc, wc, (norm / (((2.0 * mc) * L) + (GR_PI * ((mc * mc) + ((wc * wc) / 20.0))))), U.uGrain.y);
  if (((kind.x >= 0.004) && (kind.x < 0.022))) {
    o_shape.w = (((sstep1(2.6, 5.0, m) * (1.0 - sstep1(0.35, 1.1, (L / m)))) * 0.999) + floor((kind.y * 64.0)));
  }
  let layers: f32 = f32(vec3<i32>(textureDimensions(sTau)).z);
  let total: f32 = textureSampleLevel(sTau, samp, vec3<f32>(((at * 0.5) + 0.5), ((layers - 0.5) / layers)), 0.0).r;
  let cover: f32 = (1.0 - exp((-total)));
  let faint: f32 = min((view * 4.0), 1.0);
  let q: vec3<f32> = exp2((floor(log2(max((col * (cover * faint)), vec3<f32>(1e-6)))) - 9.0));
  if (((U.uRes.z > 0.5) && any((o_color.rgb < (8.0 * q))))) {
    o_quant = vec4<f32>(q, f32((vid & 4095)));
    o_depth.y = exp2((floor(log2(clamp(total, 1e-5, 4.0))) - 9.0));
    o_depth.w = exp2((floor(log2(max((cover * faint), 1e-6))) - 9.0));
  }
  if ((U.uSurface.w > 1.5)) {
    let q1_ = vec3<f32>((-1.0));
    o_color.r = q1_.x;
    o_color.g = q1_.y;
    o_color.b = q1_.z;
  }
}
