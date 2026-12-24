// 由 build/shaders.py 从 christmas/shaders/film_comp.frag 生成，不要直接修改
// uniforms: uSize uTop uBottom uCamRight uCamUp uCamFwd uMoonDir uMoonLook uPole
struct Uniforms { uSize: vec4<f32>, uTop: vec4<f32>, uBottom: vec4<f32>, uCamRight: vec4<f32>, uCamUp: vec4<f32>, uCamFwd: vec4<f32>, uMoonDir: vec4<f32>, uMoonLook: vec4<f32>, uPole: vec4<f32> }
@group(0) @binding(0) var<uniform> U: Uniforms;
@group(0) @binding(1) var samp: sampler;
@group(0) @binding(2) var sPart: texture_2d<f32>;
@group(0) @binding(3) var sMoon: texture_2d<f32>;
var<private> px: vec2<i32>;
var<private> uv: vec2<f32>;          // 原点在左下角，和 TouchDesigner 一致
var<private> res: vec4<f32>;         // 1 / 宽, 1 / 高, 宽, 高

@vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4<f32> { return vec4(f32(i & 1u) * 4.0 - 1.0, f32(i >> 1u) * 4.0 - 1.0, 0.0, 1.0); }
@fragment fn fs(@builtin(position) at: vec4<f32>) -> @location(0) vec4<f32> {
  let size = U.uSize.xy;
  px = vec2<i32>(at.xy); res = vec4(1.0 / size, size); uv = vec2(at.x / size.x, 1.0 - at.y / size.y);
  pixel();
  return fragColor;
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
fn grCover(p: vec2<i32>) -> vec2<f32> {
  let last: vec2<i32> = (vec2<i32>(textureDimensions(sPart)) - 1);
  var other: f32 = 0.0;
  var same: f32 = 0.0;
  var low: f32 = 1e9;
  var high: f32 = 0.0;
  let own: f32 = textureLoad(sPart, p, 0).a;
  for (var i: i32 = 0; (i < 4); i++) {
    let a: i32 = (((i & 1) * 2) - 1);
    let b: i32 = (((i >> 1u) * 2) - 1);
    var d: vec2<i32> = (p + vec2<i32>(a, b));
    var c: vec2<i32> = (p + select(vec2<i32>(0, a), vec2<i32>(a, 0), (i < 2)));
    d = vec2<i32>(select(d.x, (p.x - a), ((d.x < 0) || (d.x > last.x))), select(d.y, (p.y - b), ((d.y < 0) || (d.y > last.y))));
    c = vec2<i32>(select(c.x, ((2 * p.x) - c.x), ((c.x < 0) || (c.x > last.x))), select(c.y, ((2 * p.y) - c.y), ((c.y < 0) || (c.y > last.y))));
    same += textureLoad(sPart, d, 0).a;
    let o: f32 = textureLoad(sPart, c, 0).a;
    other += o;
    low = min(low, o);
    high = max(high, o);
  }
  let guess: f32 = clamp(((own * other) / max(((2.0 * own) + (0.5 * same)), 1e-6)), low, high);
  return select(vec2<f32>(own, guess), vec2<f32>(guess, own), (((p.x + p.y) & 1) == 1));
}
var<private> fragColor: vec4<f32>;
fn hash(p: vec2<f32>) -> f32 {
  return grRand3(vec3<u32>(vec2<u32>((vec2<i32>(p) + 8192)), 77u)).x;
}
fn noise(x: vec2<f32>) -> f32 {
  let i: vec2<f32> = floor(x);
  let f: vec2<f32> = (x - i);
  let w: vec2<f32> = ((f * f) * (3.0 - (2.0 * f)));
  return mix(mix(hash(i), hash((i + vec2<f32>(1.0, 0.0))), w.x), mix(hash((i + vec2<f32>(0.0, 1.0))), hash((i + 1.0)), w.x), w.y);
}
fn pixel() {
  let part: vec4<f32> = textureLoad(sPart, px, 0);
  let ndc: vec2<f32> = ((uv * 2.0) - 1.0);
  let d: vec3<f32> = normalize(((U.uCamFwd.xyz + (U.uCamRight.xyz * (ndc.x * U.uCamRight.w))) + (U.uCamUp.xyz * (ndc.y * U.uCamUp.w))));
  var col: vec3<f32> = mix(U.uBottom.rgb, U.uTop.rgb, vec3<f32>((1.0 - exp(((-3.2) * max((d.y + 0.02), 0.0))))));
  col *= mix(0.35, 1.0, sstep1((-0.35), 0.0, d.y));
  let R: f32 = max(U.uMoonDir.w, 1e-3);
  let c: f32 = dot(d, U.uMoonDir.xyz);
  let th: f32 = acos(clamp(c, (-1.0), 1.0));
  let east: vec3<f32> = normalize(cross(U.uPole.xyz, U.uMoonDir.xyz));
  let north: vec3<f32> = cross(U.uMoonDir.xyz, east);
  let q: vec2<f32> = (((-vec2<f32>(dot(d, east), 0.0)) / sin(R)) + vec2<f32>(0.0, (dot(d, north) / sin(R))));
  var mask: f32 = 0.0;
  var tex: f32 = 0.0;
  if ((c > 0.0)) {
    let s: f32 = max((U.uMoonLook.z / R), ((1.5 * U.uCamRight.w) / (res.z * R)));
    mask = sstep1((1.0 + s), (1.0 - s), length(q));
    for (var i: i32 = 0; (i < 12); i++) {
      let a: f32 = (2.399963 * f32(i));
      let r: f32 = (sqrt(((f32(i) + 0.5) / 12.0)) * max((s - 0.004), 0.0));
      tex += pow((textureSampleLevel(sMoon, samp, (((((q * vec2<f32>((-1.0), 1.0)) + (r * vec2<f32>(cos(a), sin(a)))) / 1.04) * vec2<f32>(0.5, (-0.5))) + 0.5), 0.0).r * 1.14), 2.3);
    }
    tex /= 12.0;
  }
  let light: vec3<f32> = (vec3<f32>(1.0, 0.965, 0.89) * U.uMoonLook.x);
  let x: f32 = (th / R);
  var glow: vec3<f32> = (((light * vec3<f32>(0.60, 0.80, 1.12)) * U.uMoonLook.y) * ((0.030 / (1.0 + ((0.9 * x) * x))) + (0.007 * exp(((-th) * 3.2)))));
  let ice: f32 = (th - 0.384);
  glow += ((((light * U.uMoonLook.y) * 0.004) * mix(vec3<f32>(1.0), vec3<f32>(1.25, 0.95, 0.72), vec3<f32>(sstep1(0.03, 0.0, ice)))) * select(exp(((-ice) * 14.0)), exp((((-ice) * ice) * 5000.0)), (ice < 0.0)));
  var cloud: f32 = 0.0;
  if (((U.uMoonLook.w > 0.0) && (d.y > 0.01))) {
    let k: vec2<f32> = (((d.xz / (d.y + 0.16)) * vec2<f32>(1.1, 2.0)) + vec2<f32>((U.uPole.w * 0.012), 0.0));
    let f: f32 = ((((0.5 * noise((k * 1.7))) + (0.25 * noise(((k * 3.7) + 5.0)))) + (0.15 * noise((k * 8.1)))) + (0.10 * noise((k * 17.0))));
    cloud = ((U.uMoonLook.w * sstep1(0.42, 0.82, f)) * sstep1(0.01, 0.12, d.y));
    glow *= (1.0 + (1.6 * cloud));
    col += (((light * vec3<f32>(0.55, 0.75, 1.15)) * cloud) * (0.004 + (0.045 / (1.0 + ((0.35 * x) * x)))));
  }
  col = (mix(col, (light * tex), vec3<f32>((mask * (1.0 - (0.55 * cloud))))) + glow);
  let seen: vec2<f32> = grCover(px);
  let trans: f32 = exp((-seen.x));
  let cover: f32 = (1.0 - trans);
  var gain: f32 = max(1.0, (cover / max(seen.y, ((cover * 0.02) + 1e-6))));
  if ((seen.y > 0.02)) {
    var most: f32 = seen.y;
    var open: f32 = 0.0;
    for (var i: i32 = 0; (i < 16); i++) {
      let r: f32 = ((select(4.4, 2.2, (i < 8)) * res.w) / 1080.0);
      let a: f32 = ((0.7853982 * f32(i)) + select(0.3927, 0.0, (i < 8)));
      let q: vec2<i32> = clamp((px + vec2<i32>(round((r * vec2<f32>(cos(a), sin(a)))))), vec2<i32>(1), (vec2<i32>(res.zw) - 2));
      let odd: i32 = ((q.x + q.y) & 1);
      most = max(most, textureLoad(sPart, (q + vec2<i32>((1 - odd), 0)), 0).a);
      open += (exp((-textureLoad(sPart, (q + vec2<i32>(odd, 0)), 0).a)) / 16.0);
    }
    let solid: f32 = (((sstep1(3.0, 7.0, most) * sstep1(0.20, 0.36, open)) * sstep1(0.80, 0.50, (seen.y / most))) * sstep1(1.6, 0.8, (max(part.r, max(part.g, part.b)) / seen.y)));
    gain = mix(gain, max(gain, (((0.8 * cover) * most) / max(seen.y, 1e-3))), solid);
  }
  if ((gain > 1.15)) {
    let Y: vec3<f32> = vec3<f32>(0.30, 0.50, 0.20);
    var top: vec3<f32> = vec3<f32>(0.0);
    for (var i: i32 = 0; (i < 8); i++) {
      let a: f32 = ((0.7853982 * f32(i)) + 0.2);
      let q: vec2<i32> = clamp((px + vec2<i32>(round((((3.2 * res.w) / 1440.0) * vec2<f32>(cos(a), sin(a)))))), vec2<i32>(1), (vec2<i32>(res.zw) - 2));
      let odd: i32 = ((q.x + q.y) & 1);
      let c: vec4<f32> = textureLoad(sPart, q, 0);
      let o: f32 = textureLoad(sPart, (q + vec2<i32>(1, 0)), 0).a;
      let t: f32 = exp((-select(c.a, o, (odd == 1))));
      let s: f32 = select(o, c.a, (odd == 1));
      let y: f32 = dot(((col * t) + (c.rgb * max(1.0, ((1.0 - t) / max(s, (((1.0 - t) * 0.02) + 1e-6)))))), Y);
      top = select(select(vec3<f32>(top.xy, max(top.z, y)), vec3<f32>(top.x, y, top.y), (y > top.y)), vec3<f32>(y, top.xy), (y > top.x));
    }
    let most: f32 = max((((1.1 * top.z) - (dot(col, Y) * trans)) / max(dot(part.rgb, Y), 1e-6)), 1.0);
    gain = mix(gain, min(gain, most), sstep1(1.15, 1.6, gain));
  }
  col = ((col * trans) + (part.rgb * gain));
  if ((U.uTop.w > 1.5)) {
    col = part.rgb;
  } else if ((U.uTop.w > 0.5)) {
    col = vec3<f32>(trans);
  }
  fragColor = vec4<f32>(col, 1.0);
}
